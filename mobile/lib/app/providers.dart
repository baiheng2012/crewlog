import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/db/app_database.dart';
import '../data/repositories/report_repository.dart';
import '../domain/report.dart';
import '../data/repositories/sync_log_repository.dart'; // 放到文件顶部的 import 区

import '../data/photos/photo_store.dart';

/// 照片存储需要先异步获取目录，所以在 main() 里创建后注入。
/// 没有注入就直接报错，比悄悄用错目录要好。
final photoStoreProvider = Provider<PhotoStore>(
  (ref) => throw UnimplementedError('photoStoreProvider must be overridden in main()'),
);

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


final syncLogRepositoryProvider = Provider<SyncLogRepository>(
  (ref) => SyncLogRepository(ref.watch(databaseProvider)),
);

final syncLogProvider = StreamProvider<List<SyncLogEntry>>(
  (ref) => ref.watch(syncLogRepositoryProvider).watchRecent(),
);

final photoUploadCountsProvider = StreamProvider<({int pending, int failed})>(
  (ref) => ref.watch(syncLogRepositoryProvider).watchPhotoCounts(),
);