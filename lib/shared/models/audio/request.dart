// 职责: 合并音频请求默认值、保存不可变请求快照并校验模型与渠道能力。
// 关联文件:
//   lib/shared/models/audio/catalog.dart
//   lib/shared/models/audio/exception.dart
//   lib/shared/models/audio/channels.dart
//   lib/shared/services/production/audio_generate_orchestrator.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
import '../../localization/locale_keys.dart';
import '../ai_provider.dart';
import 'exception.dart';
import 'catalog.dart';
import 'channels.dart';
import 'music.dart';
export 'config.dart' show AudioRequestDefaults, ConfigValue;

class AudioReference {
  const AudioReference({
    required this.assetId,
    required this.kind,
    required this.mimeType,
    required this.bytes,
    this.durationMs,
    this.clipId,
    this.inputId,
  });
  final String assetId, kind, mimeType;
  final int bytes;
  final int? durationMs;
  final String? clipId;
  final String? inputId;
  Map<String, dynamic> toJson() => {
    'asset_id': assetId,
    'kind': kind,
    'mime_type': mimeType,
    'bytes': bytes,
    'duration_ms': durationMs,
    'clip_id': clipId,
    'input_id': inputId,
  };
  factory AudioReference.fromJson(Map<String, dynamic> json) => AudioReference(
    assetId: json['asset_id'] as String,
    kind: json['kind'] as String,
    mimeType: json['mime_type'] as String,
    bytes: json['bytes'] as int,
    durationMs: json['duration_ms'] as int?,
    clipId: json['clip_id'] as String?,
    inputId: json['input_id'] as String?,
  );
}

class AudioRequest {
  AudioRequest({
    required this.providerId,
    required this.modelId,
    required this.prompt,
    required this.originalPrompt,
    this.parameters = const AudioRequestDefaults(),
    List<AudioReference> references = const [],
  }) : references = List.unmodifiable(references),
       _resolvedFor = null;

  AudioRequest._resolved(
    AudioRequest source,
    this.parameters,
    this._resolvedFor,
  ) : providerId = source.providerId,
      modelId = source.modelId,
      prompt = source.prompt,
      originalPrompt = source.originalPrompt,
      references = source.references;

  // 只复用本次预览已校验的不可变请求。重新加载或修改参数后重新解析。
  final String? _resolvedFor;
  final String providerId, modelId, prompt, originalPrompt;
  final List<AudioReference> references;
  final AudioRequestDefaults parameters;

  AudioRequest withDefaults(AudioRequestDefaults defaults) => AudioRequest(
    providerId: providerId,
    modelId: modelId,
    prompt: prompt,
    originalPrompt: originalPrompt,
    references: references,
    parameters: defaults.merge(parameters),
  );
  Map<String, dynamic> toJson() => {
    'provider_id': providerId,
    'model_id': modelId,
    'prompt': prompt,
    'original_prompt': originalPrompt,
    'parameters': parameters.toJson(),
    'references': references.map((r) => r.toJson()).toList(),
  };
  factory AudioRequest.fromJson(Map<String, dynamic> json) => AudioRequest(
    providerId: json['provider_id'] as String,
    modelId: json['model_id'] as String,
    prompt: json['prompt'] as String,
    originalPrompt: json['original_prompt'] as String,
    parameters: AudioRequestDefaults.fromJson(
      json['parameters'] as Map<String, dynamic>,
    ),
    references: (json['references'] as List)
        .map((v) => AudioReference.fromJson(v as Map<String, dynamic>))
        .toList(),
  );
}

class AudioCapabilities {
  const AudioCapabilities(this.modelId, {this.providerType, this.providerId});
  factory AudioCapabilities.forProvider(String modelId, AiProvider provider) {
    if (!supports(provider)) {
      throw const AudioException('invalid_config');
    }
    return AudioCapabilities(
      modelId,
      providerType: provider.type,
      providerId: provider.id,
    );
  }
  final String modelId;

  /// 为 null 时只按目录型号校验，不叠加渠道覆盖。
  final String? providerType;
  final String? providerId;
  AudioChannelModel? get _channel => providerType == null
      ? null
      : audioModelOptions(providerType!, modelId, providerId: providerId);
  MusicModel? get music {
    if (providerType != null) {
      return _channel?.music;
    }
    for (final protocol in MusicProtocol.values) {
      final model = protocol.models[modelId];
      if (model != null) {
        return model;
      }
    }
    return null;
  }

  bool get supportsVoiceSelection =>
      _channel?.supportsVoiceSelection ?? model.requiresVoice;

  AudioModelCapabilities get model {
    if (providerType != null) {
      return _channel?.capabilities ??
          (throw const AudioException('invalid_config'));
    }
    return music?.entry.capabilities ??
        lookupAudioModel(modelId)?.capabilities ??
        (throw const AudioException('invalid_config'));
  }

  static bool supports(AiProvider provider) =>
      provider.typeConfig.audioProtocol != null ||
      provider.typeConfig.musicProtocol != null;
  bool supportsProvider(AiProvider provider) =>
      (supports(provider) && provider.hasAudioGenerationModel(modelId)) ||
      provider.typeConfig.musicProtocol?.lookup(modelId) != null ||
      lookupAudioChannelModel(
            provider.type,
            modelId,
            providerId: provider.id,
          ) !=
          null;

