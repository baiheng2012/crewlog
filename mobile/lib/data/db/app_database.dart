import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/report.dart';
import 'tables.dart';

// 由 build_runner 生成，不要手改
part 'app_database.g.dart';

//@DriftDatabase(tables: [DailyReports, ReportEquipment, ReportMaterials, Outbox])
@DriftDatabase(tables: [DailyReports, ReportEquipment, ReportMaterials, Outbox, Photos])

class AppDatabase extends _$AppDatabase {
  // 接收任意执行器：App 里用文件数据库，测试里用内存数据库
  AppDatabase(super.executor);

  /// App 运行时使用：数据库文件放在应用支持目录，用户看不到也不会被备份工具乱动
  factory AppDatabase.open() => AppDatabase(
        driftDatabase(
          name: 'crewlog',
          native: const DriftNativeOptions(
            databaseDirectory: getApplicationSupportDirectory,
          ),
        ),
      );



  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        // 逐版本升级：每个版本一个 if，已发布的步骤永远不改，只往后追加
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.createTable(photos);
          }
          if (from < 3) {
            await m.addColumn(dailyReports, dailyReports.conflictKind);
            await m.addColumn(dailyReports, dailyReports.conflictServerVersion);
            await m.addColumn(dailyReports, dailyReports.conflictServerCopy);
          }
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );


}