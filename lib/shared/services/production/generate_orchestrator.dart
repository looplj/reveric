// 职责: 从保存后的制作配置和有序输入编译请求预览并创建唯一来源的视频任务。
// 关联文件:
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/ai/video/task_service.dart
//   lib/shared/models/video/request.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
import 'dart:io';
import '../../database/novel_content_database.dart';
import '../../logger/app_logger.dart';
import '../../models/ai_provider.dart';
import '../../models/provider_model.dart';
import '../../models/storyboard/prompt.dart';
import '../../models/video/request.dart';
import '../../models/video/capabilities.dart';
import '../../models/video/task_result.dart';
import '../ai/media_diagnostics.dart';
import '../ai/video/task_service.dart';
import '../storyboard/service.dart';
import 'canvas_service.dart';
import 'voices.dart';

final _log = AppLogger.forModule('ProductionVideo');

VideoProtocol productionProtocol(String type) =>
    aiProviderTypeConfigFor(type)?.videoProtocol ??
    (throw const StoryboardException('invalid_config'));

/// 内置协议允许自定义型号，工作流和插件仍须能解析执行声明。
bool productionSupportsVideoModel(AiProvider provider, String? modelId) =>
    videoModelOptions(provider, modelId) != null;

VideoRequest shotVideoRequest(ProductionClipRow shot) => VideoRequest(
  modelId: shot.modelId ?? '',
  prompt: shot.prompt,
  mode: VideoMode.values.byName(shot.referenceMode),
  resolution: shot.resolution,
  ratio: shot.ratio,
  durationSeconds: (shot.durationMs ?? 0) ~/ 1000,
  audio: shot.generateAudio,
);

/// 内置保留原有编辑分组；插件直接暴露声明的模式与顺序。
List<VideoMode> productionEditingModes(
  AiProvider provider,
  VideoModelSpec model,
) {
  final modes = model.capabilities.modes;
  if (provider.isPluginProvider) {
    return modes;
  }
  return [
    if (modes.contains(VideoMode.reference))
      VideoMode.reference
    else if (modes.contains(VideoMode.text))
      VideoMode.text,
    if (modes.contains(VideoMode.first_last_frame))
      VideoMode.first_last_frame
    else if (modes.contains(VideoMode.first_frame))
      VideoMode.first_frame,
    if (modes.contains(VideoMode.video_edit)) VideoMode.video_edit,
    if (modes.contains(VideoMode.video_extend)) VideoMode.video_extend,
  ];
}

/// 帧模式的编辑器只接收对应帧用途；参考模式保留各类素材的编辑用途。
bool productionUsesFrames(VideoMode mode) =>
    mode == VideoMode.first_frame || mode == VideoMode.first_last_frame;

/// 当前组别参与提交校验的用途；全参考模式保留各类帧的编辑用途。
List<VideoInputRole> productionRoles(
  VideoMode mode, {
  bool supportsExtensionReferences = false,
}) => switch (mode) {
  VideoMode.text => const [],
  VideoMode.first_frame => const [VideoInputRole.first_frame],
  VideoMode.video_edit || VideoMode.video_extend => [
    VideoInputRole.reference_video,
    if (mode == VideoMode.video_edit || supportsExtensionReferences) ...[
      VideoInputRole.reference_image,
      VideoInputRole.reference_audio,
    ],
  ],
  VideoMode.first_last_frame => const [
    VideoInputRole.first_frame,
    VideoInputRole.middle_frame,
    VideoInputRole.last_frame,
  ],
  VideoMode.reference => const [
    VideoInputRole.reference_image,
    VideoInputRole.reference_video,
    VideoInputRole.reference_audio,
    VideoInputRole.first_frame,
    VideoInputRole.last_frame,
    VideoInputRole.middle_frame,
  ],
};

