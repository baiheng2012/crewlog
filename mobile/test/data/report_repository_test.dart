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
  });
}