import 'package:flutter_test/flutter_test.dart';
import 'package:crewlog/main.dart';

void main() {
  // 冒烟测试：应用能启动，并且首页显示标题和副标题。
  // 它的主要价值是让 CI 里的 flutter test 从第一天起就有东西可跑。
  testWidgets('app starts and shows title', (tester) async {
    await tester.pumpWidget(const CrewLogApp());

    expect(find.text('CrewLog'), findsOneWidget);
    expect(find.text('Offline-first daily reports'), findsOneWidget);
  });
}