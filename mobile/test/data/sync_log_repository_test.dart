import 'package:crewlog/data/db/app_database.dart';
import 'package:crewlog/data/repositories/report_repository.dart';
import 'package:crewlog/data/repositories/sync_log_repository.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('lists operations newest first with their report and last error', () async {
    final db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    addTearDown(db.close);
    var n = 0;
    final repo = ReportRepository(db, newId: () => 'id-${++n}', now: () => DateTime.utc(2026, 12, 21, 8));
    final log = SyncLogRepository(db);

    final first = await repo.submit(repo.newReport(crewId: 'CREW-07', date: DateTime(2026, 12, 21)));
    await repo.submit(repo.newReport(crewId: 'CREW-12', date: DateTime(2026, 12, 22)));
    await (db.update(db.outbox)..where((o) => o.reportId.equals(first.id)))
        .write(const OutboxCompanion(lastError: Value('Request timed out')));

    final entries = await log.watchRecent().first;

    expect([for (final e in entries) e.crewId], ['CREW-12', 'CREW-07']);
    expect(entries[1].reportDate, '2026-12-21');
    expect(entries[1].lastError, 'Request timed out');
  });
}