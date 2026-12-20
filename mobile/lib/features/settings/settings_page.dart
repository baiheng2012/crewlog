import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/settings.dart';
import '../../data/api/dio_sync_api.dart';
import '../../data/db/tables.dart';
import '../../data/repositories/sync_log_repository.dart';

/// 设置页：服务器配置、模拟离线开关、同步日志
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  late final TextEditingController _baseUrl;
  late final TextEditingController _deviceKey;
  bool _showKey = false;
  bool _testing = false;
  ({bool ok, String message})? _testResult;
  String? _formError;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(syncSettingsProvider);
    _baseUrl = TextEditingController(text: settings.baseUrl);
    _deviceKey = TextEditingController(text: settings.deviceKey);
  }

  @override
  void dispose() {
    _baseUrl.dispose();
    _deviceKey.dispose();
    super.dispose();
  }

  /// 返回错误信息；null 表示通过
  String? _validate(String url, String key) {
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty) {
      return 'Enter a full server URL, for example http://10.0.2.2:5080.';
    }
    if (key.isEmpty) {
      return 'Device key is required.';
    }
    return null;
  }

  /// 用输入框里（尚未保存）的值测试连接
  Future<void> _testConnection() async {
    final url = _baseUrl.text.trim();
    final key = _deviceKey.text.trim();
    final error = _validate(url, key);
    if (error != null) {
      setState(() => _formError = error);
      return;
    }
    setState(() {
      _formError = null;
      _testing = true;
      _testResult = null;
    });
    final result = await DioSyncApi(baseUrl: url, deviceKey: key).checkConnection();
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testResult = result;
    });
  }

  Future<void> _save() async {
    final url = _baseUrl.text.trim();
    final key = _deviceKey.text.trim();
    final error = _validate(url, key);
    if (error != null) {
      setState(() => _formError = error);
      return;
    }
    final current = ref.read(syncSettingsProvider);
    await ref.read(syncSettingsProvider.notifier).save(current.copyWith(baseUrl: url, deviceKey: key));
    if (!mounted) return;
    setState(() => _formError = null);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Settings saved. Syncing with the new settings.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(syncSettingsProvider);
    final log = ref.watch(syncLogProvider);
    final photoCounts = ref.watch(photoUploadCountsProvider).value;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Server', style: textTheme.titleMedium),
          const SizedBox(height: 8),
          TextField(
            controller: _baseUrl,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Server URL',
              helperText: 'Android emulator: http://10.0.2.2:5080',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _deviceKey,
            obscureText: !_showKey,
            decoration: InputDecoration(
              labelText: 'Device key',
              suffixIcon: IconButton(
                tooltip: _showKey ? 'Hide key' : 'Show key',
                icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _showKey = !_showKey),
              ),
            ),
          ),
          if (_formError != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_formError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              OutlinedButton(
                onPressed: _testing ? null : _testConnection,
                child: Text(_testing ? 'Testing…' : 'Test connection'),
              ),
              const SizedBox(width: 12),
              FilledButton(onPressed: _save, child: const Text('Save')),
            ],
          ),
          if (_testResult case final result?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                result.message,
                style: TextStyle(color: result.ok ? Colors.green.shade800 : Colors.red.shade800),
              ),
            ),
          const Divider(height: 32),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Simulate offline'),
            subtitle: const Text(
              'Every sync request fails as if there were no network. Use it to demo offline capture.',
            ),
            value: settings.simulateOffline,
            onChanged: (value) => ref
                .read(syncSettingsProvider.notifier)
                .save(settings.copyWith(simulateOffline: value)),
          ),
          const Divider(height: 32),
          Text('Sync log', style: textTheme.titleMedium),
          if (photoCounts != null)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: Text(
                'Photos waiting to upload: ${photoCounts.pending} · rejected: ${photoCounts.failed}',
              ),
            ),
          ...log.when<List<Widget>>(
            loading: () => [const LinearProgressIndicator()],
            error: (error, _) => [Text('Could not load the sync log: $error')],
            data: (entries) => entries.isEmpty
                ? [const Text('Nothing has been queued yet.')]
                : [for (final entry in entries) _SyncLogTile(entry: entry)],
          ),
        ],
      ),
    );
  }
}

/// 同步日志的一行
class _SyncLogTile extends StatelessWidget {
  const _SyncLogTile({required this.entry});

  final SyncLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (entry.state) {
      OutboxState.done when entry.lastError == null => (Icons.check_circle, Colors.green),
      OutboxState.done => (Icons.error, Colors.red),
      OutboxState.inFlight => (Icons.cloud_upload, Colors.blue),
      OutboxState.queued => (Icons.schedule, Colors.orange),
    };
    // 只显示 op_id 的前 8 位，足够区分
    final shortOp = entry.opId.length > 8 ? entry.opId.substring(0, 8) : entry.opId;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${entry.reportDate ?? 'Unknown date'} · ${entry.crewId ?? 'Deleted report'}'),
                Text(
                  'Op $shortOp · ${entry.state.name} · attempts ${entry.attempts} · ${_time(entry.createdAt)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (entry.nextAttemptAt case final next?)
                  Text('Next retry at ${_time(next)}', style: Theme.of(context).textTheme.bodySmall),
                if (entry.lastError case final error?)
                  Text(error, style: TextStyle(color: Colors.red.shade800)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _time(DateTime t) {
    final local = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  }
}