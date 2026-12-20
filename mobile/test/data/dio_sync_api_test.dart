import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crewlog/data/api/dio_sync_api.dart';
import 'package:crewlog/sync/sync_api.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// 假的 HTTP 适配器：记录请求，按预设返回响应，不走真实网络
class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.respond);

  final ResponseBody Function(RequestOptions options) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody jsonResponse(int status, Object body, {String type = 'application/json'}) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [type],
    });

void main() {
  late FakeAdapter adapter;

  DioSyncApi apiReturning(ResponseBody Function(RequestOptions) respond) {
    adapter = FakeAdapter(respond);
    return DioSyncApi(
      baseUrl: 'http://test',
      deviceKey: 'key-1',
      dio: Dio()..httpClientAdapter = adapter,
    );
  }

  Future<PushResult> push(DioSyncApi api) => api.pushReport(
        reportId: 'r1',
        opId: 'op-1',
        baseVersion: 3,
        payload: {'crewId': 'CREW-07'},
      );

  group('pushReport', () {
    test('sends auth, idempotency key and base version; maps 200 to accepted', () async {
      final api = apiReturning((_) => jsonResponse(200, {'id': 'r1', 'version': 4}));

      final result = await push(api);

      expect(result, isA<PushAccepted>().having((r) => r.version, 'version', 4));
      final request = adapter.requests.single;
      expect(request.method, 'PUT');
      expect(request.path, '/api/v1/reports/r1');
      expect(request.headers['X-Device-Key'], 'key-1');
      expect(request.headers['Idempotency-Key'], 'op-1');
      expect((request.data as Map)['baseVersion'], 3);
      expect((request.data as Map)['crewId'], 'CREW-07');
    });

    test('maps 409 problem details to a conflict with the server copy', () async {
      final api = apiReturning((_) => jsonResponse(
            409,
            {
              'title': 'Conflict',
              'kind': 'version-conflict',
              'conflictId': 'c-9',
              'serverVersion': 7,
              'serverCopy': {'notes': 'Office edit'},
            },
            type: 'application/problem+json',
          ));

      final result = await push(api) as PushConflict;

      expect(result.kind, 'version-conflict');
      expect(result.conflictId, 'c-9');
      expect(result.serverVersion, 7);
      expect(result.serverCopy?['notes'], 'Office edit');
    });


    
    test('maps 422 to a rejection carrying the server errors', () async {
      final api = apiReturning((_) => jsonResponse(
            422,
            {'title': 'Invalid', 'errors': ['Unknown crew.']},
            type: 'application/problem+json',
          ));

      final result = await push(api);

      expect(result, isA<PushRejected>().having((r) => r.errors, 'errors', ['Unknown crew.']));
    });

    test('throws an auth exception on 401', () async {
      final api = apiReturning((_) => jsonResponse(401, {'title': 'Invalid device key.'}));

      await expectLater(push(api), throwsA(isA<SyncAuthException>()));
    });

    test('treats 503 as transient', () async {
      final api = apiReturning((_) => jsonResponse(503, {'title': 'Unavailable'}));

      await expectLater(push(api), throwsA(isA<SyncTransientException>()));
    });

    test('treats a refused connection as transient', () async {
      final api = apiReturning((_) => throw const SocketException('Connection refused'));

      await expectLater(push(api), throwsA(isA<SyncTransientException>()));
    });
  });

  group('uploadPhoto', () {
    Future<PhotoUploadResult> upload(DioSyncApi api) => api.uploadPhoto(
          reportId: 'r1',
          photoId: 'p1',
          bytes: [1, 2, 3],
          sha256: 'abc',
        );

    test('sends content type and hash; maps 201 to uploaded', () async {
      final api = apiReturning((_) => jsonResponse(201, {'id': 'p1'}));

      expect(await upload(api), PhotoUploadResult.uploaded);
      final request = adapter.requests.single;
      expect(request.path, '/api/v1/reports/r1/photos/p1');
      expect(request.contentType, 'image/jpeg');
      expect(request.headers['X-Content-SHA256'], 'abc');
    });

    test('maps 413 to rejected so the photo is not retried forever', () async {
      final api = apiReturning((_) => jsonResponse(413, {'title': 'Too large'}));

      expect(await upload(api), PhotoUploadResult.rejected);
    });
  });
}