// 职责: 申请优云智算上传凭证、上传参考素材并登记为可引用的素材 ID。
// 关联文件:
//   lib/shared/services/ai/compshare_http.dart
//   lib/shared/services/ai/video/reference_storage_service.dart
//   lib/shared/services/ai/audio/compshare.dart
//   lib/shared/services/production/image_dimensions.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../../logger/app_logger.dart';
import '../../../models/ai_provider.dart';
import '../../../models/video/task_result.dart';
import '../../../utils/ai_error.dart';
import '../../production/image_dimensions.dart';
import '../compshare_http.dart';
import '../media_diagnostics.dart';
import 'transport.dart';

final _log = AppLogger.forModule('CompShareUpload');

class CompShareImageUploadOrchestrator {
  static const _maxBytes = 30 * 1024 * 1024;
  static const _extensions = {
    'image/png': 'png',
    'image/jpeg': 'jpg',
    'image/webp': 'webp',
  };

  static void validate(AiProvider provider, String mimeType, int size) {
    if (provider.effectiveApiKey.trim().isEmpty) {
      throw uploadError(VideoErrorCode.authentication, 'credentials');
    }
    if (!_extensions.containsKey(mimeType) || size < 1 || size > _maxBytes) {
      throw uploadError(VideoErrorCode.invalid_request, 'image_file');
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
    final extension = _extensions[mimeType]!;
    final dimensions = await readImageDimensions(
      file,
      expectedExtension: '.$extension',
      maxBytes: _maxBytes,
    );
    if (dimensions == null) {
      throw uploadError(VideoErrorCode.invalid_request, 'image_dimensions');
    }
    final id = await CompShareReferenceUploadOrchestrator().run(
      client: client,
      baseUrl: Uri.parse(provider.effectiveBaseUrl),
      apiKey: provider.effectiveApiKey,
      image: true,
      fileName: 'reference.$extension',
      mimeType: mimeType,
      size: size,
      metadata: {'width': dimensions.$1, 'height': dimensions.$2},
      put: (uri) => FileUploadRequest(uri, file, size),
    );
    return (url: id, expiresAt: null);
  }
}

class CompShareReferenceUploadOrchestrator {
  Future<String> audio({
    required http.Client client,
    required Uri baseUrl,
    required String apiKey,
    required String mimeType,
    required int durationMs,
    required Uint8List bytes,
    Future<void>? abortTrigger,
  }) {
    final extension = switch (mimeType) {
      'audio/wav' || 'audio/x-wav' || 'audio/wave' || 'audio/vnd.wave' => 'wav',
      'audio/mpeg' || 'audio/x-mp3' => 'mp3',
      'audio/flac' || 'audio/x-flac' => 'flac',
      'audio/ogg' => 'ogg',
      'audio/mp4' || 'audio/x-m4a' => 'm4a',
      _ => throw uploadError(VideoErrorCode.invalid_request, 'audio_file'),
    };
    return run(
      client: client,
      baseUrl: baseUrl,
      apiKey: apiKey,
      image: false,
      fileName: 'reference.$extension',
      mimeType: mimeType,
      size: bytes.length,
      metadata: {'duration_ms': durationMs},
      put: (uri) =>
          http.AbortableRequest('PUT', uri, abortTrigger: abortTrigger)
            ..bodyBytes = bytes,
      abortTrigger: abortTrigger,
    );
  }

  Future<String> run({
    required http.Client client,
    required Uri baseUrl,
    required String apiKey,
    required bool image,
    required String fileName,
    required String mimeType,
    required int size,
    required Map<String, Object?> metadata,
    required http.BaseRequest Function(Uri) put,
    Future<void>? abortTrigger,
  }) async {
    final root = image ? '/image/v1' : '/audio/v1';
    final file = {
      'file_name': fileName,
      'content_type': mimeType,
      'file_size': size,
    };
    Future<Map<String, dynamic>> post(
      String path,
      Map<String, Object?> body,
    ) async {
      final response = await sendCompShareMedia(
        client,
        compShareJsonRequest(
          'POST',
          baseUrl.resolve('$root/$path'),
          apiKey,
          data: body,
          abortTrigger: abortTrigger,
        ),
      );
      checkUploadStatus(_log, response, path, apiKey: apiKey);
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw uploadError(VideoErrorCode.invalid_response, path);
      }
      if ((decoded['RetCode'] is int && decoded['RetCode'] != 0) ||
          decoded['error'] != null) {
        throw uploadError(
          VideoErrorCode.rejected,
          providerErrorDetail(
                decoded['RetCode']?.toString(),
                tryReadProviderMessage(decoded),
                apiKey,
              ) ??
              path,
        );
      }
      return decoded;
    }

    final ticket = await post('upload_urls', file);
    final uri = parseUploadUrl(ticket['upload_url'], stage: 'upload_url');
    if (uri.scheme != 'https' || uri.hasFragment) {
      throw uploadError(VideoErrorCode.invalid_response, 'upload_url');
    }
    final objectKey = _requiredField(ticket, 'object_key');
    final request = put(uri)
      ..followRedirects = false
      ..headers['Content-Type'] = mimeType;
    if (image) {
      request.headers.addAll({
        'Authorization': _requiredField(ticket, 'authorization'),
        'bucket': _requiredField(ticket, 'bucket'),
        'ufile_indicated_region': _requiredField(ticket, 'region'),
      });
    }
    final uploaded = await sendCompShareMedia(
      client,
      request,
      timeout: const Duration(minutes: 2),
    );
    checkUploadStatus(_log, uploaded, 'put', apiKey: apiKey);
    final registered = await post('assets', {
      ...file,
      'object_key': objectKey,
      ...metadata,
    });
    final asset = registered[image ? 'reference' : 'asset'];
    if (asset is! Map) {
      throw uploadError(VideoErrorCode.invalid_response, 'assets');
    }
    return _requiredField(asset, 'asset_id');
  }
}

String _requiredField(Map value, String field) {
  final result = value[field];
  if (result is! String || result.trim().isEmpty) {
    throw uploadError(VideoErrorCode.invalid_response, field);
  }
  return result;
}
