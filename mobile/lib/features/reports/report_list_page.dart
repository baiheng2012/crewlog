import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../sync/sync_status_bar.dart';
import 'sync_status_badge.dart';
import '../../domain/report.dart';


/// 日报列表页：顶部同步状态条，下面按日期倒序列出日报，点击进入编辑，右下角新建
class ReportListPage extends ConsumerWidget {
  const ReportListPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summaries = ref.watch(reportSummariesProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Daily reports'),
        actions: [
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings),
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
      body: Column(
        children: [
          // 同步状态条固定在顶部，不随列表滚动
          const SyncStatusBar(),
          Expanded(
            child: summaries.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Center(child: Text('Could not load reports: $error')),
              data: (items) {
                if (items.isEmpty) {
                  return const Center(child: Text('No reports yet. Tap + to create one.'));
                }
                return ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final r = items[i];
                    return ListTile(
                      title: Text('${r.reportDate} · ${r.crewId}'),
                      subtitle: Text('Updated ${_formatTime(r.localUpdatedAt)}'),
                      trailing: SyncStatusBadge(status: r.syncStatus),
                      // 冲突中的日报先进冲突处理页，不能直接编辑
                      onTap: () => context.push(
                        r.syncStatus == SyncStatus.conflict
                            ? '/reports/${r.id}/conflict'
                            : '/reports/${r.id}',
                      ),


                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'New report',
        onPressed: () => context.push('/reports/new'),
        child: const Icon(Icons.add),
      ),
    );
  }

  /// 显示本地时间的“月-日 时:分”
  static String _formatTime(DateTime t) {
    final local = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }
}