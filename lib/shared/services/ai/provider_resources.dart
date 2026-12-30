// 职责: 将实际配置的供应商及聊天、媒体模型投影为不含凭据的 Run 查询结果。
// 关联文件:
//   lib/shared/models/ai_provider.dart
//   lib/shared/models/production/image_request.dart
//   lib/shared/models/video/channels.dart
//   lib/shared/models/audio/channels.dart
//   lib/shared/services/ai/providers_run_command_handler.dart
import '../../models/ai_provider.dart';
import '../../models/provider_model.dart';
import '../../models/production/image_request.dart';
import '../../models/transcription/catalog.dart';
import '../../models/video/channels.dart';
import '../../models/video/request.dart';
import '../../models/audio/channels.dart';
import 'assets/certification.dart';

Map<String, dynamic> providerResource(AiProvider provider) => {
  'id': provider.id,
  'name': provider.name,
  'type': provider.type,
  'enabled': provider.enabled,
  'configured': provider.hasCredentialConfiguration && provider.hasBaseUrl,
  'asset_certification': providerSupportsAssetCertification(provider),
};

List<String> configuredProviderModels(AiProvider provider, String kind) {
  final models = switch (kind) {
    'chat' => provider.models,
    'image' => provider.imageModels,
    'video' => provider.videoModels,
    'audio' => provider.audioModels,
    'music' => provider.musicModels,
    'asr' => provider.asrModels,
    _ => const <String>[],
  };
  return models
      .map((id) => id.trim())
      .where((id) => id.isNotEmpty)
      .toSet()
      .toList();
}

Map<String, dynamic> providerModelResource(
  AiProvider provider,
  String kind,
  String model, {
  bool includeDetails = true,
}) {
  final capabilities = switch (kind) {
    'image' => _image(provider, model),
    'video' => _video(provider, model),
    'audio' || 'music' => _audio(provider, model),
    'asr' => _asr(provider, model),
    _ => null,
  };
  final modelKind = AiModelKind.values.byName(kind);
  final adapterSupportsModel = kind == 'chat'
      ? provider.supportsModelKind(AiModelKind.chat)
      : kind == 'image'
      ? ProductionImageCapabilities(provider, model).isSupported
      : capabilities != null;
  final reason = !provider.enabled
      ? 'provider_disabled'
      : !provider.isPlatformSupported
      ? 'unsupported_platform'
      : !provider.hasCredentialConfiguration ||
            !provider.hasBaseUrl ||
            (kind == 'music' && !provider.hasMusicEndpoint(model))
      ? 'configuration_required'
      : !provider.supportsModel(model, kind: modelKind)
      ? 'model_disabled_or_unsupported'
      : !adapterSupportsModel
      ? 'model_unsupported_by_adapter'
      : null;
  return {
    'id': model,
    'provider_id': provider.id,
    'kind': kind,
    'available': reason == null,
    'capabilities_known':
        capabilities != null && capabilities['generic'] != true,
    if (capabilities?['generic'] == true)
      'capabilities_reason':
          'Generic protocol options. Model-specific limits are checked by the provider.',
    // 渠道型号 ID 各异，目录 ID 让 Agent 按统一型号选择提示词格式。
    if (kind == 'video')
      'catalog_model_id': lookupVideoChannelModel(
        provider.type,
        model,
        providerId: provider.id,
      )?.catalogId,
    'unavailable_reason': reason,
    if (capabilities == null)
      'capabilities_reason':
          'No verified model and adapter capability mapping.',
    if (includeDetails) ...{
      'capabilities': capabilities?['capabilities'],
      'defaults': capabilities?['defaults'],
    },
    'availability_scope':
        'local_configuration; remote access and quota are not probed',
  };
}

