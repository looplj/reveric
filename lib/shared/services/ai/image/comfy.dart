// 职责: 将图片请求和已授权的参考文件交给 ComfyUI 工作流。
// 关联文件:
//   lib/shared/services/ai/image/client.dart
//   lib/shared/services/ai/comfy.dart
import '../comfy.dart';
import 'client.dart';

class ComfyImageClient extends ImageClient {
  ComfyImageClient(super.config);
  late final _api = ComfyClient(config, newImageHttpClient());

  @override
  Future<ProviderSubmitResult> submit(
    SubmitImageInput request,
    ImageOutputContext outputs,
  ) async => _api.queue(
    await _api.prepare(
      model: request.modelId,
      defaults: request.defaults,
      files: outputs.inputScope,
      references: {
        for (final (i, ref) in request.references.indexed)
          'reference_image.$i': (ref.source as ImageFileReference).handle,
      },
      prompt: request.prompt,
      video: false,
      ratio: request.aspectRatio,
      resolution: request.resolution,
      size: request.size,
    ),
  );

  @override
  Future<ProviderQueryResult> query(
    ProviderQueryInput input,
    ImageOutputContext outputs,
  ) => _api.query(input, video: false);
}
