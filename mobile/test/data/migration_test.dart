import 'package:crewlog/data/db/app_database.dart';
import 'package:crewlog/data/db/tables.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('upgrades a version 1 database by adding the photos table', () async {
    // setup 在 drift 接管之前执行：造一个 user_version = 1 的旧库
    final executor = NativeDatabase.memory(setup: (raw) {
      raw.execute('''
        CREATE TABLE daily_reports (
          id TEXT NOT NULL PRIMARY KEY,
          crew_id TEXT NOT NULL,
          report_date TEXT NOT NULL,
          notes TEXT NOT NULL DEFAULT '',
          sync_status TEXT NOT NULL,
          server_version INTEGER NULL,
          local_updated_at INTEGER NOT NULL
        )
      ''');
      raw.execute(
        "INSERT INTO daily_reports VALUES ('r1', 'CREW-07', '2026-12-21', '', 'synced', 3, 1766300000)",
      );
      raw.execute('PRAGMA user_version = 1');
    });
    final db = AppDatabase(DatabaseConnection(executor, closeStreamsSynchronously: true));

    // 旧数据保留
    final reports = await db.select(db.dailyReports).get();
    expect(reports.single.id, 'r1');
    expect(reports.single.serverVersion, 3);
    expect(reports.single.conflictKind, isNull); // v3 新增的列

    
    // 新表可用
    await db.into(db.photos).insert(PhotosCompanion.insert(
          id: 'p1',
          reportId: 'r1',
          fileName: 'p1.jpg',
          sha256: 'abc',
          sizeBytes: 10,
          sortOrder: 0,
          uploadStatus: PhotoUploadStatus.pending,
          createdAt: DateTime.utc(2026, 12, 21),
        ));
    expect(await db.select(db.photos).get(), hasLength(1));

    await db.close();
  });
}