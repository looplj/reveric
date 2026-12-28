// 职责: 按本地任务 ID 幂等提交 APIBar 视频，找回回执并解析成片链接。
// 关联文件:
//   lib/shared/services/ai/video/client.dart
//   lib/shared/services/ai/video/task_service.dart
//   lib/shared/models/video/channels.dart
//   lib/shared/services/ai/uploads/apibar.dart

import 'package:http/http.dart' as http;

import '../../../models/ai_provider.dart';
import '../../../models/video/request.dart';
import '../../../models/video/task_result.dart';
import '../../plugins/files.dart';
import 'client.dart';

class ApiBarVideoClient extends VideoClient {
  ApiBarVideoClient(
    AiProvider provider,
    http.Client transport, {
    required this.taskId,
  }) : super(
         httpClient: transport,
         providerType: provider.type,
         providerId: provider.id,
         endpoint: Uri.parse(provider.effectiveBaseUrl),
         apiKey: provider.effectiveApiKey,
       );

  final String taskId;

  @override
  Map<String, String> get submitHeaders => {'Idempotency-Key': taskId};

  @override
  Map<String, String> queryHeaders(Uri uri) =>
      uri == url('tasks/lookup') ? submitHeaders : const {};

  @override
  Future<ProviderSubmitResult> submit(
    SubmitVideoInput input,
    PluginFileScope files,
  ) async {
    try {
      return await super.submit(input, files);
    } on VideoException catch (error) {
      if (error.code != VideoErrorCode.submission_unknown &&
          (error.statusCode ?? 0) < 500) {
        rethrow;
      }

      // 提交可能已计费。仅按原键查询一次，不重发 POST。
      final receipt = await _lookup(input.request.modelId);
      if (receipt != null) {
        return submittedResult(receipt);
      }
      if (error.code == VideoErrorCode.submission_unknown) {
        rethrow;
      }
      throw VideoException(
        VideoErrorCode.submission_unknown,
        detail: error.detail,
      );
    }
  }

  Future<VideoSubmission?> _lookup(String modelId) async {
    final Map<String, dynamic> data;
    try {
      data = await sendRequest('GET', url('tasks/lookup'), submitting: false);
    } on VideoException catch (error) {
      // 找不到任务是明确失败。查询本身不可用时仍不能推断提交结果。
      if (error.code == VideoErrorCode.not_found) {
        throw VideoException(
          VideoErrorCode.rejected,
          statusCode: error.statusCode,
          messageKey: error.messageKey,
          providerMessage: error.providerMessage,
          detail: error.detail,
        );
      }
      return null;
    }
    final id = data['task_id'];
    if (data['type'] != 'video' ||
        data['model'] != modelId ||
        id is! String ||
        id.trim().isEmpty ||
        !const {
          'submitting',
          'queued',
          'in_progress',
          'completed',
          'failed',
        }.contains(data['status'])) {
      return null;
    }
    return VideoSubmission(
      taskId: id,
      modelId: modelId,
      pollingUrl: queryUrl(id, modelId),
    );
  }

  @override
  String get createPath => 'videos';

  @override
  String queryPath(String id) => 'videos/$id';

  @override
  String submissionId(Map<String, dynamic> json) => json['task_id'] as String;

  @override
  Map<String, dynamic> encode(
    VideoRequest request,
    List<VideoReference> references,
  ) {
    return {
      'model': request.modelId,
      'prompt': request.prompt,
      'seconds': request.durationSeconds,
      'resolution': request.resolution,
      'aspect_ratio': request.ratio,
      'generate_audio': ?request.audio,
      if (references.isNotEmpty)
        'references': [
          for (final ref in references) {'role': ref.role.name, 'url': ref.url},
        ],
    };
  }

  @override
  VideoTaskResult decodeTaskResult(
    Map<String, dynamic> json,
    VideoSubmission task,
  ) {
    if (json['task_id'] != task.taskId) {
      throw const FormatException('Mismatched APIBar video task');
    }
    return decodeResult(json);
  }

  @override
  VideoTaskResult decodeResult(Map<String, dynamic> json) {
    final status = json['status'] as String;
    if (status == 'completed') {
      return videoResult('succeeded', json['video_url']);
    }
    return videoResult(switch (status) {
      'submitting' => 'queued',
      'in_progress' => 'running',
      _ => status,
    }, null);
  }
}
