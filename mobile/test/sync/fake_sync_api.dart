import 'package:crewlog/sync/sync_api.dart';

/// 记录一次 pushReport 调用，供断言
class PushCall {
  PushCall(this.reportId, this.opId, this.baseVersion, this.payload);
  final String reportId;
  final String opId;
  final int? baseVersion;
  final Map<String, Object?> payload;
}

/// 可编排的假服务器：按顺序返回预先安排好的结果；没有安排时默认接受，版本号递增
class FakeSyncApi implements SyncApi {
  final pushCalls = <PushCall>[];
  final uploadedPhotoIds = <String>[];

  final _pushScript = <Object>[];
  final _photoScript = <Object>[];
  int _nextVersion = 1;

  /// 在下一次 pushReport 处理期间执行一次，用来模拟“请求在路上时用户又改了日报”
  Future<void> Function()? duringNextPush;

  /// 安排下一次 pushReport 的结果：PushResult 直接返回，Exception 则抛出
  void scriptPush(Object resultOrException) => _pushScript.add(resultOrException);

  /// 安排下一次 uploadPhoto 抛出的异常
  ///void scriptPhotoFailure(Exception e) => _photoScript.add(e);
  /// 安排下一次 uploadPhoto 的结果：PhotoUploadResult 直接返回，Exception 则抛出
  void scriptPhoto(Object resultOrException) => _photoScript.add(resultOrException);

  @override
  Future<PushResult> pushReport({
    required String reportId,
    required String opId,
    required int? baseVersion,
    required Map<String, Object?> payload,
  }) async {
    pushCalls.add(PushCall(reportId, opId, baseVersion, payload));

    final hook = duringNextPush;
    if (hook != null) {
      duringNextPush = null;
      await hook();
    }

    if (_pushScript.isNotEmpty) {
      final next = _pushScript.removeAt(0);
      if (next is Exception) throw next;
      return next as PushResult;
    }
    return PushAccepted(_nextVersion++);
  }


  @override
  Future<PhotoUploadResult> uploadPhoto({
    required String reportId,
    required String photoId,
    required List<int> bytes,
    required String sha256,
  }) async {
    if (_photoScript.isNotEmpty) {
      final next = _photoScript.removeAt(0);
      if (next is Exception) throw next;
      return next as PhotoUploadResult;
    }
    uploadedPhotoIds.add(photoId);
    return PhotoUploadResult.uploaded;
  }
}

/// 永远连不上服务器：页面测试里让日报保持 Pending sync 状态
class AlwaysOfflineSyncApi implements SyncApi {
  @override
  Future<PushResult> pushReport({
    required String reportId,
    required String opId,
    required int? baseVersion,
    required Map<String, Object?> payload,
  }) async =>
      throw SyncTransientException('Offline (test)');

  @override
  Future<PhotoUploadResult> uploadPhoto({
    required String reportId,
    required String photoId,
    required List<int> bytes,
    required String sha256,
  }) async =>
      throw SyncTransientException('Offline (test)');
}