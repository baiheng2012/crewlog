import 'dart:convert';

import 'package:crewlog/data/db/app_database.dart';
import 'package:crewlog/data/db/tables.dart';
import 'package:crewlog/data/repositories/report_repository.dart';
import 'package:crewlog/domain/report.dart';
// drift 和 flutter_test 都有 isNull/isNotNull，这里隐藏 drift 的
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late ReportRepository repo;
  late int idCounter;

  // 固定时间和可预测的 ID，让断言稳定
  final fixedNow = DateTime.utc(2026, 12, 21, 15, 30);

  setUp(() {
    // 每个测试一个全新的内存数据库，互不影响
    db = AppDatabase(
      DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true),
    );
    idCounter = 0;
    repo = ReportRepository(db, newId: () => 'id-${++idCounter}', now: () => fixedNow);
  });

  tearDown(() => db.close());

  DailyReport sampleReport() => repo
      .newReport(crewId: 'CREW-07', date: DateTime(2026, 12, 21))
      .copyWith(
        notes: 'North pad excavation',
        equipment: const [
          EquipmentLine(equipmentCode: 'EX-210', hours: 6.5, operatorName: 'J. Ortiz'),
        ],
        materials: const [
          MaterialLine(material: 'Aggregate base', quantity: 18, unit: 'ton', deliveryTicket: 'T-55821'),
        ],
      );

  Future<List<OutboxEntry>> outboxRows() =>
      (db.select(db.outbox)..orderBy([(o) => OrderingTerm.asc(o.seq)])).get();

  group('saveDraft', () {
    test('stores the report locally without queuing it', () async {
      final report = sampleReport();

      await repo.saveDraft(report);

      final loaded = await repo.getReport(report.id);
      expect(loaded, isNotNull);
      expect(loaded!.syncStatus, SyncStatus.draft);
      expect(loaded.equipment.single.hours, 6.5);
      expect(await outboxRows(), isEmpty);
      expect(await repo.watchSummaries().first, hasLength(1));
    });
  });

  group('submit', () {
    test('marks the report pending and queues exactly one operation', () async {
      final report = sampleReport();

      await repo.submit(report);

      final loaded = await repo.getReport(report.id);
      expect(loaded!.syncStatus, SyncStatus.pending);

      final ops = await outboxRows();
      expect(ops, hasLength(1));
      expect(ops.single.state, OutboxState.queued);
      expect(ops.single.baseVersion, isNull); // 从未同步过

      final payload = jsonDecode(ops.single.payloadJson) as Map<String, dynamic>;
      expect(payload['crewId'], 'CREW-07');
      expect(payload['reportDate'], '2026-12-21');
      expect((payload['equipment'] as List).single['hours'], 6.5);
      expect(payload.containsKey('baseVersion'), isFalse);
    });

    test('coalesces repeated submits while the operation is still queued', () async {
      final report = sampleReport();
      await repo.submit(report);
      final firstOpId = (await outboxRows()).single.opId;

      await repo.submit(report.copyWith(notes: 'Rain after 2pm'));

      final ops = await outboxRows();
      expect(ops, hasLength(1));
      expect(ops.single.opId, firstOpId); // 幂等键不变
      expect(jsonDecode(ops.single.payloadJson)['notes'], 'Rain after 2pm');
    });

    test('creates a new operation when the previous one is already in flight', () async {
      final report = sampleReport();
      await repo.submit(report);
      final first = (await outboxRows()).single;

      // 模拟同步引擎已经把第一条发出去了
      await (db.update(db.outbox)..where((o) => o.seq.equals(first.seq)))
          .write(const OutboxCompanion(state: Value(OutboxState.inFlight)));

      await repo.submit(report.copyWith(notes: 'Edited after send'));

      final ops = await outboxRows();
      expect(ops, hasLength(2));
      expect(ops[1].opId, isNot(first.opId));
      expect(ops[1].state, OutboxState.queued);
    });

    test('replaces equipment lines instead of appending them', () async {
      final report = sampleReport();
      await repo.submit(report.copyWith(equipment: const [
        EquipmentLine(equipmentCode: 'EX-210', hours: 4),
        EquipmentLine(equipmentCode: 'DZ-850', hours: 3),
      ]));

      await repo.submit(report.copyWith(equipment: const [
        EquipmentLine(equipmentCode: 'DZ-850', hours: 8),
      ]));

      final loaded = await repo.getReport(report.id);
      expect(loaded!.equipment, hasLength(1));
      expect(loaded.equipment.single.equipmentCode, 'DZ-850');
    });

    test('rejects an invalid report and writes nothing', () async {
      final report = sampleReport().copyWith(equipment: const [
        EquipmentLine(equipmentCode: 'EX-210', hours: 30),
      ]);

      await expectLater(repo.submit(report), throwsA(isA<ReportValidationException>()));

      expect(await repo.getReport(report.id), isNull);
      expect(await outboxRows(), isEmpty);
    });

    test('rolls back the report when queuing fails inside the transaction', () async {
      final report = sampleReport();
      // 这个仓储在生成 op_id 时抛异常，模拟“日报已写入、入队失败”
      final failingRepo = ReportRepository(
        db,
        newId: () => throw StateError('id generator failed'),
        now: () => fixedNow,
      );

      await expectLater(failingRepo.submit(report), throwsA(isA<StateError>()));

      // 事务回滚：表头、明细、发件箱都没有留下任何东西
      expect(await repo.getReport(report.id), isNull);
      expect(await db.select(db.reportEquipment).get(), isEmpty);
      expect(await outboxRows(), isEmpty);
    });

    test('stores photos with the report and lists their ids in the payload', () async {
      final report = sampleReport().copyWith(photos: const [
        ReportPhoto(id: 'p1', fileName: 'p1.jpg', sha256: 'h1', sizeBytes: 10),
        ReportPhoto(id: 'p2', fileName: 'p2.jpg', sha256: 'h2', sizeBytes: 20),
      ]);

      await repo.submit(report);

      final loaded = await repo.getReport(report.id);
      expect([for (final p in loaded!.photos) p.id], ['p1', 'p2']);
      final payload = jsonDecode((await outboxRows()).single.payloadJson);
      expect(payload['photoIds'], ['p1', 'p2']);
    });

    test('removes photo rows that are no longer in the report', () async {
      const p1 = ReportPhoto(id: 'p1', fileName: 'p1.jpg', sha256: 'h1', sizeBytes: 10);
      const p2 = ReportPhoto(id: 'p2', fileName: 'p2.jpg', sha256: 'h2', sizeBytes: 20);
      final report = sampleReport();
      await repo.submit(report.copyWith(photos: const [p1, p2]));

      await repo.submit(report.copyWith(photos: const [p2]));

      final rows = await db.select(db.photos).get();
      expect([for (final r in rows) r.id], ['p2']);
    });

    test('keeps upload status of existing photos when the report is resubmitted', () async {
      const p1 = ReportPhoto(id: 'p1', fileName: 'p1.jpg', sha256: 'h1', sizeBytes: 10);
      const p2 = ReportPhoto(id: 'p2', fileName: 'p2.jpg', sha256: 'h2', sizeBytes: 20);
      final report = sampleReport();
      await repo.submit(report.copyWith(photos: const [p1]));
      // 模拟同步引擎已上传 p1
      await (db.update(db.photos)..where((p) => p.id.equals('p1')))
          .write(const PhotosCompanion(uploadStatus: Value(PhotoUploadStatus.uploaded)));

      await repo.submit(report.copyWith(notes: 'Edited', photos: const [p1, p2]));

      final rows = await (db.select(db.photos)..orderBy([(p) => OrderingTerm.asc(p.sortOrder)])).get();
      expect(rows[0].uploadStatus, PhotoUploadStatus.uploaded); // 没被重置
      expect(rows[1].uploadStatus, PhotoUploadStatus.pending);
    });

    test('does not coalesce into an operation that has already been attempted', () async {
      final report = sampleReport();
      await repo.submit(report);
      final first = (await outboxRows()).single;
      // 模拟：发送过一次但失败，已被放回 queued 等待重试
      await (db.update(db.outbox)..where((o) => o.seq.equals(first.seq)))
          .write(const OutboxCompanion(attempts: Value(1)));

      await repo.submit(report.copyWith(notes: 'Edited after a failed send'));

      final ops = await outboxRows();
      expect(ops, hasLength(2));
      expect(jsonDecode(ops[0].payloadJson)['notes'], 'North pad excavation'); // 原内容没被改
    });

  });


  group('conflict resolution', () {
    // 模拟引擎收到 409 后的状态
    Future<void> markConflict(String reportId, Map<String, Object?> serverCopy) async {
      await (db.update(db.outbox)..where((o) => o.reportId.equals(reportId)))
          .write(const OutboxCompanion(state: Value(OutboxState.done)));
      await (db.update(db.dailyReports)..where((r) => r.id.equals(reportId))).write(
        DailyReportsCompanion(
          syncStatus: const Value(SyncStatus.conflict),
          conflictKind: const Value('version-conflict'),
          conflictServerVersion: const Value(5),
          conflictServerCopy: Value(jsonEncode(serverCopy)),
        ),
      );
    }

    Map<String, Object?> serverCopy({List<String> photoIds = const []}) => {
          'version': 5,
          'crewId': 'CREW-07',
          'reportDate': '2026-12-21',
          'notes': 'Office edit',
          'equipment': [
            {'equipmentCode': 'DZ-850', 'hours': 8, 'operatorName': 'M. Chen'},
          ],
          'materials': [],
          'photoIds': photoIds,
          'updatedAt': '2026-12-21T18:00:00+00:00',
          'updatedByDevice': 'office',
        };

    test('getConflict returns the local report and the parsed server copy', () async {
      final report = await repo.submit(sampleReport());
      await markConflict(report.id, serverCopy());

      final conflict = await repo.getConflict(report.id);

      expect(conflict!.local.notes, 'North pad excavation');
      expect(conflict.server!.notes, 'Office edit');
      expect(conflict.server!.equipment.single.hours, 8);
      expect(conflict.serverVersion, 5);
    });

    test('keep mine requeues the local content on top of the server version', () async {
      final report = await repo.submit(sampleReport());
      await markConflict(report.id, serverCopy());

      await repo.resolveKeepMine(report.id);

      final loaded = await repo.getReport(report.id);
      expect(loaded!.syncStatus, SyncStatus.pending);
      expect(loaded.serverVersion, 5);
      expect(loaded.notes, 'North pad excavation');
      final queued = (await outboxRows()).where((o) => o.state == OutboxState.queued).single;
      expect(queued.baseVersion, 5);
      // 冲突信息已清空
      final row = await (db.select(db.dailyReports)..where((r) => r.id.equals(report.id))).getSingle();
      expect(row.conflictKind, isNull);
      expect(row.conflictServerCopy, isNull);
    });

    test('use server adopts the server content and returns photo files to delete', () async {
      const p1 = ReportPhoto(id: 'p1', fileName: 'p1.jpg', sha256: 'h1', sizeBytes: 10);
      const p2 = ReportPhoto(id: 'p2', fileName: 'p2.jpg', sha256: 'h2', sizeBytes: 20);
      final report = await repo.submit(sampleReport().copyWith(photos: const [p1, p2]));
      await markConflict(report.id, serverCopy(photoIds: ['p2']));

      final removed = await repo.resolveUseServer(report.id);

      expect(removed, ['p1.jpg']);
      final loaded = await repo.getReport(report.id);
      expect(loaded!.syncStatus, SyncStatus.synced);
      expect(loaded.serverVersion, 5);
      expect(loaded.notes, 'Office edit');
      expect(loaded.equipment.single.equipmentCode, 'DZ-850');
      expect([for (final p in loaded.photos) p.id], ['p2']);
      expect(await repo.getConflict(report.id), isNull);
    });
  });





}