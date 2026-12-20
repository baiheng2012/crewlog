import 'sync_api.dart';

/// “模拟离线”：所有请求都像断网一样失败。
/// 走的是和真实断网完全相同的路径（暂时性异常 → 退避 → 重试），
/// 所以演示出来的就是真实的离线行为，不是特意做出来的界面效果
class SimulatedOfflineSyncApi implements SyncApi {
  const SimulatedOfflineSyncApi();

  @override
  Future<PushResult> pushReport({
    required String reportId,
    required String opId,
    required int? baseVersion,
    required Map<String, Object?> payload,
  }) async =>
      throw SyncTransientException('Offline (simulated)');

  @override
  Future<PhotoUploadResult> uploadPhoto({
    required String reportId,
    required String photoId,
    required List<int> bytes,
    required String sha256,
  }) async =>
      throw SyncTransientException('Offline (simulated)');
}