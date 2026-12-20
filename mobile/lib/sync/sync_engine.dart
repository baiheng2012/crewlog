import 'dart:convert';

import 'package:drift/drift.dart';

import '../core/clock.dart';
import '../data/db/app_database.dart';
import '../data/db/tables.dart';
import '../data/photos/photo_store.dart';
import '../domain/report.dart';
import 'backoff.dart';
import 'sync_api.dart';

/// 一次同步运行的结果：界面用它显示状态，调度器用它决定下次何时运行
class SyncRunResult {
  const SyncRunResult({
    this.accepted = 0,
    this.conflicts = 0,
    this.rejected = 0,
    this.photosUploaded = 0,
    this.retryAt,
    this.authRequired = false,
  });

  final int accepted;
  final int conflicts;
  final int rejected;
  final int photosUploaded;

  /// 不为 null：有操作在退避中，到这个时间再运行一次
  final DateTime? retryAt;

  /// true：设备凭证无效，队列暂停，直到用户重新配置
  final bool authRequired;

  @override
  String toString() =>
      'SyncRunResult(accepted: $accepted, conflicts: $conflicts, rejected: $rejected, '
      'photos: $photosUploaded, retryAt: $retryAt, authRequired: $authRequired)';
}

/// 单条操作发送后的去向
enum _Outcome { accepted, conflict, rejected, retry, auth }

/// 同步引擎：把发件箱里的操作按顺序发给服务器，再上传照片。
/// 纯 Dart，不依赖 Flutter，所有场景都能在单元测试里覆盖。
class SyncEngine {


  SyncEngine({
    required this._db,
    required this._api,
    required this._photos,
    Backoff? backoff,
    Clock? now,
  })  : _backoff = backoff ?? Backoff(),
        _now = now ?? DateTime.now;


  final AppDatabase _db;
  final SyncApi _api;
  final PhotoStore _photos;
  final Backoff _backoff;
  final Clock _now;

  Future<SyncRunResult>? _running;

  /// 运行一次同步。单飞：已有运行中的同步时，返回同一个 Future。
  /// ignoreBackoff：用户主动同步或网络刚恢复时，不等退避时间到，立即重试
  Future<SyncRunResult> runOnce({bool ignoreBackoff = false}) {
    return _running ??= _run(ignoreBackoff).whenComplete(() => _running = null);
  }

  Future<SyncRunResult> _run(bool ignoreBackoff) async {
    await _recoverInterruptedOps();
    if (ignoreBackoff) {
      await _clearBackoff();
    }

    var accepted = 0, conflicts = 0, rejected = 0;
    SyncRunResult result({DateTime? retryAt, bool authRequired = false, int photos = 0}) =>
        SyncRunResult(
          accepted: accepted,
          conflicts: conflicts,
          rejected: rejected,
          photosUploaded: photos,
          retryAt: retryAt,
          authRequired: authRequired,
        );

    // 第 1 阶段：按 seq 顺序逐条发送日报操作
    while (true) {
      final op = await _nextQueuedOp();
      if (op == null) break;

      final due = op.nextAttemptAt;
      if (due != null && due.isAfter(_now())) {
        // 队首还在退避期：严格按顺序，后面的也先不发
        return result(retryAt: due);
      }

      final (outcome, retryAt) = await _send(op);
      switch (outcome) {
        case _Outcome.accepted:
          accepted++;
        case _Outcome.conflict:
          conflicts++;
        case _Outcome.rejected:
          rejected++;
        case _Outcome.retry:
          return result(retryAt: retryAt);
        case _Outcome.auth:
          return result(authRequired: true);
      }
    }

    // 第 2 阶段：上传照片
    try {
      final uploaded = await _uploadPhotos();
      return result(photos: uploaded);
    } on SyncAuthException {
      return result(authRequired: true);
    } on SyncTransientException {
      return result(retryAt: _now().add(_backoff.delayFor(1)));
    }
  }

  /// 上次运行被中断（App 被杀、崩溃）时，操作会卡在 inFlight。
  /// 放回 queued 重发是安全的：op_id 不变，服务器会识别为重复请求；
  /// attempts 已经大于 0，仓储也不会再往里合并新内容
  Future<void> _recoverInterruptedOps() async {
    await (_db.update(_db.outbox)..where((o) => o.state.equalsValue(OutboxState.inFlight)))
        .write(const OutboxCompanion(state: Value(OutboxState.queued)));
  }

