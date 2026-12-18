import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/demo_data.dart';
import '../../app/providers.dart';
import '../../data/repositories/report_repository.dart';
import '../../domain/report.dart';

/// 日报编辑页：reportId 为 null 时新建，否则编辑已有日报
class ReportEditPage extends ConsumerStatefulWidget {
  const ReportEditPage({super.key, this.reportId});

  final String? reportId;

  @override
  ConsumerState<ReportEditPage> createState() => _ReportEditPageState();
}

class _ReportEditPageState extends ConsumerState<ReportEditPage> {
  DailyReport? _base;
  String _crewId = '';
  String _reportDate = '';
  final _notes = TextEditingController();
  final _equipment = <_EquipmentLineForm>[];
  final _materials = <_MaterialLineForm>[];
  List<String> _errors = const [];
  bool _saving = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    final repo = ref.read(reportRepositoryProvider);
    final id = widget.reportId;
    if (id == null) {
      // 新建：同步完成，不需要加载状态
      _apply(repo.newReport(crewId: kDemoCrews.first, date: DateTime.now()));
    } else {
      _loadExisting(repo, id);
    }
  }

  Future<void> _loadExisting(ReportRepository repo, String id) async {
    final report = await repo.getReport(id);
    if (!mounted) return; // 加载期间用户可能已经返回
    setState(() {
      if (report == null) {
        _loadError = 'Report not found.';
      } else {
        _apply(report);
      }
    });
  }

  /// 把日报内容填进表单控件
  void _apply(DailyReport r) {
    _base = r;
    _crewId = r.crewId;
    _reportDate = r.reportDate;
    _notes.text = r.notes;
    _equipment.addAll(r.equipment.map(_EquipmentLineForm.from));
    _materials.addAll(r.materials.map(_MaterialLineForm.from));
  }

  /// 从表单拼出一份新的日报（保留原 id 和同步字段）
  DailyReport _buildReport() => _base!.copyWith(
        crewId: _crewId,
        reportDate: _reportDate,
        notes: _notes.text.trim(),
        equipment: [for (final l in _equipment) l.toLine()],
        materials: [for (final l in _materials) l.toLine()],
      );

  Future<void> _save({required bool submit}) async {
    setState(() {
      _saving = true;
      _errors = const [];
    });
    final repo = ref.read(reportRepositoryProvider);
    try {
      final report = _buildReport();
      if (submit) {
        await repo.submit(report);
      } else {
        await repo.saveDraft(report);
      }
      if (!mounted) return;
      // ScaffoldMessenger 在 App 级别，返回列表页后提示仍然可见
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(submit ? 'Report submitted. It will sync when online.' : 'Draft saved.'),
      ));
      context.pop();
    } on ReportValidationException catch (e) {
      setState(() => _errors = e.errors);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickDate() async {
    final current = DateTime.tryParse(_reportDate) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 7)),
    );
    if (picked != null) {
      setState(() => _reportDate = DailyReport.formatDate(picked));
    }
  }

  void _removeEquipment(int i) {
    final removed = _equipment[i];
    setState(() => _equipment.removeAt(i));
    // 等这一帧画完再释放控制器
    WidgetsBinding.instance.addPostFrameCallback((_) => removed.dispose());
  }

  void _removeMaterial(int i) {
    final removed = _materials[i];
    setState(() => _materials.removeAt(i));
    WidgetsBinding.instance.addPostFrameCallback((_) => removed.dispose());
  }

  @override
  void dispose() {
    _notes.dispose();
    for (final l in _equipment) {
      l.dispose();
    }
    for (final l in _materials) {
      l.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.reportId == null ? 'New report' : 'Edit report';

    if (_loadError != null) {
      return Scaffold(appBar: AppBar(title: Text(title)), body: Center(child: Text(_loadError!)));
    }
    if (_base == null) {
      return Scaffold(
        appBar: AppBar(title: Text(title)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    // 已有日报的班组可能不在演示列表里，合并进去，否则下拉框会报错
    final crews = {...kDemoCrews, if (_crewId.isNotEmpty) _crewId}.toList();

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_errors.isNotEmpty) _ErrorBanner(errors: _errors),
          DropdownButtonFormField<String>(
            initialValue: _crewId,
            decoration: const InputDecoration(labelText: 'Crew'),
            items: [for (final c in crews) DropdownMenuItem(value: c, child: Text(c))],
            onChanged: (v) => setState(() => _crewId = v ?? _crewId),
          ),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.calendar_today),
            title: const Text('Report date'),
            subtitle: Text(_reportDate),
            onTap: _pickDate,
          ),
          TextField(
            controller: _notes,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Notes'),
          ),
          const SizedBox(height: 24),
          _SectionHeader(
            title: 'Equipment',
            actionLabel: 'Add equipment',
            onAdd: () => setState(() => _equipment.add(_EquipmentLineForm())),
          ),
          for (var i = 0; i < _equipment.length; i++) _equipmentCard(i),
          const SizedBox(height: 24),
          _SectionHeader(
            title: 'Materials',
            actionLabel: 'Add material',
            onAdd: () => setState(() => _materials.add(_MaterialLineForm())),
          ),
          for (var i = 0; i < _materials.length; i++) _materialCard(i),
        ],
      ),
      // 按钮固定在底部，不随列表滚动
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _saving ? null : () => _save(submit: false),
                  child: const Text('Save draft'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: _saving ? null : () => _save(submit: true),
                  child: const Text('Submit'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _equipmentCard(int i) {
    final line = _equipment[i];
    return Card(
      // ObjectKey 绑定到这一行对象：删除中间一行时，其他行的输入不会错位
      key: ObjectKey(line),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    key: Key('equipment-$i-code'),
                    controller: line.code,
                    decoration: const InputDecoration(labelText: 'Equipment'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: TextField(
                    key: Key('equipment-$i-hours'),
                    controller: line.hours,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Hours'),
                  ),
                ),
                IconButton(
                  tooltip: 'Remove line',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _removeEquipment(i),
                ),
              ],
            ),
            TextField(
              controller: line.operator,
              decoration: const InputDecoration(labelText: 'Operator'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _materialCard(int i) {
    final line = _materials[i];
    return Card(
      key: ObjectKey(line),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    key: Key('material-$i-name'),
                    controller: line.material,
                    decoration: const InputDecoration(labelText: 'Material'),
                  ),
                ),
                IconButton(
                  tooltip: 'Remove line',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _removeMaterial(i),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: Key('material-$i-quantity'),
                    controller: line.quantity,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Quantity'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: line.unit,
                    decoration: const InputDecoration(labelText: 'Unit'),
                  ),
                ),
              ],
            ),
            TextField(
              controller: line.ticket,
              decoration: const InputDecoration(labelText: 'Delivery ticket'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 分组标题 + 添加按钮
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.actionLabel, required this.onAdd});

  final String title;
  final String actionLabel;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const Spacer(),
        TextButton.icon(onPressed: onAdd, icon: const Icon(Icons.add), label: Text(actionLabel)),
      ],
    );
  }
}

