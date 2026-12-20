import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/settings.dart';
import '../../app/sync_providers.dart';
import '../../sync/sync_coordinator.dart';

/// 列表页顶部的同步状态条：班组长一眼就能看出“还有没有没传上去的”
class SyncStatusBar extends ConsumerWidget {
  const SyncStatusBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(syncSettingsProvider);
    final activity = ref.watch(syncActivityProvider).value ?? const SyncActivity();
    final pending = ref.watch(pendingCountProvider).value ?? 0;
    final result = activity.lastResult;

    // 优先级从高到低：未配置 > 模拟离线 > 正在同步 > 认证失败 > 程序错误 > 有待同步 > 全部完成
    final (message, color) = switch (activity) {
      _ when !settings.isConfigured =>
        ('Sync is not set up. Open settings to add the server and device key.', Colors.red),
      _ when settings.simulateOffline => ('Simulated offline · $pending waiting to sync', Colors.blueGrey),
      SyncActivity(running: true) => ('Syncing…', Colors.blue),
      _ when result?.authRequired ?? false => ('Device key was rejected. Check settings.', Colors.red),
      SyncActivity(lastError: final error?) => ('Sync error: $error', Colors.red),
      _ when pending > 0 && result?.retryAt != null =>
        ('$pending waiting to sync · server unreachable, retrying automatically', Colors.orange),
      _ when pending > 0 => ('$pending waiting to sync', Colors.orange),
      SyncActivity(lastRunAt: final at?) => ('All reports synced · ${_time(at)}', Colors.green),
      _ => ('Not synced yet', Colors.grey),
    };

    return Material(
      color: color.withValues(alpha: 0.10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
        child: Row(
          children: [
            Icon(Icons.sync, size: 18, color: color.shade800),
            const SizedBox(width: 8),
            Expanded(child: Text(message, style: TextStyle(color: color.shade800))),
            TextButton(
              // 用户主动同步：跳过退避，立即重试
              onPressed: activity.running
                  ? null
                  : () => ref.read(syncCoordinatorProvider).requestSync(force: true),
              child: const Text('Sync now'),
            ),
          ],
        ),
      ),
    );
  }

  static String _time(DateTime t) {
    final local = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.hour)}:${two(local.minute)}';
  }
}