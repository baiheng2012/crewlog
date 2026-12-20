import 'dart:convert';

import 'package:dio/dio.dart';

import '../../sync/sync_api.dart';

/// SyncApi 的 HTTP 实现：只负责把 HTTP 状态码翻译成引擎能理解的结果或异常，
/// 不包含任何重试逻辑（重试由引擎的退避机制统一负责）
class DioSyncApi implements SyncApi {
    DioSyncApi({required String baseUrl, required String deviceKey, Dio? dio})
      : _dio = dio ?? Dio() {
    final options = _dio.options;
    options.baseUrl = baseUrl;
    options.connectTimeout = const Duration(seconds: 10);
    options.sendTimeout = const Duration(seconds: 30);
    options.receiveTimeout = const Duration(seconds: 30);
    options.headers['X-Device-Key'] = deviceKey;
    // 所有状态码都由我们自己判断，不让 dio 对 4xx/5xx 抛异常
    options.validateStatus = (_) => true;
  }

  final Dio _dio;

  @override
  Future<PushResult> pushReport({
    required String reportId,
    required String opId,
    required int? baseVersion,
    required Map<String, Object?> payload,
  }) async {
    final response = await _send(() => _dio.put<Object?>(
          '/api/v1/reports/$reportId',
          // baseVersion 在发送时才拼进请求体（发件箱里单独存，方便变基）
          data: {...payload, 'baseVersion': baseVersion},
          options: Options(
            headers: {'Idempotency-Key': opId},
            contentType: Headers.jsonContentType,
          ),
        ));

    final status = response.statusCode ?? 0;
    final body = _asMap(response.data);
    switch (status) {
      case 200 || 201:
        final version = (body?['version'] as num?)?.toInt();
        if (version == null) {
          // 2xx 却没有版本号：服务器行为异常，按暂时性错误处理，稍后重试会拿到重放结果
          throw SyncTransientException('Server accepted the report but returned no version.');
        }
        return PushAccepted(version);
      case 409:
        return PushConflict(
          kind: body?['kind'] as String? ?? 'version-conflict',
          conflictId: body?['conflictId'] as String?,
          serverVersion: (body?['serverVersion'] as num?)?.toInt(),
          serverCopy: body?['serverCopy'] as Map<String, dynamic>?,
        );
      case 400 || 422:
        return PushRejected(_errors(body, status));
      default:
        _throwForStatus(status, body);
    }
  }

  @override
  Future<PhotoUploadResult> uploadPhoto({
    required String reportId,
    required String photoId,
    required List<int> bytes,
    required String sha256,
  }) async {
    final response = await _send(() => _dio.put<Object?>(
          '/api/v1/reports/$reportId/photos/$photoId',
          // 二进制内容以流的形式发送，并明确给出长度
          data: Stream<List<int>>.value(bytes),
          options: Options(
            contentType: 'image/jpeg',
            headers: {
              'X-Content-SHA256': sha256,
              Headers.contentLengthHeader: bytes.length,
            },
          ),
        ));

    final status = response.statusCode ?? 0;
    switch (status) {
      case 200 || 201:
        return PhotoUploadResult.uploaded;
      case 409 || 413 || 415 || 422:
        return PhotoUploadResult.rejected;
      default:
        _throwForStatus(status, _asMap(response.data));
    }
  }

  /// 设置页的“测试连接”：请求参考数据接口，一次同时验证服务器地址和设备 Key
  Future<({bool ok, String message})> checkConnection() async {
    try {
      final response = await _dio.get<Object?>('/api/v1/reference');
      return switch (response.statusCode) {
        200 => (ok: true, message: 'Connected. The device key was accepted.'),
        401 || 403 => (ok: false, message: 'Server reachable, but the device key was rejected.'),
        final code => (ok: false, message: 'Server responded with HTTP $code.'),
      };
    } on DioException catch (e) {
      return (ok: false, message: 'Could not reach the server (${e.type.name}).');
    }
  }



  /// 网络层面的失败（连不上、超时、连接中断）统一转成暂时性异常
  Future<Response<Object?>> _send(Future<Response<Object?>> Function() request) async {
    try {
      return await request();
    } on DioException catch (e) {
      throw SyncTransientException('${e.type.name}: ${e.message ?? e.error}');
    }
  }

  /// 其余状态码：401/403 需要重新配置设备，其他都按暂时性问题处理
  Never _throwForStatus(int status, Map<String, dynamic>? body) {
    final detail = body?['title'] as String? ?? 'HTTP $status';
    if (status == 401 || status == 403) {
      throw SyncAuthException(detail);
    }
    throw SyncTransientException(detail);
  }

  /// Problem Details 里的 errors 数组；没有就用 title
  List<String> _errors(Map<String, dynamic>? body, int status) {
    final errors = body?['errors'];
    if (errors is List && errors.isNotEmpty) {
      return [for (final e in errors) e.toString()];
    }
    return [body?['title'] as String? ?? 'Request rejected (HTTP $status).'];
  }

  /// dio 通常会自动解析 JSON；遇到没识别的内容类型时，这里再尝试解析一次
  Map<String, dynamic>? _asMap(Object? data) {
    if (data is Map<String, dynamic>) return data;
    if (data is String && data.isNotEmpty) {
      try {
        final decoded = jsonDecode(data);
        if (decoded is Map<String, dynamic>) return decoded;
      } on FormatException {
        return null;
      }
    }
    return null;
  }
}