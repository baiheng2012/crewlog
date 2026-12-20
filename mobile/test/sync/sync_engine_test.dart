import 'dart:io';
///import 'dart:typed_data';

import 'package:crewlog/data/db/app_database.dart';
import 'package:crewlog/data/db/tables.dart';
import 'package:crewlog/data/photos/photo_store.dart';
import 'package:crewlog/data/repositories/report_repository.dart';
import 'package:crewlog/domain/report.dart';
import 'package:crewlog/sync/backoff.dart';
import 'package:crewlog/sync/sync_api.dart';
import 'package:crewlog/sync/sync_engine.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_sync_api.dart';

void main() {
  late AppDatabase db;
  late Directory tempDir;
  late PhotoStore photos;
  late ReportRepository repo;
  late FakeSyncApi api;
  late SyncEngine engine;
  late DateTime now;
  late int idCounter;

  setUp(() {
    db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    tempDir = Directory.systemTemp.createTempSync('crewlog_sync_');
    idCounter = 0;
    now = DateTime.utc(2026, 12, 22, 8);
    photos = PhotoStore(tempDir, newId: () => 'photo-${++idCounter}');
    repo = ReportRepository(db, newId: () => 'id-${++idCounter}', now: () => now);
    api = FakeSyncApi();
    // 抖动固定为 0：第 1 次失败后正好等 1 秒
    engine = SyncEngine(
      db: db,
      api: api,
      photos: photos,
      backoff: Backoff(random: () => 0.0),
      now: () => now,
    );
  });

  tearDown(() async {
    await db.close();
    tempDir.deleteSync(recursive: true);
  });

  Future<DailyReport> submitNew({String crew = 'CREW-07', int day = 21}) {
    return repo.submit(repo.newReport(crewId: crew, date: DateTime(2026, 12, day)));
  }

  Future<List<OutboxEntry>> outboxRows() =>
      (db.select(db.outbox)..orderBy([(o) => OrderingTerm.asc(o.seq)])).get();

  test('sends queued reports in order and marks them synced', () async {
    final a = await submitNew(day: 21);
    final b = await submitNew(day: 22);

    final result = await engine.runOnce();

    expect(result.accepted, 2);
    expect([for (final c in api.pushCalls) c.reportId], [a.id, b.id]);
    expect(api.pushCalls.first.baseVersion, isNull); // 新日报
    final loadedA = await repo.getReport(a.id);
    expect(loadedA!.syncStatus, SyncStatus.synced);
    expect(loadedA.serverVersion, 1);
    expect([for (final o in await outboxRows()) o.state], everyElement(OutboxState.done));
  });

  test('retries a transient failure later with the same op id', () async {
    final report = await submitNew();
    api.scriptPush(SyncTransientException('Request timed out'));

    final first = await engine.runOnce();
    expect(first.retryAt, now.add(const Duration(seconds: 1)));
    expect((await repo.getReport(report.id))!.syncStatus, SyncStatus.pending);

    // 退避期内再运行：不应该发送
    final early = await engine.runOnce();
    //expect(early.retryAt, first.retryAt);
    // 从数据库读回的时间是本地时区，引擎刚算出的是 UTC；比较“时刻”而不是 DateTime 对象
    expect(early.retryAt!.isAtSameMomentAs(first.retryAt!), isTrue);    
    expect(api.pushCalls, hasLength(1));

    // 时间到了再运行：重发，并且 op_id 不变（服务器靠它去重）
    now = now.add(const Duration(seconds: 2));
    final second = await engine.runOnce();
    expect(second.accepted, 1);
    expect(api.pushCalls, hasLength(2));
    expect(api.pushCalls[1].opId, api.pushCalls[0].opId);
    expect((await repo.getReport(report.id))!.syncStatus, SyncStatus.synced);
  });

  test('rebases an edit made while the previous operation was in flight', () async {
    final report = await submitNew();
    // 第一条请求还在路上时，用户改了日报并再次提交
    api.duringNextPush = () async {
      await repo.submit(report.copyWith(notes: 'Edited while sending'));
    };

    final result = await engine.runOnce();

    expect(result.accepted, 2);
    expect(api.pushCalls, hasLength(2));
    expect(api.pushCalls[1].opId, isNot(api.pushCalls[0].opId));
    expect(api.pushCalls[1].baseVersion, 1); // 已变基到第一条返回的版本
    expect(api.pushCalls[1].payload['notes'], 'Edited while sending');
    final loaded = await repo.getReport(report.id);
    expect(loaded!.serverVersion, 2);
    expect(loaded.syncStatus, SyncStatus.synced);
  });

  test('marks the report as conflict and drops later operations for it', () async {
    final report = await submitNew();
    api.scriptPush(const PushConflict(
      kind: 'version-conflict',
      conflictId: 'c-1',
      serverVersion: 2,
      serverCopy: {'version': 2, 'notes': 'Office edit'},
    ));

    api.duringNextPush = () async {
      await repo.submit(report.copyWith(notes: 'Queued behind the conflict'));
    };

    final result = await engine.runOnce();

    expect(result.conflicts, 1);
    expect(api.pushCalls, hasLength(1)); // 后面那条没有发出去
    expect((await repo.getReport(report.id))!.syncStatus, SyncStatus.conflict);
    final ops = await outboxRows();
    expect(ops[0].lastError, contains('c-1'));
    expect(ops[1].state, OutboxState.done);
    expect(ops[1].lastError, 'Superseded by conflict');

    // 服务器的答复已保存，供冲突页使用
    final row = await (db.select(db.dailyReports)..where((r) => r.id.equals(report.id))).getSingle();
    expect(row.conflictKind, 'version-conflict');
    expect(row.conflictServerVersion, 2);
    expect(row.conflictServerCopy, contains('Office edit'));



  });

  test('marks a rejected report as failed and keeps sending the rest', () async {
    final a = await submitNew(day: 21);
    final b = await submitNew(day: 22);
    api.scriptPush(const PushRejected(['Hours must be at most 24.']));

    final result = await engine.runOnce();

    expect(result.rejected, 1);
    expect(result.accepted, 1);
    expect((await repo.getReport(a.id))!.syncStatus, SyncStatus.failed);
    expect((await repo.getReport(b.id))!.syncStatus, SyncStatus.synced);
  });

  test('stops on an auth failure without scheduling a backoff', () async {
    final report = await submitNew();
    api.scriptPush(SyncAuthException('Invalid device key'));

    final result = await engine.runOnce();

    expect(result.authRequired, isTrue);
    expect(result.retryAt, isNull);
    final op = (await outboxRows()).single;
    expect(op.state, OutboxState.queued);
    expect(op.nextAttemptAt, isNull);
    expect((await repo.getReport(report.id))!.syncStatus, SyncStatus.pending);
  });

  test('resends an operation interrupted while in flight', () async {
    final report = await submitNew();
    final op = (await outboxRows()).single;
    // 模拟：上次发送途中 App 被杀，操作卡在 inFlight
    await (db.update(db.outbox)..where((o) => o.seq.equals(op.seq))).write(
      const OutboxCompanion(state: Value(OutboxState.inFlight), attempts: Value(1)),
    );

    await engine.runOnce();

    expect(api.pushCalls.single.opId, op.opId);
    expect((await repo.getReport(report.id))!.syncStatus, SyncStatus.synced);
  });

  test('concurrent runOnce calls share a single run', () async {
    await submitNew();

    final first = engine.runOnce();
    final second = engine.runOnce();

    expect(identical(first, second), isTrue);
    await first;
    expect(api.pushCalls, hasLength(1));
  });

  test('uploads photos only after the report exists on the server', () async {
    final photo = await photos.save(Uint8List.fromList([1, 2, 3]));
    final report = await repo.submit(
      repo.newReport(crewId: 'CREW-07', date: DateTime(2026, 12, 21)).copyWith(photos: [photo]),
    );
    api.scriptPush(SyncTransientException('Offline'));

    await engine.runOnce();
    expect(api.uploadedPhotoIds, isEmpty); // 日报还没到服务器，照片不能先传

    now = now.add(const Duration(seconds: 2));
    final result = await engine.runOnce();

    expect(result.photosUploaded, 1);
    expect(api.uploadedPhotoIds, [photo.id]);
    final row = await (db.select(db.photos)..where((p) => p.reportId.equals(report.id))).getSingle();
    expect(row.uploadStatus, PhotoUploadStatus.uploaded);
  });

  test('marks a photo rejected by the server as failed and moves on', () async {
    final photo = await photos.save(Uint8List.fromList([1, 2, 3]));
    await repo.submit(
      repo.newReport(crewId: 'CREW-07', date: DateTime(2026, 12, 21)).copyWith(photos: [photo]),
    );
    api.scriptPhoto(PhotoUploadResult.rejected);

    final result = await engine.runOnce();

    expect(result.photosUploaded, 0);
    expect(result.retryAt, isNull); // 永久拒绝不会触发重试
    final row = await db.select(db.photos).getSingle();
    expect(row.uploadStatus, PhotoUploadStatus.failed);
  });

  test('ignoreBackoff retries immediately instead of waiting', () async {
    final report = await submitNew();
    api.scriptPush(SyncTransientException('Offline'));
    await engine.runOnce(); // 失败，进入退避

    // 不推进时间：用户点了 Sync now
    final result = await engine.runOnce(ignoreBackoff: true);

    expect(result.accepted, 1);
    expect((await repo.getReport(report.id))!.syncStatus, SyncStatus.synced);
  });

}