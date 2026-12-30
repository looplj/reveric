// 职责: 组合音频渠道的型号映射、能力覆盖、请求默认值与协议要求，并按 provider 类型查找渠道型号。
// 关联文件:
//   lib/shared/models/audio/catalog.dart
//   lib/shared/models/audio/config.dart
//   lib/shared/models/audio/request.dart
//   lib/shared/models/ai_provider.dart

import '../ai_provider.dart' show ModelIdSource, aiProviderTypeConfigFor;
import '../openrouter_media.dart';
import 'catalog.dart';
import 'speech.dart';
import 'atlascloud.dart';
import 'music.dart';

enum AudioProtocol {
  compshare_tts,
  moss_audio,
  seed_audio,
  minimax_music,
  openrouter_speech,
  openai_speech,
  new_api_speech,
  qwen_tts,
  atlascloud_audio,
  mimo_tts,
}

class AudioProtocolOptions {
  const AudioProtocolOptions({
    this.requiresAllAudioReferencesMentioned = false,
    this.qwenUsesSpeechSynthesizer = false,
  });
  final bool requiresAllAudioReferencesMentioned;
  final bool qwenUsesSpeechSynthesizer;
}

class AudioChannelModel {
  const AudioChannelModel({
    required this.catalogId,
    this.discovered,
    this.music,
    this._unlisted,
    this._capabilities = const AudioModelCapabilities(),
    this._requestDefaults = const AudioRequestDefaults(),
    this.protocolOptions = const AudioProtocolOptions(),
  });
  final String catalogId;
  final MusicModel? music;
  final OpenRouterSpeechSpec? discovered;
  final AudioModelCatalogEntry? _unlisted;
  bool get isUnlisted => _unlisted != null;
  bool get supportsVoiceSelection =>
      isUnlisted ? capabilities.speech : capabilities.requiresVoice;
  final AudioModelCapabilities _capabilities;
  final AudioRequestDefaults _requestDefaults;
  final AudioProtocolOptions protocolOptions;
  AudioModelCatalogEntry get model =>
      music?.entry ??
      _unlisted ??
      audioModelsCatalog[catalogId] ??
      AudioModelCatalogEntry(
        capabilities: AudioModelCapabilities(
          speech: true,
          requiresVoice: discovered!.hasVoice,
          references: const {
            'audio': AudioReferenceLimits(
              maxBytes: 15 * 1024 * 1024,
              mimeTypes: {'audio/wav', 'audio/x-wav', 'audio/mpeg'},
            ),
            'image': AudioReferenceLimits(
              maxBytes: 15 * 1024 * 1024,
              mimeTypes: {'image/jpeg', 'image/png', 'image/webp'},
            ),
          },
        ),
        requestDefaults: const AudioRequestDefaults(),
      );
  AudioModelCapabilities get capabilities => model.capabilities
      .merge(discovered?.capabilities ?? const AudioModelCapabilities())
      .merge(_capabilities);
  AudioRequestDefaults get requestDefaults => model.requestDefaults
      .merge(discovered?.defaults ?? const AudioRequestDefaults())
      .merge(_requestDefaults);
}

