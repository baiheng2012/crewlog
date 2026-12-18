import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/db/app_database.dart';
import '../data/repositories/report_repository.dart';
import '../domain/report.dart';

/// 数据库单例。App 退出（ProviderScope 销毁）时关闭连接。
/// 测试中用 overrideWithValue 换成内存数据库。
final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase.open();
  ref.onDispose(db.close);
  return db;
});

/// 日报仓储：依赖数据库
final reportRepositoryProvider = Provider<ReportRepository>(
  (ref) => ReportRepository(ref.watch(databaseProvider)),
);

/// 列表页数据：数据库变化时自动推送新列表
final reportSummariesProvider = StreamProvider<List<ReportSummary>>(
  (ref) => ref.watch(reportRepositoryProvider).watchSummaries(),
);