import 'package:crewlog/app/providers.dart';
import 'package:crewlog/data/db/app_database.dart';
import 'package:crewlog/data/repositories/report_repository.dart';
import 'package:crewlog/main.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'dart:io';
import 'package:crewlog/data/photos/photo_store.dart';
import 'package:crewlog/app/sync_providers.dart';
import '../sync/fake_sync_api.dart';


void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(
      DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true),
    );
  });

  tearDown(() => db.close());

  // 用内存数据库替换真实数据库，其他一切（路由、页面、仓储）都是真的
  Widget buildApp() => ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          photoStoreProvider.overrideWithValue(
            PhotoStore(Directory.systemTemp.createTempSync('crewlog_test_')),
          ),
          // 永远离线：日报保持 Pending sync，不会真的发网络请求
          syncApiProvider.overrideWithValue(AlwaysOfflineSyncApi()),
          // 不监听平台的网络状态和生命周期事件
          syncWakeupsProvider.overrideWithValue(const Stream<void>.empty()),          
        ],
        child: const CrewLogApp(),
      );
  // 测试结束前先卸载页面，让 drift 的数据流正常关闭
  Future<void> unmount(WidgetTester tester) => tester.pumpWidget(const SizedBox());

  testWidgets('shows an empty state when there are no reports', (tester) async {
    await tester.pumpWidget(buildApp());
    await tester.pumpAndSettle();

    expect(find.text('No reports yet. Tap + to create one.'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('lists submitted reports with their sync status', (tester) async {
    final repo = ReportRepository(db);
    // 数据库写入用真实异步执行，避免和测试框架的假时钟冲突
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

    // 进入新建页，加一行设备，工时填 30（超出 24）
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

    // 仍停留在编辑页，并显示具体错误
    expect(find.text('New report'), findsOneWidget);
    expect(find.textContaining('hours must be greater than 0'), findsOneWidget);
    await unmount(tester);
  });
}