  void validateSelection(Iterable<String> kinds) {
    final counts = <String, int>{};
    for (final kind in kinds) {
      counts.update(kind, (n) => n + 1, ifAbsent: () => 1);
    }
    final capabilities = model;
    if (!capabilities.allowsMixedReferences && counts.length > 1) {
      throw AudioException(
        'audio_reference_mixed',
        detail:
            'This audio model cannot mix ${counts.keys.join(' and ')} '
            'references. Keep only one reference type in inputs.',
      );
    }
    final references = capabilities.references;
    for (final entry in counts.entries) {
      final limit = references[entry.key];
      if (limit == null || !limit.allowsCount(entry.value)) {
        throw AudioException(
          'audio_reference_count',
          detail: limit == null
              ? 'This audio model does not support ${entry.key} references. '
                    'Remove them from inputs or choose a compatible model.'
              : 'Too many ${entry.key} references in inputs. '
                    'This audio model accepts at most ${limit.maxCount}, '
                    'received ${entry.value}.',
        );
      }
    }
  }

  bool accepts(Iterable<String> kinds) {
    try {
      validateSelection(kinds);
      return true;
    } on AudioException {
      return false;
    }
  }

  void validateReference(AudioReference ref) {
    final limit = model.references[ref.kind];
    if (limit == null || !limit.mimeTypes.contains(ref.mimeType)) {
      throw const AudioException('audio_reference_format');
    }
    if (!limit.allowsBytes(ref.bytes)) {
      throw const AudioException('audio_reference_size');
    }
    if (limit.maxDurationMs != null &&
        (ref.durationMs == null ||
            ref.durationMs! <= 0 ||
            ref.durationMs! > limit.maxDurationMs!)) {
      throw const AudioException('audio_reference_duration');
    }
  }

  void validateReferences(List<AudioReference> references) {
    validateSelection(references.map((r) => r.kind));
    for (final ref in references) {
      validateReference(ref);
    }
  }

  void validate(AudioRequest request) {
    final model = this.model;
    final limit = model.maxPromptCharacters;
    final song = music;
    final prompt =
        song?.prompt(request.prompt, request.parameters.lyrics) ??
        request.prompt;
    if (request.modelId != modelId ||
        request.prompt.trim().isEmpty ||
        (limit != null && prompt.runes.length > limit)) {
      throw const AudioException('audio_prompt_length');
    }
    final lyrics = request.parameters.lyrics;
    if (lyrics != null &&
        (song == null ||
            !song.acceptsLyrics ||
            lyrics.trim().isEmpty ||
            (song.maxLyrics != null &&
                lyrics.runes.length > song.maxLyrics!))) {
      throw const AudioException('invalid_config');
    }
    if (song != null &&
        ((song.requiresLyrics && lyrics == null) ||
            request.parameters.voice != null)) {
      throw const AudioException('invalid_config');
    }
    if (model.requiresVoice &&
        request.references.isEmpty &&
        request.parameters.voice == null) {
      throw const AudioException('audio_voice_required');
    }
    if (model.requiresAudioReference &&
        !request.references.any((reference) => reference.kind == 'audio')) {
      throw const AudioException(
        'invalid_reference',
        messageKey: LocaleKeys.productionSpeechReferenceRequired,
      );
    }
    if (model.requiresInstructions &&
        (request.parameters.instructions?.trim().isEmpty ?? true)) {
      throw const AudioException('invalid_config');
    }
    if ((request.parameters.instructions?.isNotEmpty ?? false) &&
        !model.supportsInstructions) {
      throw const AudioException('invalid_config');
    }
    if (request.parameters.voice != null && request.references.isNotEmpty) {
      throw const AudioException('invalid_reference');
    }
    validateReferences(request.references);
    if (!model.supportsAudioReferencePlaceholders) {
      return;
    }
    for (final match in RegExp(
      r'@(?:Audio|音频)(\d+)',
    ).allMatches(request.prompt)) {
      final ordinal = int.parse(match.group(1)!);
      if (ordinal < 1 ||
          ordinal > request.references.length ||
          request.references[ordinal - 1].kind != 'audio') {
        throw const AudioException('invalid_reference');
      }
    }
    if (providerType != null &&
        lookupAudioChannelModel(
              providerType!,
              modelId,
              providerId: providerId,
            )?.protocolOptions.requiresAllAudioReferencesMentioned ==
            true &&
        request.references.length > 1) {
      for (var i = 1; i <= request.references.length; i++) {
        if (!RegExp('@Audio$i(?![0-9])').hasMatch(request.prompt)) {
          throw const AudioException('invalid_reference');
        }
      }
    }
  }
}

/// 合并已知型号或协议的默认参数，保留请求中的自定义型号。
AudioRequest resolveAudioRequest(String providerType, AudioRequest request) {
  if (request._resolvedFor == providerType) {
    return request;
  }
  final channel = audioModelOptions(
    providerType,
    request.modelId,
    providerId: request.providerId,
  );
  if (channel == null) {
    throw const AudioException('invalid_config');
  }
  final defaults = channel.requestDefaults;
  var parameters = defaults.merge(request.parameters);
  if (channel.isUnlisted &&
      defaults.voice != null &&
      request.parameters.voice == null) {
    // 参考音频与预设音色互斥，编辑器的空音色只在无参考时使用协议默认值。
    parameters = parameters.merge(
      AudioRequestDefaults(
        voice: ConfigValue(request.references.isEmpty ? defaults.voice : null),
      ),
    );
  }
  final resolved = AudioRequest._resolved(request, parameters, providerType);
  AudioCapabilities(
    request.modelId,
    providerType: providerType,
    providerId: request.providerId,
  ).validate(resolved);
  if (resolved.parameters.responseFormat == null ||
      (channel.music != null && resolved.parameters.responseFormat != 'mp3') ||
      (resolved.parameters.sampleRate != null &&
          resolved.parameters.sampleRate! <= 0) ||
      (resolved.parameters.bitrate != null &&
          resolved.parameters.bitrate! <= 0)) {
    throw const AudioException('invalid_config');
  }
  return resolved;
}
