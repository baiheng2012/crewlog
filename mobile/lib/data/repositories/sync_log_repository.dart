import 'package:drift/drift.dart';

import '../db/app_database.dart';
import '../db/tables.dart';

/// 同步日志的一行，设置页显示
class SyncLogEntry {
  const SyncLogEntry({
    required this.opId,
    required this.reportId,
    required this.crewId,
    required this.reportDate,
    required this.state,
    required this.attempts,
    required this.lastError,
    required this.createdAt,
    required this.nextAttemptAt,
  });

  final String opId;
  final String reportId;
  final String? crewId; // 日报被删除时为 null
  final String? reportDate;
  final OutboxState state;
  final int attempts;
  final String? lastError;
  final DateTime createdAt;
  final DateTime? nextAttemptAt;
}

/// 只读的诊断数据：发件箱操作和照片上传情况。排查“为什么没同步”时第一个看的地方
class SyncLogRepository {
  SyncLogRepository(this._db);

  final AppDatabase _db;

  /// 最近的发件箱操作，最新的在前；关联日报以显示班组和日期
  Stream<List<SyncLogEntry>> watchRecent({int limit = 50}) {
    final outbox = _db.outbox;
    final reports = _db.dailyReports;
    final query = _db.select(outbox).join([
      leftOuterJoin(reports, reports.id.equalsExp(outbox.reportId)),
    ])
      ..orderBy([OrderingTerm.desc(outbox.seq)])
      ..limit(limit);

    return query.watch().map((rows) => [
          for (final row in rows) _toEntry(row.readTable(outbox), row.readTableOrNull(reports)),
        ]);
  }

  /// 待上传和被拒绝的照片数量
  Stream<({int pending, int failed})> watchPhotoCounts() {
    return _db.select(_db.photos).watch().map((rows) => (
          pending: rows.where((p) => p.uploadStatus == PhotoUploadStatus.pending).length,
          failed: rows.where((p) => p.uploadStatus == PhotoUploadStatus.failed).length,
        ));
  }

  SyncLogEntry _toEntry(OutboxEntry op, DailyReportRow? report) => SyncLogEntry(
        opId: op.opId,
        reportId: op.reportId,
        crewId: report?.crewId,
        reportDate: report?.reportDate,
        state: op.state,
        attempts: op.attempts,
        lastError: op.lastError,
        createdAt: op.createdAt,
        nextAttemptAt: op.nextAttemptAt,
      );
}