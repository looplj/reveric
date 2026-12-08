// 职责: 将 MAGI-2 的本地参考素材流式上传到 Sand AI，并返回组织内的素材地址。
// 关联文件:
//   lib/shared/models/ai_provider.dart
//   lib/shared/services/ai/uploads/transport.dart
//   lib/shared/services/ai/video/reference_storage_service.dart

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../../logger/app_logger.dart';
import '../../../models/ai_provider.dart';
import '../../../models/video/task_result.dart';
import 'transport.dart';

final _log = AppLogger.forModule('SandAiUpload');

class SandAiUploadOrchestrator {
  static const _extensions = {
    'image/jpeg': 'jpg',
    'image/jpg': 'jpg',
    'image/png': 'png',
    'image/webp': 'webp',
    'image/bmp': 'bmp',
    'image/tiff': 'tiff',
    'image/gif': 'gif',
    'image/heic': 'heic',
    'image/heif': 'heif',
    'video/mp4': 'mp4',
    'video/quicktime': 'mov',
    'audio/mpeg': 'mp3',
    'audio/mp3': 'mp3',
    'audio/wav': 'wav',
    'audio/x-wav': 'wav',
  };

  static bool isAssetUrl(String value) =>
      RegExp(r'^asset://[1-9][0-9]*$').hasMatch(value) &&
      int.tryParse(value.substring('asset://'.length)) != null;

  static void validate(AiProvider provider, String mimeType, int size) {
    if (provider.effectiveApiKey.trim().isEmpty) {
      throw uploadError(VideoErrorCode.authentication, 'credentials');
    }
    final maximum = switch (mimeType.split('/').first) {
      'image' => 29999999,
      'video' => 200000000,
      'audio' => 15000000,
      _ => 0,
    };
    if (!_extensions.containsKey(mimeType) || size < 1 || size > maximum) {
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
    final apiKey = provider.effectiveApiKey;
    final endpoint = Uri.https('api.sand.ai', '/v1/assets');
    final request = http.MultipartRequest('POST', endpoint)
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer $apiKey'
      ..files.add(
        http.MultipartFile(
          'file',
          file.openRead(),
          size,
          filename: 'reference.${_extensions[mimeType]}',
        ),
      );
    final response = await sendUpload(
      _log,
      client,
      request,
      'upload',
      apiKey: apiKey,
    );
    if (_log.isDebugEnabled) {
      _log.debug(
        'POST $endpoint status=${response.statusCode} body=${response.body}',
      );
    }
    checkUploadStatus(_log, response, 'upload', apiKey: apiKey, expected: 200);
    final Object? receipt = jsonDecode(response.body);
    final id = receipt is Map ? receipt['id'] : null;
    if (id is! int || id <= 0) {
      throw uploadError(VideoErrorCode.invalid_response, 'asset_id');
    }
    return (url: 'asset://$id', expiresAt: null);
  }
}
