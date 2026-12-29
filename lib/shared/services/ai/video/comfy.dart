// 职责: 将分镜素材角色映射到 ComfyUI 输入并复用视频任务轮询。
// 关联文件:
//   lib/shared/services/ai/video/task_service.dart
//   lib/shared/services/ai/comfy.dart
import '../../../models/ai_provider.dart';
import '../../../models/video/request.dart';
import '../../../models/video/task_result.dart';
import '../../plugins/files.dart';
import '../comfy.dart';
import 'client.dart';

class ComfyVideoClient extends VideoClient {
  ComfyVideoClient(
    AiProvider provider,
    this.taskId, {
    required super.httpClient,
  }) : _api = ComfyClient(provider, httpClient),
       super(
         providerType: provider.type,
         providerId: provider.id,
         endpoint: Uri.parse(provider.effectiveBaseUrl),
         apiKey: provider.effectiveApiKey,
       );
  final ComfyClient _api;
  final String taskId;
  ComfyPrompt? _ready;
  @override
  Future<void> validateSubmission(
    SubmitVideoInput input,
    PluginFileScope files,
  ) async {
    if (input.draft ||
        input.draftOf != null ||
        input.references.any((ref) => ref.source['kind'] != 'file')) {
      throw const VideoException(VideoErrorCode.invalid_request);
    }
    files.claim(
      pluginId: 'builtin:$providerType',
      providerId: providerId!,
      taskId: taskId,
    );
    final request = input.request;
    final counts = <VideoInputRole, int>{};
    final refs = <String, Object?>{};
    for (final ref in input.references) {
      final i = counts[ref.role] ?? 0;
      counts[ref.role] = i + 1;
      refs['${ref.role.name}.$i'] = ref.source['handle'];
    }
    _ready = await _call(
      () => _api.prepare(
        model: request.modelId,
        defaults: input.defaults,
        files: files,
        references: refs,
        prompt: request.prompt,
        video: true,
        ratio: request.ratio,
        resolution: request.resolution,
        seconds: request.durationSeconds,
        audio: request.audio,
        promptExtend: request.promptExtend,
      ),
    );
  }

  Future<T> _call<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on ProviderFailure catch (e) {
      throw VideoException(
        VideoErrorCode.values.byName(e.code),
        statusCode: e is ComfyHttpFailure ? e.statusCode : null,
        retryAfter: e is ComfyHttpFailure ? e.retryAfter : null,
        detail: e.detail,
        providerMessage: e.message,
      );
    }
  }

  @override
  Future<ProviderSubmitResult> submit(
    SubmitVideoInput input,
    PluginFileScope files,
  ) {
    final ready = _ready;
    if (ready == null) {
      throw const VideoException(VideoErrorCode.invalid_request);
    }
    _ready = null;
    return _call(() => _api.queue(ready));
  }

  @override
  Future<ProviderQueryResult> query(ProviderQueryInput input) =>
      _call(() => _api.query(input, video: true));

  // 工作流需要异步读取和上传，无法使用基类的同步 JSON 编解码入口。
  @override
  String get createPath => 'api/prompt';
  @override
  String queryPath(String id) => 'api/history/$id';
  @override
  Map<String, dynamic> encode(
    VideoRequest request,
    List<VideoReference> references,
  ) => throw UnsupportedError('Use submit for ComfyUI');
  @override
  String submissionId(Map<String, dynamic> json) => json['prompt_id'] as String;
  @override
  VideoTaskResult decodeResult(Map<String, dynamic> json) =>
      throw UnsupportedError('Use query for ComfyUI');
}
