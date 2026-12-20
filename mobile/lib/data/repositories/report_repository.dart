import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../domain/report.dart';
import '../db/app_database.dart';
import '../db/tables.dart';
import '../../core/clock.dart';
/// 生成唯一 ID 的函数（生产用 UUID v4，测试用可预测的序号）
///typedef IdGenerator = String Function();

/// 获取当前时间的函数（测试里固定时间，断言才稳定）
///typedef Clock = DateTime Function();

/// 日报仓储：界面读写日报的唯一入口，负责草稿、提交和发件箱规则。
class ReportRepository {
  ReportRepository(this._db, {IdGenerator? newId, Clock? now})
      : _newId = newId ?? const Uuid().v4,
        _now = now ?? DateTime.now;

  final AppDatabase _db;
  final IdGenerator _newId;
  final Clock _now;

  /// 创建一份新的空白日报（只在内存中，调用 saveDraft/submit 才落盘）
  DailyReport newReport({required String crewId, required DateTime date}) => DailyReport(
        id: _newId(),
        crewId: crewId,
        reportDate: DailyReport.formatDate(date),
        localUpdatedAt: _now(),
      );

  /// 保存草稿：不校验、不入队
  Future<DailyReport> saveDraft(DailyReport report) {
    return _db.transaction(() async {
      final saved = report.withSyncState(
        status: SyncStatus.draft,
        serverVersion: await _currentServerVersion(report.id),
        localUpdatedAt: _now(),
      );
      await _writeReport(saved);
      return saved;
    });
  }

  /// 提交：校验通过后，在同一事务内写日报并写发件箱。
  /// 任一步失败，整个事务回滚，不会出现“存了但没排队”。
  Future<DailyReport> submit(DailyReport report) async {
    final errors = report.validate();
    if (errors.isNotEmpty) {
      throw ReportValidationException(errors);
    }

    return _db.transaction(() async {
      final saved = report.withSyncState(
        status: SyncStatus.pending,
        serverVersion: await _currentServerVersion(report.id),
        localUpdatedAt: _now(),
      );
      await _writeReport(saved);
      await _enqueue(saved);
      return saved;
    });
  }

  /// 读取一份完整日报（含明细行）；不存在返回 null
  Future<DailyReport?> getReport(String id) async {
    final header = await (_db.select(_db.dailyReports)..where((r) => r.id.equals(id)))
        .getSingleOrNull();
    if (header == null) return null;

    final equipment = await (_db.select(_db.reportEquipment)
          ..where((e) => e.reportId.equals(id))
          ..orderBy([(e) => OrderingTerm.asc(e.sortOrder)]))
        .get();
    final materials = await (_db.select(_db.reportMaterials)
          ..where((m) => m.reportId.equals(id))
          ..orderBy([(m) => OrderingTerm.asc(m.sortOrder)]))
        .get();
    final photos = await (_db.select(_db.photos)
          ..where((p) => p.reportId.equals(id))
          ..orderBy([(p) => OrderingTerm.asc(p.sortOrder)]))
        .get();
    return DailyReport(
      id: header.id,
      crewId: header.crewId,
      reportDate: header.reportDate,
      notes: header.notes,
      equipment: [
        for (final e in equipment)
          EquipmentLine(equipmentCode: e.equipmentCode, hours: e.hours, operatorName: e.operatorName),
      ],
      materials: [
        for (final m in materials)
          MaterialLine(
            material: m.material,
            quantity: m.quantity,
            unit: m.unit,
            deliveryTicket: m.deliveryTicket,
          ),
      ],
      photos: [
        for (final p in photos)
          ReportPhoto(id: p.id, fileName: p.fileName, sha256: p.sha256, sizeBytes: p.sizeBytes),
      ],
      syncStatus: header.syncStatus,
      serverVersion: header.serverVersion,
      localUpdatedAt: header.localUpdatedAt,
    );
  }