Map<String, dynamic>? _image(AiProvider provider, String model) {
  final effective = ProductionImageCapabilities(
    provider,
    model,
  ).verifiedCapabilities;
  if (effective == null) {
    return null;
  }
  final channel = resolveImageModel(provider, model);
  final defaults = channel?.requestDefaults;
  return {
    'capabilities': {
      'modes': [
        if (effective.minReferences == 0) 'text',
        if (effective.maxReferences > 0) 'reference',
      ],
      'ratios': effective.ratios.toList(),
      'resolutions': effective.resolutions.toList(),
      'sizes': effective.sizes,
      'min_references': effective.minReferences,
      'max_references': effective.maxReferences,
      'min_pixels': effective.minPixels,
      'max_pixels': effective.maxPixels,
      'max_edit_pixels': effective.maxEditPixels,
      'max_aspect_ratio': effective.maxAspectRatio,
      'complexity': effective.complexityLevels.toList(),
    },
    // Only channel defaults actually consumed by the adapter are advertised.
    'defaults': {
      if (defaults != null) ...{
        'size': defaults.size,
        'response_format': defaults.responseFormat,
        'output_format': defaults.outputFormat,
        'quality': defaults.quality,
        'watermark': defaults.watermark,
        'prompt_extend': defaults.promptExtend,
        'prompt_optimization': defaults.promptOptimization,
        'complexity': defaults.complexity,
      },
    },
  };
}

Map<String, dynamic>? _video(AiProvider provider, String model) {
  final channel = videoModelOptions(provider, model);
  final generic = resolveVideoModel(provider, model) == null;
  if (channel == null) {
    return null;
  }
  final caps = channel.capabilities;
  final kinds = caps.references.keys.toSet();
  return {
    'generic': generic,
    'capabilities': {
      'modes': caps.modes
          .where(
            (mode) =>
                provider.isPluginProvider ||
                switch (mode) {
                  VideoMode.text => true,
                  VideoMode.first_frame => caps.frameRoles.contains(
                    VideoInputRole.first_frame,
                  ),
                  VideoMode.first_last_frame =>
                    caps.frameRoles.contains(VideoInputRole.first_frame) &&
                        caps.frameRoles.contains(VideoInputRole.last_frame),
                  VideoMode.reference => kinds.isNotEmpty,
                  VideoMode.video_edit || VideoMode.video_extend =>
                    kinds.contains(VideoMediaKind.video),
                },
          )
          .map((mode) => mode.name)
          .toList(),
      'ratios': channel.ratios.toList(),
      'resolutions': channel.resolutions.toList(),
      'durations': channel.durations.toList(),
      if (channel.maxDurationByResolution.isNotEmpty)
        'max_duration_by_resolution': channel.maxDurationByResolution,
      if (caps.modes.contains(VideoMode.video_edit))
        'min_edit_source_duration_ms': ?caps.minEditSourceDurationMs,
      if (caps.modes.contains(VideoMode.video_extend))
        'supports_extension_references': caps.supportsExtensionReferences,
      'supports_draft': channel.capabilities.draft != null,
      if (channel.capabilities.draft != null)
        'draft': {
          'resolution': caps.draft!.resolution,
          'completion_resolution': caps.draft!.completionResolution,
          'validity_days': caps.draft!.ttlHours / 24,
          'output_formats': ['mp4'],
        },
      'reference_roles': [
        ...caps.frameRoles.map((role) => role.name),
        if (caps.modes.contains(VideoMode.reference))
          ...kinds.map((kind) => 'reference_${kind.name}'),
      ],
      'max_middle_frames': caps.maxMiddleFrames,
      'max_references': generic ? null : caps.maxReferences,
      'max_prompt_characters': caps.maxPromptCharacters,
      'supports_audio_only_reference': caps.supportsAudioOnlyReference,
      'supports_last_frame_only': caps.supportsLastFrameOnly,
      'supports_adaptive_text_ratio': channel.supportsAdaptiveTextRatio,
      'frames_require_adaptive_ratio':
          channel.capabilities.framesRequireAdaptiveRatio,
      'requires_audio': channel.requiresAudio,
      'requires_prompt_extend': channel.requiresPromptExtend,
      'max_input_output_duration_ms': caps.maxInputOutputDurationMs,
      'references': {
        for (final entry in caps.references.entries)
          if (kinds.contains(entry.key))
            entry.key.name: {
              'max_count': generic ? null : entry.value.maxCount,
              'mime_types': entry.value.mimeTypes?.toList(),
              'max_size_mb': entry.value.maxSizeMb,
              'exclusive_max_size': entry.value.exclusiveMaxSize,
              'min_dimension': entry.value.minDimension,
              'max_dimension': entry.value.maxDimension,
              'min_ratio': entry.value.minRatio,
              'max_ratio': entry.value.maxRatio,
              'min_duration_ms': entry.value.minDurationMs,
              'max_duration_ms': entry.value.maxDurationMs,
              'min_total_duration_ms': entry.value.minTotalDurationMs,
              'max_total_duration_ms': entry.value.maxTotalDurationMs,
              'max_total_size_mb': entry.value.maxTotalSizeMb,
              'min_frame_rate': entry.value.minFrameRate,
              'max_frame_rate': entry.value.maxFrameRate,
              'min_pixels': entry.value.minPixels,
              'max_pixels': entry.value.maxPixels,
            },
      },
    },
    'defaults': {
      if (generic) ...{
        'resolution': channel.resolutions.first,
        'ratio': channel.ratios.first,
        'duration': 5,
      },
      'audio': channel.requestDefaults.audio,
      'prompt_extend': channel.requestDefaults.promptExtend,
    },
  };
}

