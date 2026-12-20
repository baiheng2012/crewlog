import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/api/dio_sync_api.dart';
import '../sync/simulated_offline_sync_api.dart';
import '../sync/sync_api.dart';
import '../sync/sync_coordinator.dart';
import '../sync/sync_engine.dart';
import 'providers.dart';
import 'settings.dart';

/// 同步 API：由设置决定用真实 HTTP，还是“模拟离线”
final syncApiProvider = Provider<SyncApi>((ref) {
  final settings = ref.watch(syncSettingsProvider);
  if (settings.simulateOffline) {
    return const SimulatedOfflineSyncApi();
  }
  return DioSyncApi(baseUrl: settings.baseUrl, deviceKey: settings.deviceKey);
});

final syncEngineProvider = Provider<SyncEngine>(
  (ref) => SyncEngine(
    db: ref.watch(databaseProvider),
    api: ref.watch(syncApiProvider),
    photos: ref.watch(photoStoreProvider),
  ),
);

/// 触发同步的外部事件：网络恢复、App 回到前台。
/// 平台相关的代码集中在这里，测试中替换成空流
final syncWakeupsProvider = Provider<Stream<void>>((ref) {
  final controller = StreamController<void>.broadcast();
  final connectivity = Connectivity().onConnectivityChanged.listen((results) {
    if (results.any((r) => r != ConnectivityResult.none)) {
      controller.add(null);
    }
  });
  final lifecycle = AppLifecycleListener(onResume: () => controller.add(null));
  ref.onDispose(() {
    connectivity.cancel();
    lifecycle.dispose();
    controller.close();
  });
  return controller.stream;
});

/// 设置变化时，API → 引擎 → 调度器会依次重建；新的调度器一创建就立即同步一次
final syncCoordinatorProvider = Provider<SyncCoordinator>((ref) {
  final coordinator = SyncCoordinator(
    engine: ref.watch(syncEngineProvider),
    wakeups: ref.watch(syncWakeupsProvider),
    periodic: const Duration(seconds: 60),
  );
  ref.onDispose(coordinator.dispose);
  unawaited(coordinator.requestSync(force: true));
  return coordinator;
});

/// 界面订阅的同步状态：先给出当前值，再跟随变化
final syncActivityProvider = StreamProvider<SyncActivity>((ref) async* {
  final coordinator = ref.watch(syncCoordinatorProvider);
  yield coordinator.current;
  yield* coordinator.changes;
});

final pendingCountProvider = StreamProvider<int>(
  (ref) => ref.watch(reportRepositoryProvider).watchPendingCount(),
);