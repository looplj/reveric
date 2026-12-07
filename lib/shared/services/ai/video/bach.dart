// 职责: 编码 Bach 的视频生成和编辑请求，并解析异步任务状态。
// 关联文件:
//   lib/shared/services/ai/video/client.dart
//   lib/shared/services/ai/video/task_service.dart
//   lib/shared/models/video/catalog.dart

import '../../../models/video/request.dart';
import '../../../models/video/task_result.dart';
import 'client.dart';

class BachVideoClient extends VideoClient {
  BachVideoClient({
    required super.httpClient,
    required super.providerType,
    required super.endpoint,
    required super.apiKey,
    super.timeout,
  });

  @override
  String get createPath => 'video/v2';

  @override
  String queryPath(String id) => '$createPath/$id';

  @override
  Map<String, dynamic> encode(
    VideoRequest request,
    List<VideoReference> references,
  ) {
    for (final ref in references) {
      final uri = Uri.tryParse(ref.url);
      if (uri == null ||
          !{'http', 'https'}.contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        throw const VideoException(
          VideoErrorCode.invalid_request,
          field: 'reference_url',
        );
      }
    }
    final task = switch (request.mode) {
      VideoMode.text => 't2v',
      VideoMode.first_frame || VideoMode.first_last_frame => 'i2v',
      VideoMode.reference || VideoMode.video_edit => 'r2v',
      VideoMode.video_extend => throw const VideoException(
        VideoErrorCode.invalid_request,
        field: 'mode',
      ),
    };
    final edit = request.mode == VideoMode.video_edit;
    return {
      'model_name': request.modelId,
      'input': {
        'task': task,
        if (edit) 'task_mode': 'edit',
        'prompt': request.prompt,
        'resolution': request.resolution,
        'generate_audio': ?request.audio,
        if (!edit) 'duration': request.durationSeconds,
        if (!edit)
          'aspect_ratio': request.ratio == 'adaptive' ? 'auto' : request.ratio,
        if (task == 'i2v')
          for (final ref in references)
            (ref.role == VideoInputRole.first_frame
                    ? 'image_url'
                    : 'end_image_url'):
                ref.url,
        if (task == 'r2v')
          'reference_inputs': [
            for (final ref in references)
              {'type': ref.role.kind.name, 'url': ref.url},
          ],
      },
    };
  }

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
    final code = json['code'];
    if (code is int && code != 200) {
      final message = json['message'];
      throw VideoException(
        VideoErrorCode.rejected,
        providerMessage: message is String ? message : null,
        detail: 'Bach code=$code',
      );
    }
    return json;
  }

  Map<String, dynamic> _data(Map<String, dynamic> json) {
    final data = json['data'];
    if (json['code'] != 200 || data is! Map<String, dynamic>) {
      throw const FormatException('Invalid Bach task response');
    }
    return data;
  }

  @override
  String submissionId(Map<String, dynamic> json) =>
      _data(json)['task_id'] as String;

  @override
  VideoTaskResult decodeResult(Map<String, dynamic> json) {
    final data = _data(json);
    final status = data['status'];
    return videoResult(switch (status) {
      'TASK_PENDING' => 'queued',
      'TASK_PROCESSING' => 'running',
      'TASK_SUCCEEDED' => 'succeeded',
      'TASK_FAILED' => 'failed',
      String value => value,
      _ => throw const FormatException('Missing Bach task status'),
    }, data['video_url']);
  }
}
