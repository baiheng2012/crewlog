import 'dart:io';

import 'package:crewlog/app/providers.dart';
import 'package:crewlog/app/settings.dart';
import 'package:crewlog/app/sync_providers.dart';
import 'package:crewlog/data/db/app_database.dart';
import 'package:crewlog/data/photos/photo_store.dart';
import 'package:crewlog/data/repositories/report_repository.dart';
import 'package:crewlog/main.dart';
import 'package:crewlog/sync/simulated_offline_sync_api.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 内存中的设置存储：记录最后一次保存的内容，供断言
class InMemorySettingsStore implements SettingsStore {
  SyncSettings? saved;

  @override
  Future<SyncSettings> load() async =>
      saved ?? const SyncSettings(baseUrl: 'http://test', deviceKey: 'test-key');

  @override
  Future<void> save(SyncSettings settings) async {
    saved = settings;
  }
}

void main() {
  late AppDatabase db;
  late InMemorySettingsStore settingsStore;

  setUp(() {
    db = AppDatabase(
      DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true),
    );
    settingsStore = InMemorySettingsStore();
  });

  tearDown(() => db.close());

  // 数据库换成内存版，网络换成“永远离线”，其他一切（路由、页面、仓储、引擎、调度器）都是真的
  Widget buildApp() => ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          photoStoreProvider.overrideWithValue(
            PhotoStore(Directory.systemTemp.createTempSync('crewlog_test_')),
          ),
          settingsStoreProvider.overrideWithValue(settingsStore),
          initialSyncSettingsProvider.overrideWithValue(
            const SyncSettings(baseUrl: 'http://test', deviceKey: 'test-key'),
          ),
          syncApiProvider.overrideWithValue(const SimulatedOfflineSyncApi()),
          syncWakeupsProvider.overrideWithValue(const Stream<void>.empty()),
        ],
        child: const CrewLogApp(),
      );

  // 测试结束前卸载页面：ProviderScope 销毁，调度器的定时器随之取消
  Future<void> unmount(WidgetTester tester) => tester.pumpWidget(const SizedBox());

  testWidgets('shows an empty state when there are no reports', (tester) async {
    await tester.pumpWidget(buildApp());
    await tester.pumpAndSettle();

    expect(find.text('No reports yet. Tap + to create one.'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('lists submitted reports with their sync status', (tester) async {
    final repo = ReportRepository(db);
    await tester.runAsync(() async {
      await repo.submit(repo.newReport(crewId: 'CREW-07', date: DateTime(2026, 12, 21)));
    });

    await tester.pumpWidget(buildApp());
    await tester.pumpAndSettle();

    expect(find.text('2026-12-21 · CREW-07'), findsOneWidget);
    expect(find.text('Pending sync'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('shows validation errors instead of submitting', (tester) async {
    await tester.pumpWidget(buildApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add equipment'));
    await tester.pump();

    final hours = find.byKey(const Key('equipment-0-hours'));
    await tester.ensureVisible(hours);
    await tester.enterText(find.byKey(const Key('equipment-0-code')), 'EX-210');
    await tester.enterText(hours, '30');

    await tester.tap(find.text('Submit'));
    await tester.pumpAndSettle();

    expect(find.text('New report'), findsOneWidget);
    expect(find.textContaining('hours must be greater than 0'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('simulate offline is saved and shown in the status bar', (tester) async {
    await tester.pumpWidget(buildApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(settingsStore.saved?.simulateOffline, isTrue);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.textContaining('Simulated offline'), findsOneWidget);
    await unmount(tester);
  });
}