Map<String, dynamic>? _audio(AiProvider provider, String model) {
  final channel = audioModelOptions(
    provider.type,
    model,
    providerId: provider.id,
  );
  if (channel == null) {
    return null;
  }
  final caps = channel.capabilities;
  return {
    'generic': channel.isUnlisted,
    'capabilities': {
      'speech': caps.speech,
      'requires_voice': caps.requiresVoice,
      if (caps.requiresAudioReference) 'requires_audio_reference': true,
      'supports_instructions': caps.supportsInstructions,
      'requires_instructions': caps.requiresInstructions,
      'voices': caps.voices,
      'input_types': ['text', ...caps.references.keys],
      'max_prompt_characters': caps.maxPromptCharacters,
      'max_output_duration_ms': caps.maxOutputDurationMs,
      'allows_mixed_references': caps.allowsMixedReferences,
      'supports_audio_reference_placeholders':
          caps.supportsAudioReferencePlaceholders,
      'requires_all_audio_references_mentioned':
          channel.protocolOptions.requiresAllAudioReferencesMentioned,
      if (channel.music case final music?) ...{
        'supports_lyrics': music.acceptsLyrics,
        'requires_lyrics': music.requiresLyrics,
        'max_lyrics_characters': music.maxLyrics,
      },
      'output_formats': channel.music != null
          ? ['mp3']
          : switch (provider.typeConfig.audioProtocol!) {
              AudioProtocol.seed_audio ||
              AudioProtocol.qwen_tts ||
              AudioProtocol.compshare_tts => ['wav'],
              AudioProtocol.atlascloud_audio => [
                channel.requestDefaults.responseFormat!,
              ],
              AudioProtocol.openai_speech ||
              AudioProtocol.moss_audio ||
              AudioProtocol.mimo_tts => ['mp3', 'wav'],
              AudioProtocol.minimax_music => ['mp3'],
              AudioProtocol.openrouter_speech => ['pcm', 'mp3'],
              AudioProtocol.new_api_speech =>
                channel.catalogId.contains('gemini-')
                    ? ['wav']
                    : ['mp3', 'wav'],
            },
      'references': {
        for (final entry in caps.references.entries)
          entry.key: {
            'max_count': channel.isUnlisted && entry.value.maxCount == 0
                ? null
                : entry.value.maxCount,
            'mime_types': entry.value.mimeTypes.toList(),
            'max_bytes': channel.isUnlisted ? null : entry.value.maxBytes,
            'max_duration_ms': entry.value.maxDurationMs,
          },
      },
    },
    'defaults': channel.requestDefaults.toJson(),
  };
}

Map<String, dynamic>? _asr(AiProvider provider, String modelId) {
  final model = resolveAsrModel(provider.type, modelId);
  if (model == null) {
    return null;
  }
  return {
    'generic': lookupAsrModel(provider.type, modelId) == null,
    'capabilities': {
      'input_formats': model.formats.toList(),
      'max_input_bytes': model.maxBytes,
      if (model.maxDuration case final limit?)
        'max_input_duration_ms': limit.inMilliseconds,
      'requires_source_url': model.requiresSourceUrl,
    },
  };
}
