import 'package:material_ui/material_ui.dart';

// 应用入口。之后会在 runApp 外面包一层 ProviderScope（Riverpod 依赖注入）。
void main() {
  runApp(const CrewLogApp());
}

// 根组件：负责主题和首页。路由（go_router）在做列表页/编辑页时接入。
class CrewLogApp extends StatelessWidget {
  const CrewLogApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CrewLog',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        // 用一个种子色生成整套配色，后面不用再逐个调颜色
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1F6FEB)),
      ),
      home: const HomePlaceholder(),
    );
  }
}

// 临时首页：只用来确认工程能在模拟器上跑起来，之后换成日报列表页。
class HomePlaceholder extends StatelessWidget {
  const HomePlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('CrewLog')),
      body: const Center(
        child: Text('Offline-first daily reports'),
      ),
    );
  }
}