  /// 清除所有排队操作的退避时间（attempts 不清零，之后再失败时退避照样递增）
  Future<void> _clearBackoff() async {
    await (_db.update(_db.outbox)..where((o) => o.state.equalsValue(OutboxState.queued)))
        .write(const OutboxCompanion(nextAttemptAt: Value(null)));
  }


  Future<OutboxEntry?> _nextQueuedOp() {
    return (_db.select(_db.outbox)
          ..where((o) => o.state.equalsValue(OutboxState.queued))
          ..orderBy([(o) => OrderingTerm.asc(o.seq)])
          ..limit(1))
        .getSingleOrNull();
  }

  /// 发送一条操作，返回去向；需要重试时同时返回重试时间
  Future<(_Outcome, DateTime?)> _send(OutboxEntry op) async {
    final attempts = op.attempts + 1;
    // 先标记为发送中并计数。从这一刻起这条操作的内容冻结
    await (_db.update(_db.outbox)..where((o) => o.seq.equals(op.seq))).write(
      OutboxCompanion(
        state: const Value(OutboxState.inFlight),
        attempts: Value(attempts),
      ),
    );

    try {
      final response = await _api.pushReport(
        reportId: op.reportId,
        opId: op.opId,
        baseVersion: op.baseVersion,
        payload: jsonDecode(op.payloadJson) as Map<String, Object?>,
      );
      switch (response) {
        case PushAccepted(:final version):
          await _onAccepted(op, version);
          return (_Outcome.accepted, null);

        case final PushConflict conflict:
          await _onConflict(op, conflict);
          return (_Outcome.conflict, null);

        case PushRejected(:final errors):
          await _onRejected(op, errors);
          return (_Outcome.rejected, null);
      }
    } on SyncAuthException catch (e) {
      // 认证失败不退避：用户修好配置后应立即可以重试
      await _requeue(op, error: e.message, nextAttemptAt: null);
      return (_Outcome.auth, null);
    } on SyncTransientException catch (e) {
      final retryAt = _now().add(_backoff.delayFor(attempts));
      await _requeue(op, error: e.message, nextAttemptAt: retryAt);
      return (_Outcome.retry, retryAt);
    } catch (e) {
      // 未预料的错误（例如处理响应时出了程序缺陷）：按可重试处理。
      // 即使服务器其实已经接受了，重发同一个 op_id 也只会拿到重放结果，不会重复写入
      final retryAt = _now().add(_backoff.delayFor(attempts));
      await _requeue(op, error: 'Unexpected error: $e', nextAttemptAt: retryAt);
      return (_Outcome.retry, retryAt);
    }
  }

  Future<void> _onAccepted(OutboxEntry op, int version) {
    return _db.transaction(() async {
      await _markDone(op.seq, error: null);

      // 变基：同一日报后面排队的操作，是在这一条“发出之后”产生的修改，
      // 它们本来就应该建立在这一条之上，所以把基准版本更新为服务器刚确认的版本
      await (_db.update(_db.outbox)
            ..where((o) =>
                o.reportId.equals(op.reportId) & o.state.equalsValue(OutboxState.queued)))
          .write(OutboxCompanion(baseVersion: Value(version)));

      final report = await _reportRow(op.reportId);
      if (report == null) return;
      // 只有“待同步且没有更多排队操作”时才算同步完成；
      // 如果用户在此期间又改成了草稿，保持草稿状态
      final hasMore = await _hasQueuedOps(op.reportId);
      final status = report.syncStatus == SyncStatus.pending && !hasMore
          ? SyncStatus.synced
          : report.syncStatus;
      await _updateReport(
        op.reportId,
        DailyReportsCompanion(serverVersion: Value(version), syncStatus: Value(status)),
      );
    });
  }

