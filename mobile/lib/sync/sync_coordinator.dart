import 'dart:async';

import '../core/clock.dart';
import 'sync_engine.dart';

/// 同步活动的快照，供界面显示
class SyncActivity {
  const SyncActivity({this.running = false, this.lastRunAt, this.lastResult, this.lastError});

  final bool running;
  final DateTime? lastRunAt;
  final SyncRunResult? lastResult;

  /// 引擎抛出的未预料异常（正常的网络错误不会出现在这里）
  final String? lastError;

  SyncActivity copyWith({bool? running}) => SyncActivity(
        running: running ?? this.running,
        lastRunAt: lastRunAt,
        lastResult: lastResult,
        lastError: lastError,
      );
}

/// 同步调度器：决定“什么时候”运行同步引擎；引擎负责“怎么”同步。
/// 纯 Dart：外部事件（网络恢复、回到前台）通过 wakeups 流传进来
class SyncCoordinator {
  SyncCoordinator({
    required this._engine,
    Stream<void>? wakeups,
    Duration? periodic,
    Clock? now,
  }) : _now = now ?? DateTime.now {
    // 网络恢复、回到前台：环境变了，立即重试，不等退避
    _wakeupSubscription = wakeups?.listen((_) => requestSync(force: true));
    if (periodic != null) {
      // 后台轮询遵守退避
      _periodicTimer = Timer.periodic(periodic, (_) => requestSync());
    }
  }

  final SyncEngine _engine;
  final Clock _now;
  StreamSubscription<void>? _wakeupSubscription;
  Timer? _periodicTimer;
  Timer? _retryTimer;
  final _changes = StreamController<SyncActivity>.broadcast();

  SyncActivity _current = const SyncActivity();
  Future<void>? _running;
  bool _rerunRequested = false;
  bool _forceNext = false;
  bool _disposed = false;

  SyncActivity get current => _current;
  Stream<SyncActivity> get changes => _changes.stream;

  /// 请求一次同步。
  /// force：跳过退避等待（用户操作、网络恢复、设置变更时使用）。
  /// 正在同步时不会并发运行，而是在本轮结束后再跑一轮，保证刚提交的修改不会被漏掉
  Future<void> requestSync({bool force = false}) {
    if (_disposed) return Future.value();
    _forceNext = _forceNext || force;
    final running = _running;
    if (running != null) {
      _rerunRequested = true;
      return running;
    }
    return _running = _loop().whenComplete(() => _running = null);
  }

  Future<void> _loop() async {
    do {
      _rerunRequested = false;
      final force = _forceNext;
      _forceNext = false;
      _emit(_current.copyWith(running: true));
      try {
        final result = await _engine.runOnce(ignoreBackoff: force);
        _scheduleRetry(result.retryAt);
        _emit(SyncActivity(lastRunAt: _now(), lastResult: result));
      } catch (e) {
        // 引擎已经处理了所有预期内的错误；走到这里说明是程序缺陷或数据库异常
        _emit(SyncActivity(lastRunAt: _now(), lastResult: _current.lastResult, lastError: '$e'));
      }
    } while (_rerunRequested && !_disposed);
  }

  /// 引擎说“某个时间再试”，就在那个时间自动触发一次（遵守退避，不 force）
  void _scheduleRetry(DateTime? at) {
    _retryTimer?.cancel();
    _retryTimer = null;
    if (at == null || _disposed) return;
    final delay = at.difference(_now());
    _retryTimer = Timer(delay.isNegative ? Duration.zero : delay, requestSync);
  }

  void _emit(SyncActivity activity) {
    _current = activity;
    if (!_changes.isClosed) {
      _changes.add(activity);
    }
  }

  void dispose() {
    _disposed = true;
    _wakeupSubscription?.cancel();
    _periodicTimer?.cancel();
    _retryTimer?.cancel();
    _changes.close();
  }
}