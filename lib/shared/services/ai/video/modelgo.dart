// 职责: 按 ModelGo 公布的协议提交视频，恢复任务时按已保存的轮询地址选择解码器。
// 关联文件:
//   lib/shared/services/ai/video/task_service.dart
//   lib/shared/services/ai/video/ark.dart
//   lib/shared/services/ai/video/wan.dart
//   lib/shared/models/modelgo.dart
import 'package:http/http.dart' as http;

import '../../../models/ai_provider.dart';
import '../../../models/modelgo.dart';
import '../../../models/video/channels.dart';
import '../../../models/video/request.dart';
import '../../../models/video/task_result.dart';
import 'ark.dart';
import 'client.dart';
import 'wan.dart';

VideoClient modelGoVideoClient(
  AiProvider provider,
  String modelId,
  http.Client transport, {
  String? pollingUrl,
}) {
  final endpoint = Uri.parse(provider.effectiveBaseUrl);
  // 已提交任务不再查目录。queryNative 仍按固定网关和任务 ID 校验完整地址。
  final protocol = pollingUrl == null
      ? modelGoVideoProtocol(provider, modelId)
      : switch (Uri.parse(pollingUrl).pathSegments) {
          ['v1', 'content_generation', 'tasks', _] =>
            ModelGoVideoProtocol.content_generation,
          ['api', 'v1', 'tasks', _] =>
            ModelGoVideoProtocol.dashscope_video_synthesis,
          ['v1', 'videos', _] => ModelGoVideoProtocol.openai_video,
          _ => null,
        };
  return switch (protocol) {
    ModelGoVideoProtocol.content_generation => ModelGoContentClient(
      httpClient: transport,
      providerType: provider.type,
      endpoint: endpoint,
      apiKey: provider.effectiveApiKey,
    ),
    ModelGoVideoProtocol.dashscope_video_synthesis => WanVideoClient(
      httpClient: transport,
      providerType: provider.type,
      endpoint: endpoint.replace(path: ''),
      apiKey: provider.effectiveApiKey,
    ),
    ModelGoVideoProtocol.openai_video ||
    ModelGoVideoProtocol.modelgo_videos => _VideosClient(
      httpClient: transport,
      providerType: provider.type,
      endpoint: endpoint,
      apiKey: provider.effectiveApiKey,
      unified: protocol == ModelGoVideoProtocol.modelgo_videos,
    ),
    null => throw const VideoException(
      VideoErrorCode.configuration_required,
      field: 'model',
    ),
  };
}

// https://modelgo.ai/docs/models/video/ark
class ModelGoContentClient extends ArkVideoClient {
  ModelGoContentClient({
    required super.httpClient,
    required super.providerType,
    required super.endpoint,
    required super.apiKey,
  });

  @override
  String get createPath => 'content_generation/tasks';

  @override
  Map<String, dynamic> encode(
    VideoRequest request,
    List<VideoReference> references,
  ) {
    final channel = lookupVideoChannelModel(providerType, request.modelId);
    if (channel?.protocolOptions.supportsReferenceTaskType == true) {
      final edit = request.mode == VideoMode.video_edit;
      return {
        'model': request.modelId,
        'content': videoContent(request, references),
        'resolution': request.resolution,
        'duration': edit ? -1 : request.durationSeconds,
        'ratio': request.mode.usesSourceVideo ? 'adaptive' : request.ratio,
        'generate_audio': ?request.audio,
        'reference_task_type': wanReferenceTaskType(request.mode),
      };
    }
    return super.encode(request, references);
  }

  @override
  String submissionId(Map<String, dynamic> json) =>
      (json['id'] ?? json['task_id']) as String;
}

// https://modelgo.ai/docs/models/video/openai-compatible
// https://modelgo.ai/docs/models/video/unified
class _VideosClient extends VideoClient {
  _VideosClient({
    required super.httpClient,
    required super.providerType,
    required super.endpoint,
    required super.apiKey,
    required this.unified,
  });
  final bool unified;

  @override
  String get createPath => unified ? 'modelgo/videos' : 'video/generations';

  @override
  String queryPath(String id) => 'videos/$id';

  @override
  Map<String, dynamic> encode(
    VideoRequest request,
    List<VideoReference> references,
  ) {
    if (unified) {
      return encodeVideoWithFrameImages(request, references);
    }
    return {
      'model': request.modelId,
      'prompt': request.prompt,
      'duration': request.durationSeconds,
      'resolution': request.resolution,
      'aspect_ratio': request.ratio,
      'generate_audio': ?request.audio,
      for (final ref in references)
        if (ref.role == VideoInputRole.first_frame)
          'image': ref.url
        else if (ref.role == VideoInputRole.last_frame)
          'last_frame_image': ref.url,
      for (final (role, field) in [
        (VideoInputRole.reference_image, 'images'),
        (VideoInputRole.reference_video, 'videos'),
        (VideoInputRole.reference_audio, 'audios'),
      ])
        if (references.any((ref) => ref.role == role))
          field: [
            for (final ref in references)
              if (ref.role == role) ref.url,
          ],
    };
  }

  @override
  String submissionId(Map<String, dynamic> json) =>
      (json['task_id'] ?? json['id']) as String;

  @override
  VideoTaskResult decodeResult(Map<String, dynamic> json) =>
      videoResult(switch (json['status']) {
        'in_progress' => 'running',
        'completed' => 'succeeded',
        final String status => status,
        _ => throw const FormatException('Missing ModelGo video status'),
      }, (json['metadata'] as Map?)?['url']);
}