  /// 列表页用：数据库一变化就推送新列表（drift 的响应式查询）
  Stream<List<ReportSummary>> watchSummaries() {
    final query = _db.select(_db.dailyReports)
      ..orderBy([
        (r) => OrderingTerm.desc(r.reportDate),
        (r) => OrderingTerm.desc(r.localUpdatedAt),
      ]);
    return query.watch().map((rows) => [
          for (final r in rows)
            ReportSummary(
              id: r.id,
              crewId: r.crewId,
              reportDate: r.reportDate,
              syncStatus: r.syncStatus,
              localUpdatedAt: r.localUpdatedAt,
            ),
        ]);
  }

  /// 待同步日报的数量，列表页顶部状态条用
  Stream<int> watchPendingCount() {
    final count = _db.dailyReports.id.count();
    final query = _db.selectOnly(_db.dailyReports)
      ..addColumns([count])
      ..where(_db.dailyReports.syncStatus.equalsValue(SyncStatus.pending));
    return query.map((row) => row.read(count) ?? 0).watchSingle();
  }  

  /// 读取冲突详情；不处于冲突状态时返回 null
  Future<ReportConflict?> getConflict(String id) async {
    final row = await _reportRow(id);
    if (row == null || row.syncStatus != SyncStatus.conflict) return null;

    final copyJson = row.conflictServerCopy;
    return ReportConflict(
      local: (await getReport(id))!,
      // 升级到 v3 之前产生的冲突没有记录类型
      kind: row.conflictKind ?? 'unknown',
      serverVersion: row.conflictServerVersion,
      server: copyJson == null
          ? null
          : ServerReportCopy.fromJson(jsonDecode(copyJson) as Map<String, dynamic>),
    );
  }

  /// “保留我的”：以服务器当前版本为基准，重新提交本地内容（会覆盖服务器上的修改）。
  /// 如果服务器在此期间又被修改，会再次冲突，而不是盲目覆盖
  Future<DailyReport> resolveKeepMine(String reportId) {
    return _db.transaction(() async {
      final row = await _reportRow(reportId);
      final serverVersion = row?.conflictServerVersion;
      if (row == null ||
          row.syncStatus != SyncStatus.conflict ||
          row.conflictKind != 'version-conflict' ||
          serverVersion == null) {
        throw StateError('Report $reportId has no version conflict to resolve.');
      }

      final local = (await getReport(reportId))!;
      final saved = local.withSyncState(
        status: SyncStatus.pending,
        serverVersion: serverVersion,
        localUpdatedAt: _now(),
      );
      await _writeReport(saved); // 同时清空冲突信息
      await _enqueue(saved); // baseVersion = 服务器当前版本
      return saved;
    });
  }

  /// “采用服务器的”：用服务器副本覆盖本地内容，直接标记为已同步。
  /// 返回不再属于这份日报的本地照片文件名：调用方在事务提交后再删除文件
  Future<List<String>> resolveUseServer(String reportId) {
    return _db.transaction(() async {
      final row = await _reportRow(reportId);
      final copyJson = row?.conflictServerCopy;
      final serverVersion = row?.conflictServerVersion;
      if (row == null || copyJson == null || serverVersion == null) {
        throw StateError('Report $reportId has no server copy to adopt.');
      }

      final server = ServerReportCopy.fromJson(jsonDecode(copyJson) as Map<String, dynamic>);
      final local = (await getReport(reportId))!;

      // 本地照片里，只保留服务器版本也引用了的
      final serverPhotoIds = server.photoIds.toSet();
      final keptPhotos = [for (final p in local.photos) if (serverPhotoIds.contains(p.id)) p];
      final removedFiles = [
        for (final p in local.photos) if (!serverPhotoIds.contains(p.id)) p.fileName,
      ];

      final adopted = local
          .copyWith(
            crewId: server.crewId,
            reportDate: server.reportDate,
            notes: server.notes,
            equipment: server.equipment,
            materials: server.materials,
            photos: keptPhotos,
          )
          .withSyncState(status: SyncStatus.synced, serverVersion: serverVersion, localUpdatedAt: _now());
      await _writeReport(adopted); // 同时清空冲突信息
      return removedFiles;
    });
  }

  Future<DailyReportRow?> _reportRow(String id) =>
      (_db.select(_db.dailyReports)..where((r) => r.id.equals(id))).getSingleOrNull();








  // ---------- 以下为内部实现 ----------

