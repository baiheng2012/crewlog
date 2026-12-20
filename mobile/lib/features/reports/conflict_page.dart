import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/sync_providers.dart';
import '../../domain/report.dart';

/// 冲突处理页：版本冲突时左右对比并选择保留哪个版本；同班组同日冲突时引导用户修改
class ConflictPage extends ConsumerStatefulWidget {
  const ConflictPage({super.key, required this.reportId});

  final String reportId;

  @override
  ConsumerState<ConflictPage> createState() => _ConflictPageState();
}

class _ConflictPageState extends ConsumerState<ConflictPage> {
  ReportConflict? _conflict;
  bool _loaded = false;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final conflict = await ref.read(reportRepositoryProvider).getConflict(widget.reportId);
    if (!mounted) return;
    setState(() {
      _conflict = conflict;
      _loaded = true;
    });
  }

  /// 保留我的：覆盖服务器上的修改，必须二次确认
  Future<void> _keepMine() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Overwrite the server version?'),
        content: const Text(
          'The changes made on the server will be replaced by your version.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Overwrite')),
        ],
      ),
    );
    if (confirmed != true) return;

    await _run(() async {
      await ref.read(reportRepositoryProvider).resolveKeepMine(widget.reportId);
      unawaited(ref.read(syncCoordinatorProvider).requestSync(force: true));
    }, 'Your version will be sent to the server.');
  }

  /// 采用服务器的：只丢弃本机的修改，不影响别人
  Future<void> _useServer() async {
    await _run(() async {
      final removedFiles = await ref.read(reportRepositoryProvider).resolveUseServer(widget.reportId);
      // 数据库已提交，再删除不再属于这份日报的照片文件
      final store = ref.read(photoStoreProvider);
      for (final f in removedFiles) {
        await store.delete(f);
      }
    }, 'Server version kept.');
  }

  Future<void> _run(Future<void> Function() action, String doneMessage) async {
    setState(() => _working = true);
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(doneMessage)));
      context.pop();
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const title = Text('Resolve conflict');

    if (!_loaded) {
      return Scaffold(
        appBar: AppBar(title: title),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final conflict = _conflict;
    if (conflict == null) {
      return Scaffold(
        appBar: AppBar(title: title),
        body: const Center(child: Text('This report has no conflict to resolve.')),
      );
    }

    if (conflict.isDuplicateCrewDay) {
      return _MessageView(
        heading: 'Another report already exists for ${conflict.local.crewId} '
            'on ${conflict.local.reportDate}.',
        body: 'Only one report per crew per day is allowed. Change the date or the crew and '
            'submit again. If the other report is a mistake, ask the office to remove it.',
        reportId: widget.reportId,
      );
    }

    final server = conflict.server;
    if (server == null) {
      // 升级前产生的旧冲突没有服务器副本，只能编辑后重新提交
      return _MessageView(
        heading: 'The server rejected this report.',
        body: "The server's version is not available on this device. "
            'Edit the report and submit it again.',
        reportId: widget.reportId,
      );
    }

    final mine = conflict.local;
    final textTheme = Theme.of(context).textTheme;
    final changedBy = [
      if (server.updatedByDevice.isNotEmpty) 'changed by ${server.updatedByDevice}',
      if (server.updatedAt case final at?) 'at ${_dateTime(at)}',
    ].join(' ');

    return Scaffold(
      appBar: AppBar(title: title),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Someone changed this report on the server after your last sync. '
            'Choose which version to keep.',
          ),
          const SizedBox(height: 4),
          Text('Server version ${server.version} $changedBy', style: textTheme.bodySmall),
          const SizedBox(height: 16),
          const _CompareHeader(),
          _CompareRow(label: 'Crew', mine: mine.crewId, server: server.crewId),
          _CompareRow(label: 'Date', mine: mine.reportDate, server: server.reportDate),
          _CompareRow(label: 'Notes', mine: _text(mine.notes), server: _text(server.notes)),
          _CompareRow(
            label: 'Equipment',
            mine: _equipment(mine.equipment),
            server: _equipment(server.equipment),
          ),
          _CompareRow(
            label: 'Materials',
            mine: _materials(mine.materials),
            server: _materials(server.materials),
          ),
          _CompareRow(
            label: 'Photos',
            mine: '${mine.photos.length}',
            server: '${server.photoIds.length}',
          ),
          const SizedBox(height: 8),
          Text('Highlighted rows are different.', style: textTheme.bodySmall),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _working ? null : _useServer,
                  child: const Text('Use server version'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: _working ? null : _keepMine,
                  child: const Text('Keep mine'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _text(String s) => s.isEmpty ? '—' : s;

  static String _equipment(List<EquipmentLine> lines) => lines.isEmpty
      ? '—'
      : lines
          .map((l) => '${l.equipmentCode} ${_number(l.hours)} h'
              '${l.operatorName.isEmpty ? '' : ' (${l.operatorName})'}')
          .join('\n');

  static String _materials(List<MaterialLine> lines) => lines.isEmpty
      ? '—'
      : lines
          .map((l) => '${l.material} ${_number(l.quantity)} ${l.unit}'
              '${l.deliveryTicket.isEmpty ? '' : ' · ${l.deliveryTicket}'}')
          .join('\n');

  static String _number(double n) => n == n.roundToDouble() ? n.toInt().toString() : n.toString();

  static String _dateTime(DateTime t) {
    final local = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }
}

/// 对比表的列标题
class _CompareHeader extends StatelessWidget {
  const _CompareHeader();

  @override
  Widget build(BuildContext context) {
    const bold = TextStyle(fontWeight: FontWeight.w600);
    return const Column(
      children: [
        Row(
          children: [
            Expanded(child: Text('Yours', style: bold)),
            SizedBox(width: 12),
            Expanded(child: Text('Server', style: bold)),
          ],
        ),
        Divider(),
      ],
    );
  }
}

/// 对比表的一行：内容不同时整行高亮
class _CompareRow extends StatelessWidget {
  const _CompareRow({required this.label, required this.mine, required this.server});

  final String label;
  final String mine;
  final String server;

  @override
  Widget build(BuildContext context) {
    final different = mine != server;
    return Container(
      color: different ? Colors.amber.withValues(alpha: 0.18) : null,
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(mine)),
              const SizedBox(width: 12),
              Expanded(child: Text(server)),
            ],
          ),
        ],
      ),
    );
  }
}

/// 无法左右对比时的说明页：引导用户去编辑页修改后重新提交
class _MessageView extends StatelessWidget {
  const _MessageView({required this.heading, required this.body, required this.reportId});

  final String heading;
  final String body;
  final String reportId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Resolve conflict')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(heading, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(body),
            const SizedBox(height: 16),
            FilledButton(
              // 替换当前页：编辑页返回时直接回到列表，而不是回到冲突页
              onPressed: () => context.pushReplacement('/reports/$reportId'),
              child: const Text('Edit report'),
            ),
          ],
        ),
      ),
    );
  }
}