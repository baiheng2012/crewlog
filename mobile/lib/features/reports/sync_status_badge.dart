import 'package:material_ui/material_ui.dart';

import '../../domain/report.dart';

/// 同步状态徽章：列表每一行右侧显示，让班组长一眼看出哪些还没同步
class SyncStatusBadge extends StatelessWidget {
  const SyncStatusBadge({super.key, required this.status});

  final SyncStatus status;

  @override
  Widget build(BuildContext context) {
    // switch 表达式要求覆盖所有枚举值：以后新增状态，这里会编译报错提醒
    final (label, color) = switch (status) {
      SyncStatus.draft => ('Draft', Colors.grey),
      SyncStatus.pending => ('Pending sync', Colors.orange),
      SyncStatus.synced => ('Synced', Colors.green),
      SyncStatus.conflict => ('Conflict', Colors.red),
      SyncStatus.failed => ('Failed', Colors.red),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color),
      ),
      child: Text(
        label,
        style: TextStyle(color: color.shade800, fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }
}