import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/demo_data.dart';
import '../../app/providers.dart';
import '../../data/repositories/report_repository.dart';
import '../../domain/report.dart';
import '../../app/sync_providers.dart';


import 'dart:async';

import 'package:image_picker/image_picker.dart';

import '../../data/photos/photo_store.dart';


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

  final _photos = <ReportPhoto>[];
  // 本次进入页面后新拍的照片文件：没保存就退出时要删掉
  final _addedFiles = <String>{};
  // 本次移除的已保存照片文件：保存成功后才删
  final _removedFiles = <String>{};

  // 用于校验失败时滚回顶部，让用户看到错误提示
  final _scroll = ScrollController();

  bool _saved = false;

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
    _photos.addAll(r.photos);
  }

  /// 从表单拼出一份新的日报（保留原 id 和同步字段）
  DailyReport _buildReport() => _base!.copyWith(
        crewId: _crewId,
        reportDate: _reportDate,
        notes: _notes.text.trim(),
        equipment: [for (final l in _equipment) l.toLine()],
        materials: [for (final l in _materials) l.toLine()],
        photos: List.of(_photos),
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
        // 提交后立即尝试同步；有网络的话几秒内就会变成 Synced
        //unawaited(ref.read(syncCoordinatorProvider).requestSync());
        unawaited(ref.read(syncCoordinatorProvider).requestSync(force: true));
      } else {
             await repo.saveDraft(report);
      }

      // 数据库已确认，现在可以安全删除被移除的旧照片文件
      final store = ref.read(photoStoreProvider);
      for (final f in _removedFiles) {
        await store.delete(f);
      }
      _removedFiles.clear();
      _addedFiles.clear(); // 已经保存，不再是“临时文件”
      _saved = true;

      if (!mounted) return;
      // ScaffoldMessenger 在 App 级别，返回列表页后提示仍然可见
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(submit ? 'Report submitted. It will sync when online.' : 'Draft saved.'),
      ));
      context.pop();
    } on ReportValidationException catch (e) {
      setState(() => _errors = e.errors);
      // 错误提示在页面顶部，用户通常是在底部点的提交按钮，必须滚回去
      if (_scroll.hasClients) {
        await _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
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

  /// 弹出底部菜单：拍照或从相册选
  Future<void> _choosePhotoSource() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera),
              title: const Text('Take photo'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source != null) {
      await _addPhoto(source);
    }
  }

  Future<void> _addPhoto(ImageSource source) async {
    // 选图时就缩放到长边 1600 像素、JPEG 质量 80，现场流量和存储都省
    final picked = await ImagePicker().pickImage(
      source: source,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 80,
    );
    if (picked == null) return; // 用户取消

    final photo = await ref.read(photoStoreProvider).save(await picked.readAsBytes());
    if (!mounted) return;
    setState(() {
      _photos.add(photo);
      _addedFiles.add(photo.fileName);
    });
  }

  void _removePhoto(int i) {
    final photo = _photos[i];
    setState(() => _photos.removeAt(i));
    if (_addedFiles.remove(photo.fileName)) {
      // 本次新加、从未保存过：文件可以立即删除
      unawaited(ref.read(photoStoreProvider).delete(photo.fileName));
    } else {
      // 已保存过的照片：等保存成功再删文件
      _removedFiles.add(photo.fileName);
    }
  }


  @override
  void dispose() {
    // 没保存就离开：清理本次新拍的照片文件，避免磁盘上留下孤儿文件
    if (!_saved && _addedFiles.isNotEmpty) {
      final store = ref.read(photoStoreProvider);
      for (final f in _addedFiles) {
        unawaited(store.delete(f));
      }
    }
    _notes.dispose();
    _scroll.dispose();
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
        controller: _scroll,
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

          const SizedBox(height: 24),
          _SectionHeader(
            title: 'Photos',
            actionLabel: 'Add photo',
            onAdd: _choosePhotoSource,
          ),
          _PhotoGrid(
            photos: _photos,
            store: ref.read(photoStoreProvider),
            onRemove: _removePhoto,
          ),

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


/// 照片缩略图网格，每张右上角有删除按钮
class _PhotoGrid extends StatelessWidget {
  const _PhotoGrid({required this.photos, required this.store, required this.onRemove});

  final List<ReportPhoto> photos;
  final PhotoStore store;
  final void Function(int index) onRemove;

  @override
  Widget build(BuildContext context) {
    if (photos.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('No photos yet.'),
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var i = 0; i < photos.length; i++)
          Stack(
            key: ValueKey(photos[i].id),
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  store.fileFor(photos[i].fileName),
                  width: 96,
                  height: 96,
                  fit: BoxFit.cover,
                  // 只按缩略图尺寸解码，不把 1600 像素的原图整张放进内存
                  cacheWidth: 192,
                ),
              ),
              Positioned(
                top: 0,
                right: 0,
                child: IconButton.filledTonal(
                  tooltip: 'Remove photo',
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close),
                  onPressed: () => onRemove(i),
                ),
              ),
            ],
          ),
      ],
    );
  }
}
