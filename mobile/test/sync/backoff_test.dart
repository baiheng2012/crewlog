import 'package:crewlog/sync/backoff.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('doubles the delay with each failure', () {
    // 随机数固定为最大值附近，得到每档的上限
    final backoff = Backoff(random: () => 1.0);
    expect(backoff.delayFor(1), const Duration(seconds: 2));
    expect(backoff.delayFor(2), const Duration(seconds: 4));
    expect(backoff.delayFor(3), const Duration(seconds: 8));
  });

  test('never waits longer than the cap', () {
    final backoff = Backoff(random: () => 1.0);
    expect(backoff.delayFor(9), const Duration(minutes: 5));
    expect(backoff.delayFor(1000), const Duration(minutes: 5));
  });

  test('jitter keeps at least half of the delay', () {
    final backoff = Backoff(random: () => 0.0);
    expect(backoff.delayFor(1), const Duration(seconds: 1));
    expect(backoff.delayFor(3), const Duration(seconds: 4));
  });
}