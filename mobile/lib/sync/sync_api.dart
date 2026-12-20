

/// 照片上传的结果。暂时性失败（断网、5xx）用异常表示，不在这里
enum PhotoUploadResult {
  uploaded, // 服务器已保存（包括重复上传）
  rejected, // 服务器永久拒绝（过大、格式不对、内容冲突），重试也不会成功
}
/// 同步 API 的抽象。引擎只依赖这个接口：
/// 真实实现（dio + HTTP）在接后端时写，测试里用可编排的假实现。

abstract interface class SyncApi {
  /// 提交一份日报。baseVersion 为 null 表示新日报
  Future<PushResult> pushReport({
    required String reportId,
    required String opId,
    required int? baseVersion,
    required Map<String, Object?> payload,
  });



  /// 上传一张照片。photoId 就是幂等键，重复上传是安全的
  Future<PhotoUploadResult> uploadPhoto({
    required String reportId,
    required String photoId,
    required List<int> bytes,
    required String sha256,
  });

}




/// 服务器对一次提交的明确答复。sealed：switch 时编译器会检查是否覆盖了所有情况
sealed class PushResult {
  const PushResult();
}

/// 200/201：已接受，附带服务器的新版本号
final class PushAccepted extends PushResult {
  const PushAccepted(this.version);
  final int version;
}

/// 409：版本冲突，或同一班组同一天已有日报
final class PushConflict extends PushResult {
  const PushConflict({
    required this.kind,
    this.conflictId,
    this.serverVersion,
    this.serverCopy,
  });

  /// 'version-conflict' 或 'duplicate-crew-day'
  final String kind;

  /// 服务端冲突记录的 ID；重复日报没有
  final String? conflictId;

  /// 服务器当前的版本号；重复日报没有
  final int? serverVersion;

  /// 服务器当前的完整日报；重复日报没有
  final Map<String, Object?>? serverCopy;
}
/// 400/422：服务器拒绝，重试也不会成功
final class PushRejected extends PushResult {
  const PushRejected(this.errors);
  final List<String> errors;
}

/// 可以稍后重试的失败：断网、超时、5xx
class SyncTransientException implements Exception {
  SyncTransientException(this.message);
  final String message;

  @override
  String toString() => 'SyncTransientException: $message';
}

/// 401：设备凭证无效。重试没有用，需要用户重新配置设备
class SyncAuthException implements Exception {
  SyncAuthException(this.message);
  final String message;

  @override
  String toString() => 'SyncAuthException: $message';
}