/// 全参考模式保留编辑用途，发送时把首帧、中间帧和尾帧作为普通参考图。
VideoInputRole productionSubmitRole(VideoMode mode, VideoInputRole role) =>
    (mode == VideoMode.reference || mode == VideoMode.text) &&
        (role == VideoInputRole.first_frame ||
            role == VideoInputRole.last_frame ||
            role == VideoInputRole.middle_frame)
    ? VideoInputRole.reference_image
    : role;

/// 内置编辑分组按输入映射提交方式；explicit 保留插件选定的模式。
VideoMode productionSubmitMode(
  VideoMode mode,
  Iterable<VideoInputRole> roles, {
  bool explicit = false,
}) =>
    explicit ||
        mode == VideoMode.text ||
        mode == VideoMode.first_frame ||
        mode.usesSourceVideo
    ? mode
    : productionUsesFrames(mode)
    ? (roles.contains(VideoInputRole.last_frame) ||
              roles.contains(VideoInputRole.middle_frame)
          ? VideoMode.first_last_frame
          : VideoMode.first_frame)
    : (roles.isEmpty ? VideoMode.text : VideoMode.reference);

/// 以稳定身份展开角色选中的音色，编号与普通音频共同按最终输入顺序分配。
List<ProductionInput> productionInputsWithVoices(
  List<ProductionInput> inputs,
) => [
  for (final input in inputs.where((input) => !input.isPrompt)) ...[
    input,
    if (input.voiceAssetId != null)
      ProductionInput(
        id: input.voiceInputId,
        refType: ProductionInputType.asset,
        refId: input.voiceAssetId!,
        role: VideoInputRole.reference_audio,
      ),
  ],
];

class ResolvedProductionInput {
  const ResolvedProductionInput(this.input, this.assetId);
  final ProductionInput input;
  final String assetId;
  VideoInputRole get role => input.role;
  String get id => input.id;
}

List<VideoReferenceSlot> productionSlots(
  VideoProtocol? protocol,
  List<ResolvedProductionInput> inputs, {
  required VideoMode mode,
  bool indexedKeyframes = false,
  bool numberedChineseReferences = false,
  bool angleBracketReferences = false,
}) {
  final imageOrder = [
    if (mode == VideoMode.first_frame || mode == VideoMode.first_last_frame)
      for (final role in [
        VideoInputRole.first_frame,
        VideoInputRole.middle_frame,
        VideoInputRole.last_frame,
      ])
        ...inputs.where((input) => input.role == role),
    ...inputs.where(
      (input) =>
          productionSubmitRole(mode, input.role) ==
          VideoInputRole.reference_image,
    ),
  ];
  final counts = <VideoMediaKind, int>{};
  return inputs.map((input) {
    final role = productionSubmitRole(mode, input.role);
    final kind = role.kind;
    final index = counts.update(kind, (n) => n + 1, ifAbsent: () => 1);
    final slot = switch (role) {
      _ when indexedKeyframes && kind == VideoMediaKind.image =>
        '@image_${imageOrder.indexWhere((item) => item.id == input.id) + 1}',
      _ when indexedKeyframes => '@${kind.name}_$index',
      VideoInputRole.first_frame => 'first frame',
      VideoInputRole.last_frame => 'last frame',
      VideoInputRole.middle_frame => 'middle frame $index',
      _ when numberedChineseReferences =>
        '${switch (kind) {
          VideoMediaKind.image => '图',
          VideoMediaKind.video => '视频',
          VideoMediaKind.audio => '音频',
        }}$index',
      _
          when protocol == VideoProtocol.atlascloud_video ||
              protocol == VideoProtocol.bach_video =>
        '@${switch (kind) {
          VideoMediaKind.image => 'Image',
          VideoMediaKind.video => 'Video',
          VideoMediaKind.audio => 'Audio',
        }}$index',
      _ when protocol == VideoProtocol.agnes_video || angleBracketReferences =>
        '<${switch (kind) {
          VideoMediaKind.image => 'Picture',
          VideoMediaKind.video => 'Video',
          VideoMediaKind.audio => 'Audio',
        }} $index>',
      _ =>
        protocol == VideoProtocol.minimax_video_v2
            ? 'reference ${kind.name} $index'
            : '${switch (kind) {
                VideoMediaKind.image => '图片',
                VideoMediaKind.video => '视频',
                VideoMediaKind.audio => '音频',
              }}$index',
    };
    return VideoReferenceSlot(input.assetId, role, slot, inputId: input.id);
  }).toList();
}