  /// 以数据库里的版本号为准，而不是界面传进来的（界面手里的对象可能是旧的）
  Future<int?> _currentServerVersion(String reportId) async {
    final row = await (_db.select(_db.dailyReports)..where((r) => r.id.equals(reportId)))
        .getSingleOrNull();
    return row?.serverVersion;
  }

  /// 写表头（存在则更新），明细行整体替换：先删后插。
  /// 与服务端“整份日报替换”的语义一致。
  Future<void> _writeReport(DailyReport r) async {
    await _db.into(_db.dailyReports).insertOnConflictUpdate(
          DailyReportsCompanion.insert(
            id: r.id,
            crewId: r.crewId,
            reportDate: r.reportDate,
            notes: Value(r.notes),
            syncStatus: r.syncStatus,
            serverVersion: Value(r.serverVersion),
            localUpdatedAt: r.localUpdatedAt,
            // 任何本地保存都表示用户已经处理了冲突（或者根本没有冲突），清空冲突信息
            conflictKind: const Value(null),
            conflictServerVersion: const Value(null),
            conflictServerCopy: const Value(null),

          ),
        );

    await (_db.delete(_db.reportEquipment)..where((e) => e.reportId.equals(r.id))).go();
    await (_db.delete(_db.reportMaterials)..where((m) => m.reportId.equals(r.id))).go();

    for (var i = 0; i < r.equipment.length; i++) {
      final line = r.equipment[i];
      await _db.into(_db.reportEquipment).insert(
            ReportEquipmentCompanion.insert(
              reportId: r.id,
              sortOrder: i,
              equipmentCode: line.equipmentCode,
              hours: line.hours,
              operatorName: Value(line.operatorName),
            ),
          );
    }
    for (var i = 0; i < r.materials.length; i++) {
      final line = r.materials[i];
      await _db.into(_db.reportMaterials).insert(
            ReportMaterialsCompanion.insert(
              reportId: r.id,
              sortOrder: i,
              material: line.material,
              quantity: line.quantity,
              unit: line.unit,
              deliveryTicket: Value(line.deliveryTicket),
            ),
          );
    }

    // 照片：删掉不在列表里的；新的插入，已存在的只更新顺序（保留上传状态）
    final keepIds = [for (final p in r.photos) p.id];
    await (_db.delete(_db.photos)
          ..where((p) => p.reportId.equals(r.id) & p.id.isNotIn(keepIds)))
        .go();

    for (var i = 0; i < r.photos.length; i++) {
      final photo = r.photos[i];
      await _db.into(_db.photos).insert(
            PhotosCompanion.insert(
              id: photo.id,
              reportId: r.id,
              fileName: photo.fileName,
              sha256: photo.sha256,
              sizeBytes: photo.sizeBytes,
              sortOrder: i,
              uploadStatus: PhotoUploadStatus.pending,
              createdAt: _now(),
            ),
            onConflict: DoUpdate((old) => PhotosCompanion(sortOrder: Value(i))),
          );
    }


  }

  /// 入队或合并：已有 queued 操作就更新其内容（op_id 不变）；
  /// 否则（没有，或只有 inFlight 的）新建一条，生成新的 op_id。
  Future<void> _enqueue(DailyReport saved) async {
    final payload = jsonEncode(saved.toSyncPayload());

  /// 入队或合并：已有“未发送过”的 queued 操作就更新其内容（op_id 不变）；
  /// 否则新建一条，生成新的 op_id。
    final queued = await (_db.select(_db.outbox)
          ..where((o) =>
              o.reportId.equals(saved.id) &
              o.state.equalsValue(OutboxState.queued) &
              o.attempts.equals(0)))
        .getSingleOrNull();
        
    if (queued != null) {
      await (_db.update(_db.outbox)..where((o) => o.seq.equals(queued.seq)))
          .write(OutboxCompanion(payloadJson: Value(payload)));
      return;
    }

    await _db.into(_db.outbox).insert(
          OutboxCompanion.insert(
            opId: _newId(),
            reportId: saved.id,
            payloadJson: payload,
            baseVersion: Value(saved.serverVersion),
            state: OutboxState.queued,
            createdAt: _now(),
          ),
        );
  }
}