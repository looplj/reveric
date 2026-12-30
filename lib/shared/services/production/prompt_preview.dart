// 职责: 用画布当前草稿和最新的连线文本、风格，只读编译生成请求的提示词。
// 关联文件:
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/production/generate_orchestrator.dart
//   lib/shared/services/production/image_generate_orchestrator.dart
//   lib/shared/services/production/audio_generate_orchestrator.dart

import '../../models/ai_provider.dart';
import '../../models/audio/channels.dart';
import '../../models/audio/request.dart';
import '../../models/image/channels.dart';
import '../../models/image/request.dart';
import '../../models/production/image_request.dart';
import '../../models/production/view_presets.dart';
import '../../models/storyboard/prompt.dart';
import '../../models/video/request.dart';
import '../ai/audio/gemini.dart' show geminiAudioPrompt;
import '../ai/audio/qwen.dart' show qwenAudioPrompt;
import '../ai/image/midjourney.dart' show midjourneyBody;
import '../ai/new_api.dart' show usesGeminiAudio;
import '../storyboard/service.dart';
import 'audio_generate_orchestrator.dart';
import 'canvas_service.dart';
import 'inputs.dart';
import 'generate_orchestrator.dart';
import 'image_generate_orchestrator.dart';

Future<String> _withStyle(
  ProductionCanvasService service,
  String clipId,
  String prompt,
) async {
  final clip = await service.shots.getShot(clipId);
  if (clip == null) {
    throw const StoryboardException('source_missing');
  }
  final style = await service.effectiveStyle(clip);
  return style?.assemble(prompt) ?? prompt;
}

Future<String> previewImagePrompt(
  ProductionCanvasService service,
  String clipId,
  ProductionImageDraft draft,
  List<ProductionInput> inputs,
  AiProvider? provider, {
  String? canvasId,
}) async {
  final preset = draft.preset ?? const ImageGenerationPreset();
  final imageIds = [
    for (final input in inputs)
      if (!input.isPrompt) input.id,
  ];
  if (imageIds.isEmpty && referenceRequiredMethods.contains(preset.method)) {
    throw const StoryboardException.field(
      'invalid_reference',
      'image_required',
    );
  }
  final compiled = compileImagePrompt(
    draft.prompt,
    preset,
    imageIds,
    await service.inputQueries.texts(inputs, canvasId: canvasId),
  );
  final prompt = await _withStyle(service, clipId, compiled.prompt);
  if (provider == null || provider.isPluginProvider) {
    return prompt;
  }
  final channel = lookupProviderImageChannel(provider, draft.modelId);
  if (channel?.protocolOptions case MidjourneyImageOptions(:final protocol)) {
    // MJ 部分渠道把比例写入提示词，另一些渠道把旗标移入独立字段。
    final body = midjourneyBody(
      SubmitImageInput(
        modelId: draft.modelId,
        prompt: prompt,
        aspectRatio: draft.ratio,
        resolution: draft.resolution,
        quality: channel!.requestDefaults.quality,
      ),
      protocol,
    );
    return body['prompt'] as String;
  }
  return prompt;
}

Future<String> previewVideoPrompt(
  ProductionCanvasService service,
  String clipId,
  VideoRequest raw,
  List<ProductionInput> inputs,
  AiProvider? provider, {
  String? canvasId,
}) async {
  final textInputs = await service.inputQueries.texts(
    inputs,
    canvasId: canvasId,
  );
  // 纯文本不需要渠道编号，尚未选模型时也能查看。
  if (inputs.every((input) => input.isPrompt)) {
    final text = StoryboardPrompt.parse(raw.prompt).render(
      textInputs: textInputs,
      reference: (_) => throw const StoryboardException('invalid_reference'),
    );
    return _withStyle(service, clipId, text);
  }
  if (provider == null ||
      !productionSupportsVideoModel(provider, raw.modelId)) {
    throw const StoryboardException.field('invalid_config', 'model');
  }
  if (productionUsesFrames(raw.mode) &&
      inputs.any((i) => i.voiceAssetId != null)) {
    throw const StoryboardException.field('invalid_config', 'voice_mode');
  }
  final compiled = compileProductionVideoRequest(provider, raw, [
    for (final input in productionVideoInputs(provider, raw, inputs))
      ResolvedProductionInput(input, input.refId),
  ], textInputs);
  return _withStyle(service, clipId, compiled.prompt);
}

Future<String> previewAudioPrompt(
  ProductionCanvasService service,
  String source,
  List<ProductionInput> inputs,
  AudioCapabilities? capability, {
  String? instructions,
  String? lyrics,
  String? canvasId,
}) async {
  final references = [
    for (final input in inputs)
      if (!input.isPrompt) (id: input.id, kind: input.role.kind.name),
  ];
  if (references.isNotEmpty && capability == null) {
    throw const StoryboardException.field('invalid_config', 'model');
  }
  final prompt = renderAudioPrompt(
    source,
    references,
    placeholders: capability?.model.supportsAudioReferencePlaceholders == true,
    textInputs: await service.inputQueries.texts(inputs, canvasId: canvasId),
  );
  final type = capability?.providerType;
  if (capability == null || type == null) {
    return prompt;
  }
  if (capability.music case final music?) {
    return music.prompt(prompt, lyrics);
  }
  final protocol = aiProviderTypeConfigFor(type)?.audioProtocol;
  if (protocol == AudioProtocol.new_api_speech &&
      usesGeminiAudio(type, capability.modelId)) {
    return geminiAudioPrompt(prompt, instructions?.trim());
  }
  if (protocol == AudioProtocol.qwen_tts &&
      !capability.model.speech &&
      lookupAudioChannelModel(
            type,
            capability.modelId,
          )?.protocolOptions.qwenUsesSpeechSynthesizer ==
          true) {
    return qwenAudioPrompt(prompt, references.length);
  }
  return prompt;
}