VideoRequest compileProductionPrompt(
  AiProvider provider,
  VideoRequest raw,
  List<ResolvedProductionInput> inputs, {
  Map<String, String> textInputs = const {},
}) {
  final parsed = StoryboardPrompt.parse(raw.prompt);
  final model = resolveVideoModel(provider, raw.modelId);
  final slots = productionSlots(
    provider.isPluginProvider ? null : productionProtocol(provider.type),
    inputs,
    mode: raw.mode,
    indexedKeyframes: (model?.capabilities.maxMiddleFrames ?? 0) > 0,
    angleBracketReferences: provider.type == AiProviderType.compshare.name,
    numberedChineseReferences:
        (provider.type == AiProviderType.atlascloud.name &&
            raw.modelId == 'alibaba/happywan') ||
        (provider.type == AiProviderType.metaso.name &&
            raw.modelId == 'happywan'),
  );
  if (inputs.map((s) => s.id).toSet().length != slots.length) {
    throw const StoryboardException('invalid_reference');
  }
  final text = parsed.render(
    textInputs: textInputs,
    reference: (part) {
      final slot = slots.where((s) => s.inputId == part.inputId).firstOrNull;
      if (slot == null) {
        throw const StoryboardException('invalid_reference');
      }
      return slot.slot;
    },
  );
  final middleFrameIds = [
    for (final input in inputs)
      if (input.role == VideoInputRole.middle_frame) input.id,
  ];
  final leadingFrameInstructions = <String>[];
  final trailingFrameInstructions = <String>[];
  for (final (index, input) in inputs.indexed) {
    if (productionSubmitRole(raw.mode, input.role) == input.role) {
      continue;
    }
    switch (input.role) {
      case VideoInputRole.first_frame:
        leadingFrameInstructions.add(
          '以 ${slots[index].slot} 作为视频起始画面，延续其构图、人物姿态和场景状态。',
        );
      case VideoInputRole.last_frame:
        trailingFrameInstructions.add(
          '视频结束画面应呈现 ${slots[index].slot} 所示的构图、人物姿态和场景状态。',
        );
      case VideoInputRole.middle_frame:
        trailingFrameInstructions.add(
          '以 ${slots[index].slot} 作为第 ${middleFrameIds.indexOf(input.id) + 1} 个中间过程的画面参考。',
        );
      default:
        throw StateError('Unexpected converted production role');
    }
  }
  final voiceInstructions = <String>[];
  for (final input in inputs) {
    if (input.input.voiceAssetId == null) {
      continue;
    }
    final imageSlot = slots.singleWhere((s) => s.inputId == input.id);
    final audioSlot = slots
        .where((s) => s.inputId == input.input.voiceInputId)
        .firstOrNull;
    if (audioSlot == null) {
      throw const StoryboardException('invalid_reference');
    }
    voiceInstructions.add(
      '${imageSlot.slot} 中的角色使用 ${audioSlot.slot} 的音色。参考音频仅提供声线，台词与情绪以本次提示词为准。',
    );
  }
  final defaults = model?.requestDefaults;
  return VideoRequest(
    modelId: raw.modelId,
    prompt: [
      ...leadingFrameInstructions,
      text,
      ...trailingFrameInstructions,
      ...voiceInstructions,
    ].where((s) => s.isNotEmpty).join('\n'),
    mode: raw.mode,
    resolution: raw.resolution,
    ratio: raw.ratio,
    durationSeconds: raw.durationSeconds,
    audio: raw.audio ?? defaults?.audio,
    promptExtend: raw.promptExtend ?? defaults?.promptExtend,
    originalPrompt: parsed.render(
      textInputs: textInputs,
      reference: (part) => part.text,
    ),
    referenceSlots: slots,
  );
}

