import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/api/dio_sync_api.dart';
import '../sync/sync_api.dart';
import '../sync/sync_coordinator.dart';
import '../sync/sync_engine.dart';
import 'providers.dart';

/// 同步服务器配置。下一步改为在设置页可编辑并持久化
class SyncConfig {
  const SyncConfig({required this.baseUrl, required this.deviceKey});
  final String baseUrl;
  final String deviceKey;
}

final syncConfigProvider = Provider<SyncConfig>(
  (ref) => const SyncConfig(
    // Android 模拟器里，10.0.2.2 指向电脑本机的 localhost
    baseUrl: 'http://10.0.2.2:5080',
    // 与后端 appsettings.Development.json 里的演示设备 Key 一致
    deviceKey: 'dev-only-device-key',
  ),
);

final syncApiProvider = Provider<SyncApi>((ref) {
  final config = ref.watch(syncConfigProvider);
  return DioSyncApi(baseUrl: config.baseUrl, deviceKey: config.deviceKey);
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

final syncCoordinatorProvider = Provider<SyncCoordinator>((ref) {
  final coordinator = SyncCoordinator(
    engine: ref.watch(syncEngineProvider),
    wakeups: ref.watch(syncWakeupsProvider),
    periodic: const Duration(seconds: 60),
  );
  ref.onDispose(coordinator.dispose);
  // 第一次被使用时（列表页打开）立即同步一次
  unawaited(coordinator.requestSync());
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