/// 页面顶部的校验错误列表
class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.errors});

  final List<String> errors;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Please fix the following:',
              style: TextStyle(color: scheme.onErrorContainer, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          for (final e in errors) Text('• $e', style: TextStyle(color: scheme.onErrorContainer)),
        ],
      ),
    );
  }
}

/// 一行设备的输入控件
class _EquipmentLineForm {
  _EquipmentLineForm();

  _EquipmentLineForm.from(EquipmentLine line) {
    code.text = line.equipmentCode;
    hours.text = _formatNumber(line.hours);
    operator.text = line.operatorName;
  }

  final code = TextEditingController();
  final hours = TextEditingController();
  final operator = TextEditingController();

  // 解析失败当作 0，交给 validate() 报“必须大于 0”，不在这里重复校验
  EquipmentLine toLine() => EquipmentLine(
        equipmentCode: code.text.trim(),
        hours: double.tryParse(hours.text.trim()) ?? 0,
        operatorName: operator.text.trim(),
      );

  void dispose() {
    code.dispose();
    hours.dispose();
    operator.dispose();
  }
}

/// 一行材料的输入控件
class _MaterialLineForm {
  _MaterialLineForm();

  _MaterialLineForm.from(MaterialLine line) {
    material.text = line.material;
    quantity.text = _formatNumber(line.quantity);
    unit.text = line.unit;
    ticket.text = line.deliveryTicket;
  }

  final material = TextEditingController();
  final quantity = TextEditingController();
  final unit = TextEditingController();
  final ticket = TextEditingController();

  MaterialLine toLine() => MaterialLine(
        material: material.text.trim(),
        quantity: double.tryParse(quantity.text.trim()) ?? 0,
        unit: unit.text.trim(),
        deliveryTicket: ticket.text.trim(),
      );

  void dispose() {
    material.dispose();
    quantity.dispose();
    unit.dispose();
    ticket.dispose();
  }
}

/// 18.0 显示为 "18"，6.5 显示为 "6.5"
String _formatNumber(double n) => n == n.roundToDouble() ? n.toInt().toString() : n.toString();