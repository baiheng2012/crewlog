import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app/providers.dart';
import 'app/router.dart';
import 'app/settings.dart';
import 'data/photos/photo_store.dart';

Future<void> main() async {
  // 在 runApp 之前调用插件，必须先初始化绑定
  WidgetsFlutterBinding.ensureInitialized();

  // 启动前先准备好异步资源，之后的代码就都是同步的
  final supportDir = await getApplicationSupportDirectory();
  final settingsStore = PlatformSettingsStore();
  final initialSettings = await settingsStore.load();

  runApp(ProviderScope(
    overrides: [
      photoStoreProvider.overrideWithValue(
        PhotoStore(Directory(p.join(supportDir.path, 'photos'))),
      ),
      settingsStoreProvider.overrideWithValue(settingsStore),
      initialSyncSettingsProvider.overrideWithValue(initialSettings),
    ],
    child: const CrewLogApp(),
  ));
}

/// 根组件：主题 + 路由
class CrewLogApp extends ConsumerWidget {
  const CrewLogApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'CrewLog',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1F6FEB)),
      ),
      routerConfig: ref.watch(routerProvider),
    );
  }
}