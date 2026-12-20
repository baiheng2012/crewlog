import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 同步相关的设置
class SyncSettings {
  const SyncSettings({
    required this.baseUrl,
    required this.deviceKey,
    this.simulateOffline = false,
  });

  /// 开发版默认连本机的开发服务器（模拟器里 10.0.2.2 = 电脑的 localhost）；
  /// 正式版默认为空，必须在设置页填写
  factory SyncSettings.defaults() => const SyncSettings(
        baseUrl: kDebugMode ? 'http://10.0.2.2:5080' : '',
        deviceKey: kDebugMode ? 'dev-only-device-key' : '',
      );

  final String baseUrl;
  final String deviceKey;

  /// 开启后所有同步请求都像断网一样失败（演示离线采集用）
  final bool simulateOffline;

  bool get isConfigured => baseUrl.isNotEmpty && deviceKey.isNotEmpty;

  SyncSettings copyWith({String? baseUrl, String? deviceKey, bool? simulateOffline}) => SyncSettings(
        baseUrl: baseUrl ?? this.baseUrl,
        deviceKey: deviceKey ?? this.deviceKey,
        simulateOffline: simulateOffline ?? this.simulateOffline,
      );
}

/// 设置的持久化。抽象成接口，测试里用内存实现，不依赖平台插件
abstract interface class SettingsStore {
  Future<SyncSettings> load();
  Future<void> save(SyncSettings settings);
}

/// 平台实现：普通设置存 SharedPreferences；设备 Key 是凭证，存进系统安全存储
/// （Android Keystore / iOS Keychain），不以明文形式落在磁盘上
class PlatformSettingsStore implements SettingsStore {
  PlatformSettingsStore({SharedPreferencesAsync? prefs, FlutterSecureStorage? secure})
      : _prefs = prefs ?? SharedPreferencesAsync(),
        _secure = secure ?? const FlutterSecureStorage();

  final SharedPreferencesAsync _prefs;
  final FlutterSecureStorage _secure;

  static const _baseUrlKey = 'sync.baseUrl';
  static const _simulateOfflineKey = 'sync.simulateOffline';
  static const _deviceKeyKey = 'sync.deviceKey';

  @override
  Future<SyncSettings> load() async {
    final defaults = SyncSettings.defaults();
    return SyncSettings(
      baseUrl: await _prefs.getString(_baseUrlKey) ?? defaults.baseUrl,
      deviceKey: await _secure.read(key: _deviceKeyKey) ?? defaults.deviceKey,
      simulateOffline: await _prefs.getBool(_simulateOfflineKey) ?? false,
    );
  }

  @override
  Future<void> save(SyncSettings settings) async {
    await _prefs.setString(_baseUrlKey, settings.baseUrl);
    await _prefs.setBool(_simulateOfflineKey, settings.simulateOffline);
    await _secure.write(key: _deviceKeyKey, value: settings.deviceKey);
  }
}

/// 在 main() 里注入：存储实例，以及启动时已经读好的设置
final settingsStoreProvider = Provider<SettingsStore>(
  (ref) => throw UnimplementedError('settingsStoreProvider must be overridden in main()'),
);
final initialSyncSettingsProvider = Provider<SyncSettings>(
  (ref) => throw UnimplementedError('initialSyncSettingsProvider must be overridden in main()'),
);

/// 当前设置。保存后，依赖它的 API、引擎、调度器会被 Riverpod 自动重建
class SyncSettingsController extends Notifier<SyncSettings> {
  @override
  SyncSettings build() => ref.watch(initialSyncSettingsProvider);

  Future<void> save(SyncSettings settings) async {
    await ref.read(settingsStoreProvider).save(settings);
    state = settings;
  }
}

final syncSettingsProvider =
    NotifierProvider<SyncSettingsController, SyncSettings>(SyncSettingsController.new);