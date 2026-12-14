// 职责: 将 MiniMax V2 视频请求与回执转换为各渠道的协议格式。
// 关联文件:
//   lib/shared/services/ai/video/client.dart
//   lib/shared/models/video/request.dart
//   lib/shared/models/video/task_result.dart

import '../../../models/video/request.dart';
import '../../../models/video/task_result.dart';
import '../../../utils/ai_error.dart';
import '../media_diagnostics.dart';
import 'client.dart';

class MinimaxVideoClient extends VideoClient {
  MinimaxVideoClient({
    required super.httpClient,
    required super.providerType,
    required super.endpoint,
    required super.apiKey,
    super.timeout,
  });
  @override
  String get createPath => 'v2/video_generation';
  @override
  String queryPath(String id) => 'v2/query/video_generation/$id';

  @override
  Future<Map<String, dynamic>> sendRequest(
    String method,
    Uri uri, {
    required bool submitting,
    Map<String, dynamic>? body,
  }) async {
    final json = await super.sendRequest(
      method,
      uri,
      submitting: submitting,
      body: body,
    );
    if (providerType == 'compshare') {
      final retCode = json['RetCode'];
      final error = json['error'];
      if ((retCode is int && retCode != 0) ||
          (json['type'] == 'error' && error is Map)) {
        final message = tryReadProviderMessage(json);
        final errorType = error is Map ? error['type'] : null;
        final status = error is Map
            ? int.tryParse('${error['http_code']}')
            : null;
        throw VideoException(
          switch (status) {
            401 || 403 => VideoErrorCode.authentication,
            429 => VideoErrorCode.rate_limited,
            404 when !submitting => VideoErrorCode.not_found,
            int code when code >= 500 => VideoErrorCode.unavailable,
            _ when !submitting && retCode == 8039 => VideoErrorCode.not_found,
            _ when submitting => VideoErrorCode.rejected,
            _ => VideoErrorCode.invalid_response,
          },
          statusCode: status,
          providerMessage: message,
          detail: providerErrorDetail(
            retCode?.toString() ?? (errorType is String ? errorType : null),
            message,
            apiKey,
          ),
        );
      }
    }
    return json;
  }

  @override
  Map<String, dynamic> encode(
    VideoRequest request,
    List<VideoReference> references,
  ) {
    final priority =
        providerType == 'metaso' && request.modelId == 'MiniMax-H3-priority';
    final metasoHappyWan =
        providerType == 'metaso' && request.modelId == 'happywan';
    return {
      'model': priority ? 'MiniMax-H3' : request.modelId,
      if (priority) 'fast_mode': true,
      'content': videoContent(request, references),
      'resolution': request.resolution,
      'duration': request.durationSeconds,
      'ratio': request.ratio,
      if (metasoHappyWan && request.audio != null)
        'model_parameters': {'generate_audio': request.audio},
      if (providerType == 'compshare') ...{
        if (request.audio case final audio?) 'mute_audio': !audio,
        'use_context_ir': ?request.promptExtend,
      },
    };
  }

  @override
  String submissionId(Map<String, dynamic> json) => switch (json['task_id']) {
    final String id => id,
    final int id when id > 0 => id.toString(),
    _ => throw const FormatException('Invalid MiniMax task ID'),
  };
  @override
  VideoTaskResult decodeResult(Map<String, dynamic> json) {
    final task = json['task'] as Map;
    return videoResult(
      providerType == 'compshare'
          ? switch (task['status'] as String) {
              'scheduled' || 'moderating' => 'queued',
              'blocked' => 'failed',
              final status => status,
            }
          : task['status'] as String,
      (task['content'] as Map?)?['url'],
    );
  }
}
