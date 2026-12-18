
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app/providers.dart';
import 'app/router.dart';
import 'data/photos/photo_store.dart';

Future<void> main() async {
  // 在 runApp 之前调用插件（path_provider），必须先初始化绑定
  WidgetsFlutterBinding.ensureInitialized();
  final supportDir = await getApplicationSupportDirectory();

  runApp(ProviderScope(
    overrides: [
      photoStoreProvider.overrideWithValue(
        PhotoStore(Directory(p.join(supportDir.path, 'photos'))),
      ),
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