/// 查看提示词和提交按相同的模式过滤输入、展开角色音色。
Iterable<ProductionInput> productionVideoInputs(
  AiProvider provider,
  VideoRequest raw,
  List<ProductionInput> inputs,
) {
  final allowed = productionRoles(
    raw.mode,
    supportsExtensionReferences:
        resolveVideoModel(
          provider,
          raw.modelId,
        )?.capabilities.supportsExtensionReferences ==
        true,
  );
  return productionInputsWithVoices(
    inputs,
  ).where((input) => allowed.contains(input.role));
}

VideoRequest compileProductionVideoRequest(
  AiProvider provider,
  VideoRequest raw,
  List<ResolvedProductionInput> ordered,
  Map<String, String> textInputs, {
  bool draft = false,
}) {
  final model = resolveVideoModel(provider, raw.modelId);
  final supportsAudio =
      model?.requiresAudio ?? supportsUnlistedVideoAudio(provider);
  return compileProductionPrompt(
    provider,
    VideoRequest(
      modelId: raw.modelId,
      prompt: raw.prompt,
      mode: productionSubmitMode(
        raw.mode,
        ordered.map((i) => i.role),
        explicit: provider.isPluginProvider,
      ),
      resolution: draft
          ? model!.capabilities.draft!.resolution
          : raw.resolution,
      ratio: raw.ratio,
      durationSeconds: raw.durationSeconds,
      audio: supportsAudio ? raw.audio : null,
    ),
    ordered,
    textInputs: textInputs,
  );
}

class ProductionPreview {
  ProductionPreview(
    this.node,
    this.providerId,
    this.request,
    List<VideoSourceInput> inputs, {
    this.draft = false,
  }) : inputs = List.unmodifiable(inputs);
  final CanvasNode node;
  final String providerId;
  final VideoRequest request;
  final List<VideoSourceInput> inputs;
  final bool draft;
  String get sourceType => 'production_clip';
  String get sourceId => node.clipId!;
}

