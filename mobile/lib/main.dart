import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app/router.dart';

void main() {
  // ProviderScope 是 Riverpod 的根容器，所有 Provider 都存在它里面
  runApp(const ProviderScope(child: CrewLogApp()));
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