  Future<void> _onConflict(OutboxEntry op, PushConflict conflict) {
    return _db.transaction(() async {
      final suffix = conflict.conflictId == null ? '' : ' (conflict id: ${conflict.conflictId})';
      await _markDone(op.seq, error: 'Conflict: ${conflict.kind}$suffix');

      // 同一日报后面的操作也作废：基准版本已过期，发出去必然冲突。
      // 日报行保存着最新内容，冲突处理完后会基于它重新提交
      await (_db.update(_db.outbox)
            ..where((o) =>
                o.reportId.equals(op.reportId) & o.state.equalsValue(OutboxState.queued)))
          .write(const OutboxCompanion(
            state: Value(OutboxState.done),
            lastError: Value('Superseded by conflict'),
          ));

      // 保存服务器的答复：冲突页用它显示对比；“保留我的”时以 serverVersion 为新的基准
      final copy = conflict.serverCopy;
      await _updateReport(
        op.reportId,
        DailyReportsCompanion(
          syncStatus: const Value(SyncStatus.conflict),
          conflictKind: Value(conflict.kind),
          conflictServerVersion: Value(conflict.serverVersion),
          conflictServerCopy: Value(copy == null ? null : jsonEncode(copy)),
        ),
      );
    });
  }

  
  Future<void> _onRejected(OutboxEntry op, List<String> errors) {
    return _db.transaction(() async {
      await _markDone(op.seq, error: 'Rejected: ${errors.join(' ')}');
      // 如果用户之后又提交了修正版本，保持待同步，让后面那条去决定结果
      if (!await _hasQueuedOps(op.reportId)) {
        await _updateReport(
          op.reportId,
          const DailyReportsCompanion(syncStatus: Value(SyncStatus.failed)),
        );
      }
    });
  }

  /// 上传照片：只处理“日报已经在服务器上”（serverVersion 不为空）的待上传照片
  Future<int> _uploadPhotos() async {
    final query = _db.select(_db.photos).join([
      innerJoin(_db.dailyReports, _db.dailyReports.id.equalsExp(_db.photos.reportId)),
    ])
      ..where(_db.photos.uploadStatus.equalsValue(PhotoUploadStatus.pending) &
          _db.dailyReports.serverVersion.isNotNull())
      ..orderBy([OrderingTerm.asc(_db.photos.createdAt)]);

    var uploaded = 0;
    for (final row in await query.get()) {
      final photo = row.readTable(_db.photos);
      final file = _photos.fileFor(photo.fileName);
      if (!await file.exists()) {
        // 文件丢失：跳过，保持待上传状态（同步日志页会显示出来）
        continue;
      }
    /*  await _api.uploadPhoto(
        reportId: photo.reportId,
        photoId: photo.id,
        bytes: await file.readAsBytes(),
        sha256: photo.sha256,
      );
      await (_db.update(_db.photos)..where((p) => p.id.equals(photo.id))).write(
        const PhotosCompanion(uploadStatus: Value(PhotoUploadStatus.uploaded)),
      );
      uploaded++;*/
      final result = await _api.uploadPhoto(
        reportId: photo.reportId,
        photoId: photo.id,
        bytes: await file.readAsBytes(),
        sha256: photo.sha256,
      );
      // 被服务器永久拒绝的照片标记为失败，不再重试，也不阻塞后面的照片
      final status = result == PhotoUploadResult.uploaded
          ? PhotoUploadStatus.uploaded
          : PhotoUploadStatus.failed;
      await (_db.update(_db.photos)..where((p) => p.id.equals(photo.id)))
          .write(PhotosCompanion(uploadStatus: Value(status)));
      if (result == PhotoUploadResult.uploaded) {
        uploaded++;
      }




    }
    return uploaded;
  }

  // ---------- 小工具 ----------

  Future<void> _markDone(int seq, {required String? error}) {
    return (_db.update(_db.outbox)..where((o) => o.seq.equals(seq))).write(
      OutboxCompanion(
        state: const Value(OutboxState.done),
        lastError: Value(error),
        nextAttemptAt: const Value(null),
      ),
    );
  }

  Future<void> _requeue(OutboxEntry op, {required String error, required DateTime? nextAttemptAt}) {
    return (_db.update(_db.outbox)..where((o) => o.seq.equals(op.seq))).write(
      OutboxCompanion(
        state: const Value(OutboxState.queued),
        lastError: Value(error),
        nextAttemptAt: Value(nextAttemptAt),
      ),
    );
  }

  Future<bool> _hasQueuedOps(String reportId) async {
    final row = await (_db.select(_db.outbox)
          ..where((o) => o.reportId.equals(reportId) & o.state.equalsValue(OutboxState.queued))
          ..limit(1))
        .getSingleOrNull();
    return row != null;
  }

  Future<DailyReportRow?> _reportRow(String id) {
    return (_db.select(_db.dailyReports)..where((r) => r.id.equals(id))).getSingleOrNull();
  }

  Future<void> _updateReport(String id, DailyReportsCompanion changes) {
    return (_db.update(_db.dailyReports)..where((r) => r.id.equals(id))).write(changes);
  }
}