class ProductionGenerateOrchestrator {
  Future<ProductionPreview> preview(
    ProductionCanvasService service,
    String nodeId, {
    bool draft = false,
  }) async {
    final node = await service.requireNode(nodeId);
    final shot = node.clipId == null
        ? null
        : await service.shots.getShot(node.clipId!);
    if (shot == null || shot.kind != 'video') {
      throw const StoryboardException(
        'invalid_config',
        'Only video clips can generate video.',
      );
    }
    final raw = shotVideoRequest(shot);
    final providerId = shot.providerId;
    if (providerId == null) {
      _log.warning(
        'Video preview rejected clipId=${shot.id} '
        'code=invalid_config reason=provider_not_selected',
      );
      throw const StoryboardException(
        'invalid_config',
        'provider_id and model_id are not set.',
      );
    }
    final durationMs = shot.durationMs;
    if (raw.mode != VideoMode.video_edit &&
        durationMs != null &&
        durationMs % 1000 != 0) {
      throw StoryboardException(
        'invalid_config',
        'duration_ms is in milliseconds and must be whole seconds '
            '(4 s = 4000); current value: $durationMs.',
      );
    }
    final provider = await service.library.database.aiProviderDao.getById(
      providerId,
    );
    final configurationFailure = switch (provider) {
      null => 'provider_not_found',
      AiProvider(enabled: false) => 'provider_disabled',
      _ when raw.modelId.isEmpty => 'model_not_selected',
      AiProvider(:final videoModels) when !videoModels.contains(raw.modelId) =>
        'model_not_configured',
      final AiProvider config
          when !productionSupportsVideoModel(config, raw.modelId) =>
        'model_not_recognized',
      _ => null,
    };
    if (provider == null || configurationFailure != null) {
      final model = safeMediaDiagnostic(
        raw.modelId,
        provider?.effectiveApiKey ?? '',
      );
      _log.warning(
        'Video preview rejected clipId=${shot.id} providerId=$providerId '
        'providerType=${provider?.type} modelId=$model '
        'code=configuration_required reason=$configurationFailure',
      );
      throw const VideoException(VideoErrorCode.configuration_required);
    }
    if (draft &&
        resolveVideoModel(provider, raw.modelId)?.capabilities.draft == null) {
      throw const VideoException(
        VideoErrorCode.invalid_request,
        field: 'draft',
      );
    }
    final allInputs = await service.inputs(nodeId);
    final textInputs = await service.promptTexts(allInputs);
    final savedInputs = allInputs.where((input) => !input.isPrompt).toList();
    for (final input in savedInputs.where((i) => i.voiceAssetId != null)) {
      if (productionUsesFrames(raw.mode)) {
        throw const VideoException(
          VideoErrorCode.invalid_request,
          field: 'voice_mode',
        );
      }
      await service.requireInputVoice(input);
    }
    final ordered = <ResolvedProductionInput>[];
    final inputs = <VideoSourceInput>[];
    final references = <VideoReference>[];
    for (final input in productionVideoInputs(provider, raw, savedInputs)) {
      final role = productionSubmitRole(raw.mode, input.role);
      if (input.sourceNodeId != null) {
        await service.requireAcyclic(
          input.sourceNodeId!,
          node.id,
          node.canvasId,
        );
      }
      final asset = await service.inputAsset(input);
      final media = await service.requireFile(
        asset.path!,
        type: input.role.kind.name,
      );
      final file = File(service.library.resolvePath(media.path));
      final info = await service.library.media.probe(file.path);
      ordered.add(ResolvedProductionInput(input, asset.id));
      inputs.add(
        VideoSourceInput(
          file: file,
          assetId: asset.id,
          role: role,
          mimeType: media.mimeType,
        ),
      );
      references.add(
        VideoReference(
          role: role,
          url: 'https://local.invalid/preview',
          mimeType: media.mimeType,
          fileSize: await file.length(),
          mediaInfo: VideoMediaInfo(
            width: info.width,
            height: info.height,
            durationMs: info.duration.inMilliseconds,
            frameRate: info.frameRate,
          ),
        ),
      );
    }
    final compiled = compileProductionVideoRequest(
      provider,
      raw,
      ordered,
      textInputs,
      draft: draft,
    );
    final style = await service.effectiveStyle(shot);
    final request = compiled.withPrompt(
      style?.assemble(compiled.prompt) ?? compiled.prompt,
    );
    VideoCapabilities.forProvider(provider).validate(request, references);
    return ProductionPreview(node, providerId, request, inputs, draft: draft);
  }

  Future<String> submit(
    ProductionCanvasService service,
    VideoTaskService tasks,
    ProductionPreview preview, {
    required bool acknowledgeReferenceUpload,
  }) async {
    // The preview is the explicit submission snapshot; later UI edits cannot change it.
    await service.requireNode(preview.node.id);
    final id = await tasks.create(
      providerId: preview.providerId,
      novelId: service.novelId,
      sourceType: preview.sourceType,
      sourceId: preview.sourceId,
      request: preview.request,
      inputs: preview.inputs,
      draft: preview.draft,
    );
    await service.shots.setErrorDismissed(preview.sourceId, false);
    await tasks.submit(
      id,
      acknowledgeReferenceUpload: acknowledgeReferenceUpload,
    );
    return id;
  }

  Future<String> completeDraft(
    ProductionCanvasService service,
    VideoTaskService tasks,
    String draftTaskId,
  ) async {
    final draft = await tasks.getTask(draftTaskId);
    if (draft == null ||
        draft.novelId != service.novelId ||
        draft.sourceType != 'production_clip') {
      throw const VideoException(
        VideoErrorCode.invalid_request,
        field: 'draft',
      );
    }
    final id = await tasks.createDraftCompletion(draftTaskId);
    await service.shots.setErrorDismissed(draft.sourceId, false);
    await tasks.submit(id);
    return id;
  }
}
