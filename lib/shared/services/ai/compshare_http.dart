// 职责: 构造优云智算请求并记录各媒体接口的 HTTP 回执。
// 关联文件:
//   lib/shared/services/ai/image/compshare.dart
//   lib/shared/services/ai/audio/compshare.dart
//   lib/shared/services/ai/uploads/compshare.dart
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../logger/app_logger.dart';

final _log = AppLogger.forModule('CompShareMedia');

http.Request compShareJsonRequest(
  String method,
  Uri uri,
  String apiKey, {
  Map<String, Object?>? data,
  String? idempotencyKey,
  Future<void>? abortTrigger,
}) {
  final request = http.AbortableRequest(method, uri, abortTrigger: abortTrigger)
    ..followRedirects = false
    ..headers.addAll({
      'Authorization': 'Bearer $apiKey',
      'Accept': 'application/json',
      if (data != null) 'Content-Type': 'application/json',
      'Idempotency-Key': ?idempotencyKey,
    });
  if (data != null) {
    request.bodyBytes = utf8.encode(jsonEncode(data));
  }
  return request;
}

Future<http.Response> sendCompShareMedia(
  http.Client client,
  http.BaseRequest request, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final response = await (() async => http.Response.fromStream(
    await client.send(request),
  ))().timeout(timeout);
  if (_log.isDebugEnabled) {
    _log.debug(
      '${request.method} ${request.url.origin}${request.url.path} '
      'status=${response.statusCode} body=${utf8.decode(response.bodyBytes, allowMalformed: true)}',
    );
  }
  return response;
}
