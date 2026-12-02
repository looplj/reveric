// 职责: 流式上传 Bach 的参考素材并轮询单个素材的 CDN 地址。
// 关联文件:
//   lib/shared/services/ai/video/reference_storage_service.dart
//   lib/shared/services/ai/uploads/transport.dart
//   lib/shared/models/ai_provider.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../../agent/agent_tool_dispatcher.dart';
import '../../../logger/app_logger.dart';
import '../../../models/ai_provider.dart';
import '../../../models/video/task_result.dart';
import '../media_diagnostics.dart';
import 'transport.dart';

final _log = AppLogger.forModule('BachUpload');

class BachUploadOrchestrator {
  static void validate(AiProvider provider, String mimeType, int size) {
    if (provider.effectiveApiKey.trim().isEmpty) {
      throw uploadError(VideoErrorCode.authentication, 'credentials');
    }
    final limit = switch (mimeType) {
      'image/jpeg' || 'image/png' || 'image/webp' => 10,
      'video/mp4' || 'video/quicktime' => 30,
      'audio/mpeg' || 'audio/wav' || 'audio/x-wav' => 15,
      _ => throw uploadError(VideoErrorCode.invalid_request, 'mime_type'),
    };
    if (size < 1 || size > limit * 1024 * 1024) {
      throw uploadError(VideoErrorCode.invalid_request, 'file_size');
    }
  }

  Future<ChannelUploadResult> run({
    required AiProvider provider,
    required File file,
    required String mimeType,
    required http.Client client,
    AgentCancellationToken? cancellation,
    Duration pollInterval = const Duration(seconds: 3),
    Duration budget = const Duration(minutes: 2),
  }) async {
    validate(provider, mimeType, await file.length());
    final apiKey = provider.effectiveApiKey;
    final base = provider.effectiveBaseUrl.replaceFirst(RegExp(r'/+$'), '');
    final startedAt = DateTime.now().toUtc();
    final upload =
        http.MultipartRequest('POST', Uri.parse('$base/batch-upload/commit'))
          ..followRedirects = false
          ..headers['Authorization'] = 'Bearer $apiKey';
    upload.files.add(await http.MultipartFile.fromPath('files', file.path));

    final receipt = await _send(client, upload, apiKey);
    final batchId = receipt['batch_id'];
    if (batchId is! String || batchId.trim().isEmpty) {
      throw uploadError(VideoErrorCode.invalid_response, 'batch_id');
    }
    final statusUrl = Uri.parse(
      '$base/batch-upload/status/${Uri.encodeComponent(batchId)}',
    );
    final elapsed = Stopwatch()..start();
    while (elapsed.elapsed < budget &&
        cancellation?.isCancellationRequested != true) {
      await _pause(pollInterval, cancellation);
      final remaining = budget - elapsed.elapsed;
      if (remaining <= Duration.zero ||
          cancellation?.isCancellationRequested == true) {
        break;
      }
      final Map<String, dynamic> data;
      try {
        final request = http.Request('GET', statusUrl)
          ..followRedirects = false
          ..headers['Authorization'] = 'Bearer $apiKey';
        data = await _send(client, request, apiKey, timeout: remaining);
      } on Object {
        if (cancellation?.isCancellationRequested == true) {
          break;
        }
        rethrow;
      }
      switch (data['status']) {
        case 'TASK_PENDING' || 'TASK_PROCESSING':
          continue;
        case 'TASK_FAILED':
          throw uploadError(
            VideoErrorCode.rejected,
            safeMediaDiagnostic(
              data['error_message'] ?? 'Bach asset upload failed',
              apiKey,
            ),
          );
        case 'TASK_SUCCEEDED':
          final results = data['results'];
          if (results is! List ||
              results.length != 1 ||
              results.single is! Map) {
            throw uploadError(VideoErrorCode.invalid_response, 'results');
          }
          final result = results.single as Map;
          if (result['status'] == 'TASK_FAILED') {
            throw uploadError(
              VideoErrorCode.rejected,
              safeMediaDiagnostic(
                result['error_message'] ?? 'Bach asset upload failed',
                apiKey,
              ),
            );
          }
          if (result['index'] != 0 || result['status'] != 'TASK_SUCCEEDED') {
            throw uploadError(VideoErrorCode.invalid_response, 'result_status');
          }
          return (
            url: parseUploadUrl(result['image_url']).toString(),
            expiresAt: startedAt.add(const Duration(days: 30)),
          );
        default:
          throw uploadError(VideoErrorCode.invalid_response, 'batch_status');
      }
    }
    throw uploadError(VideoErrorCode.unavailable, 'batch_poll_interrupted');
  }

  /// 取消到达时立刻结束这一轮等待。
  static Future<void> _pause(
    Duration duration,
    AgentCancellationToken? cancellation,
  ) async {
    if (duration <= Duration.zero ||
        cancellation?.isCancellationRequested == true) {
      return;
    }
    if (cancellation == null) {
      await Future<void>.delayed(duration);
      return;
    }
    final done = Completer<void>();
    final timer = Timer(duration, () {
      if (!done.isCompleted) {
        done.complete();
      }
    });
    final unlink = cancellation.onCancel(() {
      timer.cancel();
      if (!done.isCompleted) {
        done.complete();
      }
    });
    try {
      await done.future;
    } finally {
      timer.cancel();
      unlink();
    }
  }

  Future<Map<String, dynamic>> _send(
    http.Client client,
    http.BaseRequest request,
    String apiKey, {
    Duration timeout = const Duration(minutes: 2),
  }) async {
    final response = await sendUpload(
      _log,
      client,
      request,
      request.method,
      apiKey: apiKey,
      timeout: timeout,
    );
    if (_log.isDebugEnabled) {
      _log.debug(
        '${request.method} ${request.url} status=${response.statusCode} body=${response.body}',
      );
    }
    checkUploadStatus(_log, response, request.method, apiKey: apiKey);
    final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw uploadError(VideoErrorCode.invalid_response, 'response');
    }
    if (decoded is! Map<String, dynamic>) {
      throw uploadError(VideoErrorCode.invalid_response, 'response');
    }
    final code = decoded['code'];
    if (code is! int) {
      throw uploadError(VideoErrorCode.invalid_response, 'response_code');
    }
    if (code != 200) {
      throw uploadError(
        VideoErrorCode.rejected,
        safeMediaDiagnostic(decoded['message'] ?? 'Bach code=$code', apiKey),
      );
    }
    final data = decoded['data'];
    if (data is! Map<String, dynamic>) {
      throw uploadError(VideoErrorCode.invalid_response, 'response_data');
    }
    return data;
  }
}
