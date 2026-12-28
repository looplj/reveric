// 职责: 按需压缩 APIBar 参考图，申请签名链接并直传参考文件。
// 关联文件:
//   lib/shared/services/ai/video/reference_storage_service.dart
//   lib/shared/services/ai/uploads/transport.dart
//   lib/shared/services/ai/image_reference_compression.dart
//   lib/shared/models/ai_provider.dart

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../logger/app_logger.dart';
import '../../../models/ai_provider.dart';
import '../../../models/video/task_result.dart';
import '../image_reference_compression.dart';
import 'transport.dart';

final _log = AppLogger.forModule('ApiBarUpload');

class ApiBarUploadOrchestrator {
  static void validate(AiProvider provider, String mimeType, int size) {
    if (provider.effectiveApiKey.trim().isEmpty) {
      throw uploadError(VideoErrorCode.authentication, 'credentials');
    }
    const types = {
      'image/jpeg',
      'image/png',
      'image/webp',
      'video/mp4',
      'video/webm',
      'audio/mpeg',
      'audio/wav',
      'audio/x-wav',
    };
    if (!types.contains(mimeType) || size < 1 || size > 100 * 1024 * 1024) {
      throw uploadError(VideoErrorCode.invalid_request, 'file');
    }
  }

  Future<ChannelUploadResult> run({
    required AiProvider provider,
    required File file,
    required String mimeType,
    required http.Client client,
  }) async {
    final size = await file.length();
    validate(provider, mimeType, size);
    Uint8List? jpeg;
    if (mimeType == 'image/png' && size >= 1024 * 1024) {
      try {
        jpeg = await compute(_compressPng, file.path);
      } catch (error, stack) {
        _log.error(
          'Cannot prepare APIBar reference PNG',
          error: error,
          stackTrace: stack,
        );
        throw uploadError(VideoErrorCode.invalid_request, 'reference_image');
      }
    }
    final contentType = jpeg == null ? mimeType : 'image/jpeg';
    final key = provider.effectiveApiKey;
    final uri = Uri.parse('${provider.effectiveBaseUrl}/reference-files');
    final request = http.Request('POST', uri)
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer $key'
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode({
        'content_type': contentType,
        'size': jpeg?.length ?? size,
      });
    final response = await sendUpload(
      _log,
      client,
      request,
      'apply',
      apiKey: key,
    );
    checkUploadStatus(_log, response, 'apply', apiKey: key, expected: 201);
    final grant = _parseGrant(response);

    final put = jpeg == null
        ? FileUploadRequest(grant.upload, file, size)
        : (http.Request('PUT', grant.upload)..bodyBytes = jpeg);
    put
      ..followRedirects = false
      ..headers['Content-Type'] = contentType
      ..headers['If-None-Match'] = '*';
    final uploaded = await sendUpload(
      _log,
      client,
      put,
      'put',
      apiKey: '',
      sensitive: true,
    );
    checkUploadStatus(_log, uploaded, 'put', apiKey: '', sensitive: true);
    if (!grant.expiresAt.isAfter(DateTime.now())) {
      throw uploadError(VideoErrorCode.invalid_response, 'expired');
    }
    return (url: grant.url, expiresAt: grant.expiresAt);
  }

  static ({Uri upload, String url, DateTime expiresAt}) _parseGrant(
    http.Response response,
  ) {
    try {
      if (jsonDecode(response.body) case {
        'upload_url': String upload,
        'url': String url,
        'expires_at': String expiry,
      }) {
        final expiresAt = DateTime.tryParse(expiry);
        if (expiresAt != null &&
            expiresAt.isUtc &&
            expiresAt.isAfter(DateTime.now())) {
          return (
            upload: parseUploadUrl(upload),
            url: url,
            expiresAt: expiresAt,
          );
        }
      }
    } on FormatException {
      // 格式异常会附带原始响应，不能把签名链接写入日志。
      _log.warning('Malformed APIBar upload grant');
    }
    throw uploadError(VideoErrorCode.invalid_response, 'grant');
  }
}

Uint8List? _compressPng(String path) =>
    compressApiBarPng(File(path).readAsBytesSync());