final audioChannelModels = <AudioProtocol, Map<String, AudioChannelModel>>{
  AudioProtocol.mimo_tts: {
    for (final id in mimoSpeechModels.keys)
      id: AudioChannelModel(catalogId: id),
  },
  AudioProtocol.compshare_tts: {
    for (final id in ['indextts2', 'indextts2.5'])
      id: AudioChannelModel(catalogId: id),
  },
  AudioProtocol.moss_audio: {
    for (final id in [
      'moss-tts-1.5-flash',
      'moss-tts-1.0-pro',
      'moss-voice-generator-1.0',
    ])
      id: AudioChannelModel(catalogId: id),
  },
  // https://modelgo.ai/docs/models/audio/speech
  AudioProtocol.openai_speech: {
    for (final id in ['tts-1', 'tts-1-hd', 'gpt-4o-mini-tts'])
      id: AudioChannelModel(catalogId: id),
    for (final id in ['speech-2.8-hd', 'speech-2.8-turbo'])
      id: AudioChannelModel(
        catalogId: 'minimax/speech-2.8-hd',
        capabilities: AudioModelCapabilities(
          voices: [
            'female-shaonv',
            ...speechModels['minimax/speech-2.8-hd']!.voices,
          ],
        ),
        requestDefaults: const AudioRequestDefaults(
          voice: ConfigValue('female-shaonv'),
        ),
      ),
  },
  AudioProtocol.new_api_speech: {
    for (final id in ['tts-1', 'tts-1-hd', 'gpt-4o-mini-tts'])
      id: AudioChannelModel(catalogId: id),
    for (final id in [
      'gemini-2.5-flash-tts',
      'gemini-2.5-pro-tts',
      'gemini-3.1-flash-tts',
      'gemini-3.8-flash-tts',
    ])
      id: AudioChannelModel(
        catalogId: 'google/$id',
        requestDefaults: AudioRequestDefaults(
          voice: ConfigValue('Kore'),
          responseFormat: ConfigValue('wav'),
        ),
      ),
  },
  AudioProtocol.atlascloud_audio: {
    'bytedance/seed-audio-1.0': AudioChannelModel(catalogId: 'seed-audio-1.0'),
    for (final id in atlasCloudSpeechModels.keys)
      id: AudioChannelModel(catalogId: id),
  },
  AudioProtocol.qwen_tts: {
    for (final id in [
      'qwen-audio-3.1-tts-plus',
      'qwen-audio-3.0-tts-flash',
      'qwen-audio-3.1-tts-next',
    ])
      id: AudioChannelModel(
        catalogId: id,
        protocolOptions: AudioProtocolOptions(qwenUsesSpeechSynthesizer: true),
      ),
  },
  AudioProtocol.seed_audio: {
    'seed-audio-1.0': AudioChannelModel(catalogId: 'seed-audio-1.0'),
    for (final id in doubaoTtsVoices.keys) id: AudioChannelModel(catalogId: id),
  },
  AudioProtocol.minimax_music: {
    'speech-2.8-hd': const AudioChannelModel(
      catalogId: 'minimax/speech-2.8-hd',
      requestDefaults: AudioRequestDefaults(
        sampleRate: ConfigValue(32000),
        bitrate: ConfigValue(128000),
      ),
    ),
  },
  AudioProtocol.openrouter_speech: {
    for (final id in speechModels.keys)
      id: AudioChannelModel(
        catalogId: id,
        requestDefaults: id == 'heygen/heygen-voice-1-turbo:free'
            ? const AudioRequestDefaults(responseFormat: ConfigValue('pcm'))
            : const AudioRequestDefaults(),
      ),
    'bytedance-seed/seed-audio-1-0': AudioChannelModel(
      catalogId: 'seed-audio-1.0',
      capabilities: AudioModelCapabilities(
        references: {
          'audio': AudioReferenceLimits(
            mimeTypes: {'audio/wav', 'audio/x-wav', 'audio/mpeg', 'audio/ogg'},
          ),
        },
      ),
      // PCM rate and channels come from response headers, not a request option.
      requestDefaults: AudioRequestDefaults(
        responseFormat: ConfigValue('pcm'),
        sampleRate: ConfigValue(null),
      ),
      protocolOptions: AudioProtocolOptions(
        requiresAllAudioReferencesMentioned: true,
      ),
    ),
    // https://openrouter.ai/api/v1/audio/speech/models/bytedance-seed/seed-audio-1-5
    'bytedance-seed/seed-audio-1-5': const AudioChannelModel(
      catalogId: 'seed-audio-1.5',
      capabilities: AudioModelCapabilities(
        references: {'audio': AudioReferenceLimits(maxCount: 3)},
      ),
    ),
  },
};

