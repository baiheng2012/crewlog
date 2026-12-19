import 'dart:math';

/// 指数退避 + 抖动：第 n 次失败后等待约 base × 2^(n-1)，不超过 cap。
class Backoff {
  Backoff({
    this.base = const Duration(seconds: 2),
    this.cap = const Duration(minutes: 5),
    double Function()? random,
  }) : _random = random ?? Random().nextDouble;

  final Duration base;
  final Duration cap;
  // 返回 [0, 1) 的随机数；测试里固定它，结果就可预测
  final double Function() _random;

  /// [failures]：这条操作累计失败的次数（从 1 开始）
  Duration delayFor(int failures) {
    final exponent = max(0, failures - 1);
    // 2^20 倍早已超过上限，直接取上限，避免整数溢出
    final raw = exponent >= 20 ? cap : base * pow(2, exponent).toInt();
    final capped = raw > cap ? cap : raw;
    // “等量抖动”：一半固定、一半随机。
    // 全场设备在同一时刻恢复网络时，不会在同一秒一起重试把服务器打垮
    final half = capped ~/ 2;
    return half + half * _random();
  }
}