import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/report.dart';
import 'tables.dart';

// 由 build_runner 生成，不要手改
part 'app_database.g.dart';

@DriftDatabase(tables: [DailyReports, ReportEquipment, ReportMaterials, Outbox])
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
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        beforeOpen: (details) async {
          // SQLite 默认不检查外键，每次打开连接都要手动开启
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );
}