/// 按 provider 类型查找渠道型号：先精确匹配渠道 ID；可接中转站的渠道再从 ID
/// 中识别目录型号。找不到时返回 null，是否允许使用由业务层决定。
AudioChannelModel? lookupAudioChannelModel(
  String providerType,
  String? modelId, {
  String? providerId,
}) {
  final config = aiProviderTypeConfigFor(providerType);
  final models = audioChannelModels[config?.audioProtocol];
  if (config == null || models == null) {
    return null;
  }
  final exact = models[modelId?.trim()];
  final discovered = config.audioProtocol == AudioProtocol.openrouter_speech
      ? (openRouterAudio[providerId]?[modelId?.trim()])
      : null;
  if (discovered != null && modelId != null) {
    final catalogId = exact?.catalogId ?? recognizeAudioModel(modelId);
    return AudioChannelModel(
      catalogId: catalogId ?? modelId,
      discovered: discovered,
      capabilities: exact?._capabilities ?? const AudioModelCapabilities(),
      requestDefaults: exact?._requestDefaults ?? const AudioRequestDefaults(),
      protocolOptions: exact?.protocolOptions ?? const AudioProtocolOptions(),
    );
  }
  if (exact != null || config.modelIdSource == ModelIdSource.registered) {
    return exact;
  }
  final catalogId = recognizeAudioModel(modelId);
  return models.values
      .where((channel) => channel.catalogId == catalogId)
      .firstOrNull;
}

/// 未登记的型号只继承协议的编码方式，不借用其他型号的限制。
AudioChannelModel? audioModelOptions(
  String type,
  String? id, {
  String? providerId,
}) {
  final config = aiProviderTypeConfigFor(type);
  final music = config?.musicProtocol?.lookup(id);
  if (music != null) {
    return AudioChannelModel(catalogId: id!, music: music);
  }
  final protocol = config?.audioProtocol;
  if (protocol == null || id == null || id.trim().isEmpty) {
    return null;
  }
  final known = lookupAudioChannelModel(type, id, providerId: providerId);
  if (known != null) {
    return known;
  }
  final gemini =
      protocol == AudioProtocol.new_api_speech && id.contains('gemini-');
  final speech = switch (protocol) {
    AudioProtocol.seed_audio => false,
    AudioProtocol.minimax_music => id.startsWith('speech-'),
    _ => true,
  };
  final media =
      protocol == AudioProtocol.openrouter_speech ||
      protocol == AudioProtocol.seed_audio;
  final format = switch (protocol) {
    AudioProtocol.seed_audio ||
    AudioProtocol.mimo_tts ||
    AudioProtocol.qwen_tts ||
    AudioProtocol.compshare_tts => 'wav',
    _ => gemini ? 'wav' : 'mp3',
  };
  final voice = switch (protocol) {
    AudioProtocol.openai_speech => 'alloy',
    AudioProtocol.new_api_speech => gemini ? 'Kore' : 'alloy',
    AudioProtocol.compshare_tts => 'auto',
    _ => null,
  };
  return AudioChannelModel(
    catalogId: id,
    unlisted: AudioModelCatalogEntry(
      capabilities: AudioModelCapabilities(
        speech: speech,
        requiresVoice: false,
        voices: [?voice],
        supportsInstructions:
            protocol == AudioProtocol.new_api_speech ||
            protocol == AudioProtocol.openrouter_speech ||
            protocol == AudioProtocol.mimo_tts,
        allowsMixedReferences: media,
        references: {
          if (media || protocol == AudioProtocol.compshare_tts)
            'audio': AudioReferenceLimits(
              maxCount: media ? null : 1,
              mimeTypes: const {
                'audio/wav',
                'audio/x-wav',
                'audio/mpeg',
                'audio/mp3',
                'audio/ogg',
                'audio/flac',
                'audio/mp4',
                'audio/x-m4a',
              },
            ),
          if (media)
            'image': const AudioReferenceLimits(
              mimeTypes: {'image/jpeg', 'image/png', 'image/webp'},
            ),
        },
      ),
      requestDefaults: AudioRequestDefaults(
        responseFormat: ConfigValue(format),
        voice: voice == null ? null : ConfigValue(voice),
      ),
    ),
  );
}

List<String> musicModelsForProvider(String providerType) =>
    aiProviderTypeConfigFor(
      providerType,
    )?.musicProtocol?.models.keys.toList(growable: false) ??
    const [];

List<String> audioModelsForProvider(String providerType) =>
    audioChannelModels[aiProviderTypeConfigFor(providerType)?.audioProtocol]
        ?.keys
        .toList(growable: false) ??
    const [];
