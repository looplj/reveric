// 职责: 定义 AI 供应商类型、运行时配置、业务模型及 Drift AiProvider 扩展方法。
// 关联文件:
//   lib/shared/database/app_database.dart
//   lib/shared/providers/ai_providers.dart
//   lib/shared/providers/settings_providers.dart
//   lib/shared/localization/ai_provider_localization.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/en/provider.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/zh-CN/provider.json

import 'dart:io';
import 'dart:ui' show Locale;

import 'package:easy_localization/easy_localization.dart' show tr;
import 'package:http/io_client.dart';
import 'package:http/http.dart' as http;

import '../../third/form/flutter_hook_form.dart';
import '../database/app_database.dart';
import 'ai_provider_config.dart';
import '../localization/locale_keys.dart';
import '../services/ai/codex/credentials.dart';
import '../services/proxy_client.dart';
import 'models_catalog.dart';
import 'gateway_chat_protocol.dart';
import 'modelgo.dart';
import 'tokendance.dart';
import 'provider_brand.dart' show apiBarOrigin;
import 'plugin/text.dart';
import 'plugin/provider_registry.dart';
import 'transcription/catalog.dart';
import 'audio/channels.dart';
import 'audio/music.dart';
import 'image/channels.dart';
import 'video/request.dart';

export '../database/app_database.dart'
    show AiProvider, AiProviders, AiProvidersCompanion;

// ==================== 枚举与配置类型 ====================

enum AiProviderType {
  openai,
  codex,
  openai_compatible,
  apibar,
  api88,
  apikey,
  noonoo,
  infistar,
  ooki,
  token91,
  modelgo,
  tokendance,
  openrouter,
  aiapi_network,
  xai,
  anthropic,
  qwen,
  qwen_token_plan,
  gemini,
  deepseek,
  moonshot,
  zhipu,
  doubao,
  volcengine,
  doubao_audio,
  minimax,
  metaso,
  compshare,
  agnes,
  atlascloud,
  sand_ai,
  bach,
  purefox,
  purefox_media,
  moss,
  mimo,
  comfyui,
}

enum ReasoningEffort { none, low, medium, high }

enum AiModelKind { chat, image, video, audio, music, asr }

/// 渠道上的型号 ID 由谁决定。
enum ModelIdSource {
  /// 官方或聚合平台目录：渠道表即完整清单，只按精确 ID 查找能力。
  registered,

  /// 可能接入中转站，型号 ID 由对方任意命名：需要从 ID 中识别目录型号。
  open,
}

enum UploadProtocol {
  compshare_image_assets,
  apibar_media,
  api88_media,
  minimax_files,
  purefox_uploads,
  atlascloud_media,
  sand_ai_assets,
  bach_media,
}

class AiProviderTypeConfig {
  final String displayName;
  final PluginText? localizedName;
  final Set<AiModelKind> providerModelKinds;
  final bool fixedBaseUrl;
  final bool usesNewApi;
  final ModelIdSource modelIdSource;
  final ImageProtocol? imageProtocol;
  final VideoProtocol? videoProtocol;
  final AudioProtocol? audioProtocol;
  final MusicProtocol? musicProtocol;
  final UploadProtocol? uploadProtocol;
  final bool supportsAssetCertification;

  /// 不经过媒体协议的能力（chat）。
  final Set<AiModelKind> _textModelKinds;

  const AiProviderTypeConfig({
    required this.displayName,
    this.localizedName,
    this.providerModelKinds = const {},
    required this.modelIdSource,
    this._textModelKinds = const {},
    ImageProtocol? imageProtocol,
    VideoProtocol? videoProtocol,
    AudioProtocol? audioProtocol,
    this.musicProtocol,
    this.uploadProtocol,
    this.supportsAssetCertification = false,
    this.fixedBaseUrl = false,
    this.usesNewApi = false,
  }) : imageProtocol =
           imageProtocol ?? (usesNewApi ? ImageProtocol.new_api_images : null),
       videoProtocol =
           videoProtocol ?? (usesNewApi ? VideoProtocol.new_api_video : null),
       audioProtocol =
           audioProtocol ?? (usesNewApi ? AudioProtocol.new_api_speech : null);

  Set<AiModelKind> get supportedModelKinds => {
    if (usesNewApi) AiModelKind.chat,
    ..._textModelKinds,
    ...providerModelKinds,
    if (imageProtocol != null) AiModelKind.image,
    if (videoProtocol != null) AiModelKind.video,
    if (audioProtocol != null) AiModelKind.audio,
    if (musicProtocol != null) AiModelKind.music,
  };
}

const Set<AiModelKind> _chatOnlyKinds = {AiModelKind.chat};

final Map<String, AiProviderTypeConfig> aiProviderTypeConfigs = {
  'modelgo': AiProviderTypeConfig(
    displayName: 'ModelGo',
    modelIdSource: ModelIdSource.registered,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.openai_images,
    videoProtocol: VideoProtocol.modelgo_video,
    audioProtocol: AudioProtocol.openai_speech,
    fixedBaseUrl: true,
  ),
  'tokendance': AiProviderTypeConfig(
    displayName: 'TokenDance',
    modelIdSource: ModelIdSource.registered,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.openai_images,
    videoProtocol: VideoProtocol.tokendance_video,
    fixedBaseUrl: true,
  ),
  'comfyui': AiProviderTypeConfig(
    displayName: 'ComfyUI',
    modelIdSource: ModelIdSource.registered,
    imageProtocol: ImageProtocol.comfyui,
    videoProtocol: VideoProtocol.comfyui,
  ),
  'mimo': AiProviderTypeConfig(
    displayName: 'Xiaomi MiMo',
    modelIdSource: ModelIdSource.registered,
    textModelKinds: _chatOnlyKinds,
    audioProtocol: AudioProtocol.mimo_tts,
    fixedBaseUrl: true,
  ),
  'moss': AiProviderTypeConfig(
    displayName: 'MOSS',
    modelIdSource: ModelIdSource.registered,
    imageProtocol: ImageProtocol.moss_image,
    audioProtocol: AudioProtocol.moss_audio,
    fixedBaseUrl: true,
  ),
  'atlascloud': AiProviderTypeConfig(
    musicProtocol: MusicProtocol.atlascloud,
    supportsAssetCertification: true,
    displayName: 'AtlasCloud',
    uploadProtocol: UploadProtocol.atlascloud_media,
    modelIdSource: ModelIdSource.registered,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.atlascloud_image,
    videoProtocol: VideoProtocol.atlascloud_video,
    audioProtocol: AudioProtocol.atlascloud_audio,
    fixedBaseUrl: true,
  ),
  'sand_ai': AiProviderTypeConfig(
    displayName: 'Sand AI',
    modelIdSource: ModelIdSource.registered,
    videoProtocol: VideoProtocol.ark_video,
    uploadProtocol: UploadProtocol.sand_ai_assets,
    fixedBaseUrl: true,
  ),
  'openai': AiProviderTypeConfig(
    displayName: 'OpenAI',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.openai_images,
  ),
  'codex': AiProviderTypeConfig(
    displayName: 'Codex',
    modelIdSource: ModelIdSource.registered,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.codex_image,
    fixedBaseUrl: true,
  ),
  'openai_compatible': AiProviderTypeConfig(
    displayName: 'OpenAI Compatible',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.openai_images,
  ),
  'api88': AiProviderTypeConfig(
    displayName: '88API',
    uploadProtocol: UploadProtocol.api88_media,
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.new_api_images,
    videoProtocol: VideoProtocol.new_api_video,
    audioProtocol: AudioProtocol.new_api_speech,
    fixedBaseUrl: true,
    usesNewApi: true,
  ),
  'apibar': AiProviderTypeConfig(
    displayName: 'APIBar',
    modelIdSource: ModelIdSource.registered,
    fixedBaseUrl: true,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.apibar_images,
    videoProtocol: VideoProtocol.apibar_video,
    uploadProtocol: UploadProtocol.apibar_media,
  ),
  'apikey': AiProviderTypeConfig(
    displayName: 'APIKEY.FAN',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
    fixedBaseUrl: true,
    usesNewApi: true,
  ),
  'token91': AiProviderTypeConfig(
    displayName: '91Token',
    modelIdSource: ModelIdSource.open,
    fixedBaseUrl: true,
    usesNewApi: true,
  ),
  'bach': AiProviderTypeConfig(
    displayName: 'Bach',
    modelIdSource: ModelIdSource.registered,
    videoProtocol: VideoProtocol.bach_video,
    uploadProtocol: UploadProtocol.bach_media,
    fixedBaseUrl: true,
  ),
  'noonoo': AiProviderTypeConfig(
    displayName: 'noonoo.ai',
    modelIdSource: ModelIdSource.open,
    fixedBaseUrl: true,
    usesNewApi: true,
  ),
  'infistar': AiProviderTypeConfig(
    displayName: '无限星河',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
    fixedBaseUrl: true,
    usesNewApi: true,
  ),
  'ooki': AiProviderTypeConfig(
    displayName: 'OOKiAPI',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.new_api_images,
    videoProtocol: VideoProtocol.new_api_video,
    audioProtocol: AudioProtocol.new_api_speech,
    fixedBaseUrl: true,
    usesNewApi: true,
  ),
  'openrouter': AiProviderTypeConfig(
    musicProtocol: MusicProtocol.openrouter,
    displayName: 'OpenRouter',
    modelIdSource: ModelIdSource.registered,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.openrouter_image,
    videoProtocol: VideoProtocol.openrouter_video,
    audioProtocol: AudioProtocol.openrouter_speech,
    fixedBaseUrl: true,
  ),
  'aiapi_network': AiProviderTypeConfig(
    displayName: 'AI API (aiapi.network)',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
    fixedBaseUrl: true,
  ),
  'xai': AiProviderTypeConfig(
    displayName: 'xAI',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.openai_images,
  ),
  'anthropic': AiProviderTypeConfig(
    displayName: 'Anthropic',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
  ),
  'qwen': AiProviderTypeConfig(
    musicProtocol: MusicProtocol.bailian,
    displayName: 'Qwen',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.qwen_image,
    videoProtocol: VideoProtocol.wan_video,
    audioProtocol: AudioProtocol.qwen_tts,
  ),
  'qwen_token_plan': AiProviderTypeConfig(
    displayName: 'Qwen Token Plan',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.qwen_image,
    videoProtocol: VideoProtocol.wan_video,
    audioProtocol: AudioProtocol.qwen_tts,
    fixedBaseUrl: true,
  ),
  'gemini': AiProviderTypeConfig(
    musicProtocol: MusicProtocol.gemini,
    displayName: 'Gemini',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.gemini_image,
  ),
  'deepseek': AiProviderTypeConfig(
    displayName: 'DeepSeek',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
  ),
  'moonshot': AiProviderTypeConfig(
    displayName: 'Moonshot',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
  ),
  'zhipu': AiProviderTypeConfig(
    displayName: 'Zhipu',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
  ),
  'doubao': AiProviderTypeConfig(
    displayName: 'Doubao',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.ark_image,
    videoProtocol: VideoProtocol.ark_video,
  ),
  'volcengine': AiProviderTypeConfig(
    supportsAssetCertification: true,
    displayName: 'Volcengine',
    modelIdSource: ModelIdSource.registered,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.ark_image,
    videoProtocol: VideoProtocol.ark_video,
    fixedBaseUrl: true,
  ),
  'doubao_audio': AiProviderTypeConfig(
    displayName: 'Doubao Audio',
    modelIdSource: ModelIdSource.registered,
    audioProtocol: AudioProtocol.seed_audio,
    fixedBaseUrl: true,
  ),
  'metaso': AiProviderTypeConfig(
    displayName: 'METASO',
    uploadProtocol: UploadProtocol.minimax_files,
    modelIdSource: ModelIdSource.registered,
    videoProtocol: VideoProtocol.minimax_video_v2,
    fixedBaseUrl: true,
  ),
  'compshare': AiProviderTypeConfig(
    displayName: 'UCloud CompShare',
    modelIdSource: ModelIdSource.registered,
    imageProtocol: ImageProtocol.compshare_image,
    videoProtocol: VideoProtocol.minimax_video_v2,
    audioProtocol: AudioProtocol.compshare_tts,
    uploadProtocol: UploadProtocol.compshare_image_assets,
    fixedBaseUrl: true,
  ),
  'minimax': AiProviderTypeConfig(
    musicProtocol: MusicProtocol.minimax,
    displayName: 'MiniMax',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.minimax_image,
    videoProtocol: VideoProtocol.minimax_video_v2,
    audioProtocol: AudioProtocol.minimax_music,
  ),
  'agnes': AiProviderTypeConfig(
    displayName: 'Agnes',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
    imageProtocol: ImageProtocol.agnes_image,
    videoProtocol: VideoProtocol.agnes_video,
    fixedBaseUrl: true,
  ),
  'purefox': AiProviderTypeConfig(
    displayName: 'PureFox',
    modelIdSource: ModelIdSource.open,
    textModelKinds: _chatOnlyKinds,
    fixedBaseUrl: true,
  ),
  'purefox_media': AiProviderTypeConfig(
    uploadProtocol: UploadProtocol.purefox_uploads,
    displayName: 'PureFox Media',
    modelIdSource: ModelIdSource.registered,
    imageProtocol: ImageProtocol.purefox_media,
    videoProtocol: VideoProtocol.purefox_media,
    fixedBaseUrl: true,
  ),
};

/// Persisted type identity is shared by built-ins and plugin instances.
AiProviderTypeConfig? aiProviderTypeConfigFor(String type) =>
    aiProviderTypeConfigs[type];
Map<String, String> get aiProviderTypeDisplayNames => {
  for (final entry in aiProviderTypeConfigs.entries)
    entry.key: entry.value.displayName,
};
List<String> get customAiProviderTypes =>
    List.unmodifiable(aiProviderTypeConfigs.keys);

const api88DefaultBaseUrl = 'https://api.88api.net/v1';
const api88LegacyBaseUrl = 'https://api.88api.ai/v1';

const mimoDefaultBaseUrl = 'https://api.xiaomimimo.com/v1';
const mimoTokenPlanBaseUrls = <String>[
  'https://token-plan-cn.xiaomimimo.com/v1',
  'https://token-plan-sgp.xiaomimimo.com/v1',
  'https://token-plan-ams.xiaomimimo.com/v1',
];

String aiProviderFixedBaseUrl(AiProviderType type) => switch (type) {
  AiProviderType.mimo => mimoDefaultBaseUrl,
  AiProviderType.qwen_token_plan =>
    'https://token-plan.maas.qianwenaiapi.com/compatible-mode/v1',
  AiProviderType.moss => 'https://api.mosi.cn/v1',
  AiProviderType.metaso => 'https://metaso.cn/api/minimax',
  AiProviderType.compshare => 'https://cp.compshare.cn/minimax',
  AiProviderType.apibar => '$apiBarOrigin/v1',
  AiProviderType.api88 => api88DefaultBaseUrl,
  AiProviderType.apikey => 'https://api.apikey.fan/v1',
  AiProviderType.noonoo => 'https://api.noonoo.ai/v1',
  AiProviderType.infistar => 'https://infistar.cc/v1',
  AiProviderType.ooki => 'https://api.ookiapi.com/v1',
  AiProviderType.token91 => 'https://api.91token.com/v1',
  AiProviderType.bach => 'https://api-gen-na.bach.art/api/vdr',
  AiProviderType.atlascloud => 'https://api.atlascloud.ai/v1',
  AiProviderType.sand_ai => 'https://api.sand.ai/compatible/ark/api/v3',
  AiProviderType.agnes => agnesDefaultBaseUrl,
  AiProviderType.codex => 'https://chatgpt.com/backend-api/codex',
  AiProviderType.tokendance => 'https://tokendance.space/gateway/v1',
  AiProviderType.modelgo => 'https://api.modelgo.ai/v1',
  AiProviderType.openrouter => 'https://openrouter.ai/api/v1',
  AiProviderType.aiapi_network => 'https://api.aiapi.network/v1',
  AiProviderType.volcengine => 'https://ark.cn-beijing.volces.com/api/v3',
  AiProviderType.doubao_audio => 'https://openspeech.bytedance.com/api/v3',
  AiProviderType.purefox => 'https://vip.purefox.org/v1',
  AiProviderType.purefox_media => 'https://img.purefox.org/v1',
  _ => '',
};

List<String> aiProviderAlternateBaseUrls(AiProviderType type) => switch (type) {
  AiProviderType.api88 => const [api88LegacyBaseUrl],
  AiProviderType.agnes => const [agnesChinaBaseUrl],
  AiProviderType.mimo => mimoTokenPlanBaseUrls,
  _ => const [],
};

/// Codex 新配置的预设目录。
const codexPresetModels = <String>[
  'gpt-6-astra',
  'gpt-6-luna',
  'gpt-6.1-sol',
  'gpt-6.3-astra',
];

const codexPresetImageModels = <String>[
  'gpt-image-2.6-sunburst',
  'gpt-image-2.6-flare',
  'gpt-image-2.5-sunburst',
  'gpt-image-2.5-flare',
  'gpt-image-2',
];

/// MiniMax 没有公开的模型列表接口，「获取模型」使用这份目录。
const minimaxPresetChatModels = <String>[
  'MiniMax-M3',
  'MiniMax-M2.7',
  'MiniMax-M2.7-highspeed',
  'MiniMax-M2.5',
  'MiniMax-M2.5-highspeed',
  'MiniMax-M2.1',
];

/// MiniMax 聊天走官方 Anthropic 兼容入口（`<host>/anthropic`），思考内容以
/// thinking block 返回；视频、音频仍按原 Base URL 拼 `/v1/...`。
String minimaxAnthropicBaseUrl(String baseUrl) {
  var url = baseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
  if (url.endsWith('/anthropic')) {
    return url;
  }
  if (url.endsWith('/v1')) {
    url = url.substring(0, url.length - 3);
  }
  return '$url/anthropic';
}

const agnesDefaultBaseUrl = 'https://apihub.agnes-ai.com/v1';
const agnesChinaBaseUrl = 'https://api.agnes-ai.cn/v1';

const agnesPresetChatModels = <String>['agnes-3.0-flash', 'agnes-3.0-pro'];

const mimoPresetChatModels = <String>['mimo-v2.6-flash', 'mimo-v2.6-pro'];

const qwenDefaultBaseUrl = 'https://maas.qianwenaiapi.com/compatible-mode/v1';

/// Only the previous fixed endpoint is replaced; custom proxy URLs remain intact.
String qwenBaseUrl(String value) {
  final trimmed = value.trim().replaceFirst(RegExp(r'/+$'), '');
  return trimmed.isEmpty ||
          trimmed == 'https://dashscope.aliyuncs.com/apps/anthropic'
      ? qwenDefaultBaseUrl
      : value;
}

// ==================== Builtin 默认值 ====================

final List<AiProvider> aiProviderBuiltinDefaults = [
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    id: 'modelgo',
    name: 'ModelGo',
    builtin: true,
    type: 'modelgo',
    enabled: false,
    apiKey: '',
    baseUrl: aiProviderFixedBaseUrl(AiProviderType.modelgo),
    models: const [],
    imageModels: const [],
    audioModels: const [],
    videoModels: const [],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    id: 'api88',
    name: '88API',
    builtin: true,
    type: 'api88',
    enabled: false,
    apiKey: '',
    baseUrl: aiProviderFixedBaseUrl(AiProviderType.api88),
    models: const [],
    imageModels: const [],
    audioModels: const [],
    videoModels: const [],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    id: 'apibar',
    name: 'APIBar',
    builtin: true,
    type: 'apibar',
    enabled: false,
    apiKey: '',
    baseUrl: aiProviderFixedBaseUrl(AiProviderType.apibar),
    models: const [],
    imageModels: const [],
    audioModels: const [],
    videoModels: const [],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    id: 'metaso',
    name: '秘塔科技',
    builtin: true,
    type: 'metaso',
    enabled: false,
    apiKey: '',
    baseUrl: aiProviderFixedBaseUrl(AiProviderType.metaso),
    models: const [],
    imageModels: const [],
    audioModels: const [],
    videoModels: const [
      'MiniMax-H3',
      'MiniMax-H3-priority',
      'happywan',
      'seedance-2.0',
      'seedance-2.0-mini',
    ],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    id: 'compshare',
    name: '优云智算',
    builtin: true,
    type: 'compshare',
    enabled: false,
    apiKey: '',
    baseUrl: aiProviderFixedBaseUrl(AiProviderType.compshare),
    models: const [],
    imageModels: imageModelsForProvider('compshare'),
    audioModels: audioModelsForProvider('compshare'),
    videoModels: const ['MiniMax-H3'],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    id: 'token91',
    name: '91Token',
    builtin: true,
    type: 'token91',
    enabled: false,
    apiKey: '',
    baseUrl: aiProviderFixedBaseUrl(AiProviderType.token91),
    models: const [],
    imageModels: const [],
    audioModels: const [],
    videoModels: const [],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    id: 'bach',
    name: 'Bach',
    builtin: true,
    type: 'bach',
    enabled: false,
    apiKey: '',
    baseUrl: aiProviderFixedBaseUrl(AiProviderType.bach),
    models: const [],
    imageModels: const [],
    audioModels: const [],
    videoModels: const [
      'Bach-1.0-Pro',
      'Bach-1.0-Pro-Ads',
      'Bach-1.0-Pro-Film',
    ],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    id: 'apikey',
    name: 'APIKEY.FAN',
    builtin: true,
    type: 'apikey',
    enabled: false,
    apiKey: '',
    baseUrl: aiProviderFixedBaseUrl(AiProviderType.apikey),
    models: const [],
    imageModels: const [],
    audioModels: const [],
    videoModels: const [],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    id: 'noonoo',
    name: 'noonoo.ai',
    builtin: true,
    type: 'noonoo',
    enabled: false,
    apiKey: '',
    baseUrl: aiProviderFixedBaseUrl(AiProviderType.noonoo),
    models: const [],
    imageModels: const [],
    audioModels: const [],
    videoModels: const [],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    audioModels: const [],
    videoModels: const [],
    id: 'deepseek',
    name: 'DeepSeek',
    builtin: true,
    type: 'deepseek',
    enabled: false,
    apiKey: '',
    baseUrl: 'https://api.deepseek.com/v1',
    models: ['deepseek-v4-flash', 'deepseek-v4-pro'],
    imageModels: const [],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    audioModels: const [],
    videoModels: const [],
    id: 'doubao',
    name: 'Doubao',
    builtin: true,
    type: 'doubao',
    enabled: false,
    apiKey: '',
    baseUrl: 'https://ark.cn-beijing.volces.com/api/v3',
    models: [
      'doubao-seed-2-0-pro-260215',
      'doubao-seed-2-0-lite-260215',
      'deepseek-v3-2-251201',
    ],
    imageModels: imageModelsForProvider('doubao'),
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    audioModels: const [],
    videoModels: const [],
    id: 'moonshot',
    name: 'Moonshot',
    builtin: true,
    type: 'moonshot',
    enabled: false,
    apiKey: '',
    baseUrl: 'https://api.moonshot.cn/v1',
    models: ['kimi-k3', 'kimi-k2.6', 'kimi-k2.5'],
    imageModels: const [],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    audioModels: const [],
    videoModels: const [],
    id: 'zhipu',
    name: 'Zhipu',
    builtin: true,
    type: 'zhipu',
    enabled: false,
    apiKey: '',
    baseUrl: 'https://api.z.ai/api/paas/v4',
    models: [
      'glm-5v-turbo',
      'glm-5.1',
      'glm-5-turbo',
      'glm-5',
      'glm-4.7-flashx',
      'glm-4.7-flash',
      'glm-4.7',
    ],
    imageModels: const [],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    audioModels: const [],
    videoModels: const [],
    id: 'openai',
    name: 'OpenAI',
    builtin: true,
    type: 'openai',
    enabled: false,
    apiKey: '',
    baseUrl: 'https://api.openai.com/v1',
    models: [
      'gpt-5.4',
      'gpt-5.4-mini',
      'gpt-5.4-nano',
      'gpt-5.3-chat-latest',
      'gpt-5.3-codex',
      'gpt-6.3-astra',
    ],
    imageModels: [
      'gpt-image-2.5-flare',
      'gpt-image-2.5-sunburst',
      'gpt-image-2',
    ],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    audioModels: const [],
    videoModels: const [],
    id: 'gemini',
    name: 'Gemini',
    builtin: true,
    type: 'gemini',
    enabled: false,
    apiKey: '',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
    models: [
      'gemini-4-hydrogen',
      'gemini-helium',
      'gemini-4-neon',
      'gemini-4-carbon',
      'gemini-4-argon',
      'gemini-3.1-pro-preview',
      'gemini-3-flash-preview',
      'gemini-3.1-flash-lite-preview',
      'gemini-flash-latest',
      'gemini-2.5-pro',
      'gemini-2.5-flash',
    ],
    imageModels: ['gemini-nano-banana-3', 'gemini-nano-banana-2.1'],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    audioModels: const [],
    videoModels: const [],
    id: 'anthropic',
    name: 'Anthropic',
    builtin: true,
    type: 'anthropic',
    enabled: false,
    apiKey: '',
    baseUrl: 'https://api.anthropic.com',
    models: [
      'claude-sonnet-4-5',
      'claude-sonnet-4-5-20250929',
      'claude-haiku-4-5',
      'claude-haiku-4-6',
      'claude-sonnet-4-6',
      'claude-opus-4-6',
      'claude-opus-4-7',
    ],
    imageModels: const [],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    audioModels: const [],
    videoModels: const [],
    id: 'purefox',
    name: 'PureFox',
    builtin: true,
    type: 'purefox',
    enabled: false,
    apiKey: '',
    baseUrl: aiProviderFixedBaseUrl(AiProviderType.purefox),
    models: const [],
    imageModels: const [],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    audioModels: const [],
    videoModels: const [],
    id: 'purefox_media',
    name: 'PureFox Media',
    builtin: true,
    type: 'purefox_media',
    enabled: false,
    apiKey: '',
    baseUrl: aiProviderFixedBaseUrl(AiProviderType.purefox_media),
    models: const [],
    imageModels: const [],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
  AiProvider(
    musicModels: const [],
    asrModels: const [],
    audioModels: const [],
    videoModels: const [],
    id: 'xai',
    name: 'xAI',
    builtin: true,
    type: 'xai',
    enabled: false,
    apiKey: '',
    baseUrl: 'https://api.x.ai/v1',
    models: [
      'grok-4.20-0309-reasoning',
      'grok-4.20-0309-non-reasoning',
      'grok-4.20-multi-agent-0309',
    ],
    imageModels: ['grok-2-image-1212'],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 512,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: _builtinEpoch,
    deletedAt: notDeletedSentinel,
  ),
];

final _builtinEpoch = DateTime(2024, 1, 1);

List<AiProvider> aiProviderDefaultBuiltins() {
  return aiProviderBuiltinDefaults
      .map((provider) => provider.copyWith())
      .toList();
}

String? aiProviderBuiltinDefaultBaseUrl(String id) {
  final match = aiProviderBuiltinById(id);
  return match?.baseUrl;
}

AiProvider? aiProviderBuiltinById(String id) {
  for (final provider in aiProviderBuiltinDefaults) {
    if (provider.id == id) return provider;
  }
  return null;
}

// ==================== Extension 方法 ====================

extension AiProviderX on AiProvider {
  /// 空 config 使用默认：不发送温度。
  AiProviderConfig get providerConfig => config ?? const AiProviderConfig();

  GatewayChatProtocol? gatewayChatProtocol(String model) {
    if (typeConfig.usesNewApi || type == AiProviderType.apibar.name) {
      return GatewayChatProtocol.forModel(model);
    }
    if (type == AiProviderType.tokendance.name) {
      return tokenDanceModel(this, model)?.chatProtocol ??
          GatewayChatProtocol.forModel(model);
    }
    if (type == AiProviderType.modelgo.name) {
      return modelGoChatProtocol(this, model);
    }
    return null;
  }

  bool get isTypeSupported => aiProviderTypeConfigs.containsKey(type);

  AiProviderType get typeEnum =>
      AiProviderType.values.asNameMap()[type] ??
      (throw UnsupportedError('Unsupported AI provider type: $type'));

  bool get hasProxy => proxyUrl.trim().isNotEmpty;

  http.Client? createProxyClient() {
    final url = proxyUrl.trim();
    if (url.isEmpty) return null;

    final httpClient = HttpClient();
    configureHttpClientProxy(
      httpClient,
      Uri.parse(url),
      username: proxyUsername.trim(),
      password: proxyPassword.trim(),
    );
    return IOClient(httpClient);
  }

  AiProviderTypeConfig get typeConfig =>
      aiProviderTypeConfigs[type] ??
      (throw UnsupportedError('Unsupported AI provider type: $type'));

  bool get isPluginProvider => type.startsWith('plugin:');
  String? get pluginId => isPluginProvider ? type.substring(7) : null;

  String get displayName => name;

  bool get isBuiltin => builtin;

  bool get canDelete => true;

  bool get isComfy => type == AiProviderType.comfyui.name;
  bool get isCodex => type == AiProviderType.codex.name;

  bool get isPlatformSupported =>
      !isCodex || CodexCredentials.supportedPlatform;

  /// 本机认证在每次请求前读取；配置校验只检查平台与必填设置。
  bool get hasCredentialConfiguration =>
      isComfy ||
      isPluginProvider ||
      (isCodex ? CodexCredentials.supportedPlatform : hasApiKey);

  bool get hasApiKey => apiKey.trim().isNotEmpty;

  bool get hasBaseUrl => isPluginProvider || effectiveBaseUrl.trim().isNotEmpty;

  bool get hasModels =>
      availableModels.isNotEmpty ||
      availableImageModels.isNotEmpty ||
      availableVideoModels.isNotEmpty ||
      availableAudioModels.isNotEmpty ||
      availableMusicModels.isNotEmpty ||
      availableAsrModels.isNotEmpty;

  String? get enableValidationMessage {
    if (!isTypeSupported) {
      return tr(LocaleKeys.providerTypeUnsupported, namedArgs: {'type': type});
    }
    if (!isPlatformSupported) {
      return tr(LocaleKeys.settingsCodexDesktopOnly);
    }
    if (!hasCredentialConfiguration) return '请先填写 API Key，再启用提供商。';
    if (!hasBaseUrl) return '请先填写 Base URL，再启用提供商。';
    if (!hasModels) return '请先至少添加一个模型，再启用提供商。';
    return null;
  }

  String get effectiveBaseUrl => isPluginProvider
      ? baseUrl
      : hasFixedBaseUrl
      ? fixedBaseUrl
      : type == AiProviderType.qwen.name
      ? qwenBaseUrl(baseUrl)
      : type == AiProviderType.minimax.name && baseUrl.trim().isEmpty
      ? 'https://api.minimax.cn'
      : baseUrl;

  bool get hasFixedBaseUrl => !isPluginProvider && typeConfig.fixedBaseUrl;

  String get effectiveImageBaseUrl =>
      type == 'token91' ? 'https://api-no.91token.com/v1' : effectiveBaseUrl;

  String get fixedBaseUrl {
    final type = typeEnum;
    final normalizedUrl = baseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    if (aiProviderAlternateBaseUrls(type).contains(normalizedUrl)) {
      return normalizedUrl;
    }
    return aiProviderFixedBaseUrl(type);
  }

  String get effectiveApiKey => apiKey;

  List<String> get availableModels =>
      supportsModelKind(AiModelKind.chat) ? _normalizeModels(models) : const [];

  Set<AiModelKind> get supportedModelKinds => {
    ...?aiProviderTypeConfigFor(type)?.supportedModelKinds,
    if (supportsAsrForProvider(type)) AiModelKind.asr,
  };

  bool supportsModelKind(AiModelKind kind) =>
      supportedModelKinds.contains(kind);

  List<String> get availableImageModels => supportsModelKind(AiModelKind.image)
      ? _normalizeModels(imageModels)
      : const [];

  List<String> get availableAudioModels => supportsModelKind(AiModelKind.audio)
      ? _normalizeModels(
          audioModels,
        ).where((id) => typeConfig.musicProtocol?.lookup(id) == null).toList()
      : const [];

  List<String> get availableMusicModels => supportsModelKind(AiModelKind.music)
      ? _normalizeModels(
          musicModels,
        ).where((id) => typeConfig.musicProtocol!.lookup(id) != null).toList()
      : const [];

  bool hasMusicEndpoint(String id) =>
      typeConfig.musicProtocol?.lookup(id) != MusicModel.happyshrimp ||
      isHappyShrimpWorkspace(Uri.tryParse(effectiveBaseUrl.trim()));

  bool hasAudioGenerationModel(String id) =>
      availableAudioModels.contains(id) || availableMusicModels.contains(id);

  List<String> get availableVideoModels => supportsModelKind(AiModelKind.video)
      ? _normalizeModels(videoModels)
      : const [];

  List<String> get availableAsrModels => supportsModelKind(AiModelKind.asr)
      ? _normalizeModels(asrModels)
      : const [];

  List<String> modelsForKind(AiModelKind kind) {
    if (!supportsModelKind(kind)) return const [];
    return switch (kind) {
      AiModelKind.chat => availableModels,
      AiModelKind.image => availableImageModels,
      AiModelKind.video => availableVideoModels,
      AiModelKind.audio => availableAudioModels,
      AiModelKind.music => availableMusicModels,
      AiModelKind.asr => availableAsrModels,
    };
  }

  bool supportsModel(String? model, {AiModelKind kind = AiModelKind.chat}) {
    final normalized = model?.trim();
    final available = modelsForKind(kind);
    return normalized != null && available.contains(normalized);
  }

  bool get isValid =>
      isTypeSupported &&
      enabled &&
      hasCredentialConfiguration &&
      hasBaseUrl &&
      hasModels;
}

List<String> _normalizeModels(List<String> input) {
  return input
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toSet()
      .toList();
}

// ==================== 表单字段枚举 ====================

enum AiProviderFormField<T> implements FieldSchema {
  name<String>(validators: [RequiredValidator<String>(message: '请输入提供商名称')]),
  type<String>(validators: [RequiredValidator<String>()]),
  enabled<bool>(),
  apiKey<String>(
    validators: [RequiredValidator<String>(message: '请输入 API Key')],
  ),
  baseUrl<String>(
    validators: [RequiredValidator<String>(message: '请输入 Base URL')],
  ),
  models<String>(validators: [RequiredValidator<String>(message: '请至少添加一个模型')]),
  temperature<double>(),

  maxTurns<int>(),
  reasoningEffort<String?>(),
  proxyUrl<String>(),
  proxyUsername<String>(),
  proxyPassword<String>();

  const AiProviderFormField({this.validators});

  @override
  final List<Validator<dynamic>>? validators;
}

// ==================== AiModelOption ====================

typedef AiProviderSummary = ({
  String id,
  String displayName,
  String type,
  bool enabled,
  bool configured,
});

/// 一个来源下单种用途的只读目录。选择器只接收展示字段，凭据留给执行端。
final class AiModelDirectory {
  AiModelDirectory({
    required this.kind,
    required Iterable<AiProviderSummary> providers,
    required Iterable<AiModelOption> options,
    this.defaultOptionId,
    this.defaultChatReasoningEffort,
  }) : providers = List.unmodifiable(providers),
       options = List.unmodifiable(options);

  final AiModelKind kind;
  final List<AiProviderSummary> providers;
  final List<AiModelOption> options;

  /// 用户配置的默认项。未设置时保留 null，自动选中的首项不写回设置。
  final String? defaultOptionId;
  final String? defaultChatReasoningEffort;

  late final AiModelOption? resolvedOption = switch (kind) {
    AiModelKind.chat || AiModelKind.image => resolveSelectableModelOption(
      options: options,
      preferredOptionId: defaultOptionId,
    ),
    AiModelKind.video ||
    AiModelKind.audio ||
    AiModelKind.music ||
    AiModelKind.asr => null,
  };

  String? reasoningEffortFor(
    AiModelOption? option, {
    String? persistedEffort,
  }) => reasoningEffortForOption(
    option,
    persistedEffort ??
        (option?.id == defaultOptionId ? defaultChatReasoningEffort : null),
  );

  factory AiModelDirectory.fromSettings(
    AiSettings settings,
    AiModelKind kind,
  ) => AiModelDirectory(
    kind: kind,
    defaultOptionId: settings.defaultOptionIdForKind(kind),
    defaultChatReasoningEffort: kind == AiModelKind.chat
        ? settings.defaultChatReasoningEffort
        : null,
    providers: [
      for (final provider in settings.providers)
        if (provider.supportsModelKind(kind))
          (
            id: provider.id,
            displayName: provider.displayName,
            type: provider.type,
            enabled: provider.enabled,
            configured:
                provider.hasCredentialConfiguration && provider.hasBaseUrl,
          ),
    ],
    options: settings.availableModelOptionsForKind(kind),
  );
}

/// 按偏好解析可用模型。
AiModelOption? resolveSelectableModelOption({
  required List<AiModelOption> options,
  String? preferredOptionId,
}) {
  if (options.isEmpty) {
    return null;
  }
  if (preferredOptionId != null) {
    for (final option in options) {
      if (option.id == preferredOptionId) {
        return option;
      }
    }
  }
  return options.first;
}

const _unverifiedReasoningEfforts = [
  'none',
  'minimal',
  'low',
  'medium',
  'high',
  'xhigh',
  'max',
];

/// 按 ProviderInitializer 的实际聊天协议校验，不从语音生成能力推断。
bool supportsNativeAudioInput(AiProvider config, String model) {
  if (!config.isTypeSupported) {
    return false;
  }
  final protocol = switch (config.gatewayChatProtocol(model)) {
    GatewayChatProtocol.gemini => NativeAudioProtocol.gemini,
    GatewayChatProtocol.responses => NativeAudioProtocol.responses,
    GatewayChatProtocol.anthropic || GatewayChatProtocol.openai => null,
    null => switch (config.typeEnum) {
      AiProviderType.gemini => NativeAudioProtocol.gemini,
      AiProviderType.openai ||
      AiProviderType.codex => NativeAudioProtocol.responses,
      _ => null,
    },
  };
  return protocol != null && lookupCatalogAudioInput(model, protocol: protocol);
}

class AiModelOption {
  bool get supportsImageInput => lookupCatalogImageInput(model);
  final String providerId;
  final String providerDisplayName;

  /// 渠道类型（如 `api88`、`deepseek`），品牌 logo 按它查找。
  /// 自定义渠道的 [providerId] 是实例 id（`prv…`），和类型不是同一个值。
  final String? providerType;
  final String model;
  final String? modelDisplayName;
  final AiModelKind kind;
  final bool isDefault;

  /// 目录声明的 reasoning effort 级别（按强度升序）。
  final List<String>? catalogReasoningEfforts;
  final bool _offerUnverifiedReasoningEfforts;

  const AiModelOption({
    required this.providerId,
    required this.providerDisplayName,
    this.providerType,
    required this.model,
    required this.kind,
    this.modelDisplayName,
    this.isDefault = false,
    List<String>? reasoningEfforts,
    this._offerUnverifiedReasoningEfforts = false,
  }) : catalogReasoningEfforts = reasoningEfforts;

  String get id => '$providerId::$model';

  /// 未知型号允许用户尝试各档位。
  List<String>? get reasoningEfforts => _offerUnverifiedReasoningEfforts
      ? _unverifiedReasoningEfforts
      : catalogReasoningEfforts;

  /// 未知型号默认使用 `none`，让请求省略推理档位。
  String? get defaultReasoningEffort => _offerUnverifiedReasoningEfforts
      ? 'none'
      : defaultReasoningEffortFor(catalogReasoningEfforts);

  /// 有配置的模型展示名时使用展示名，
  /// 否则沿用模型 id。
  String get displayModelName {
    final displayName = modelDisplayName?.trim();
    return displayName != null && displayName.isNotEmpty ? displayName : model;
  }
}

/// 推理模型的默认 effort：优先 `medium`，否则取列表中点，否则 null（非推理模型）。
/// model card 只给出支持的级别列表，没有显式默认值，这里按经验取中档。
String? defaultReasoningEffortFor(List<String>? efforts) {
  if (efforts == null || efforts.isEmpty) return null;
  if (efforts.contains('medium')) return 'medium';
  return efforts[efforts.length ~/ 2];
}

/// 从持久化 effort + 模型 capability 解析会话应使用的 reasoning effort。
///
/// [persistedEffort] 来自 `ai_chat_sessions.metadata.reasoning_effort`；
/// 缺失时，全局聊天默认模型优先使用其预设 effort；无效时回落到
/// 模型选项的默认档位。
String? resolveSessionReasoningEffort({
  required String? providerId,
  required String? model,
  String? persistedEffort,
  required AiSettings settings,
}) {
  if (providerId == null || model == null) {
    return null;
  }
  final option = settings.findModelOptionById(
    kind: AiModelKind.chat,
    optionId: '$providerId::$model',
  );
  final selectedEffort =
      persistedEffort ??
      (option?.id == settings.defaultChatModelId
          ? settings.defaultChatReasoningEffort
          : null);
  return reasoningEffortForOption(option, selectedEffort);
}

/// 用户为 [option] 选择的 effort；[selectedEffort] 缺失或对该模型无效时
/// 回落到默认档位，非推理模型返回 null。
String? reasoningEffortForOption(
  AiModelOption? option,
  String? selectedEffort,
) {
  final efforts = option?.reasoningEfforts;
  if (efforts == null || efforts.isEmpty) {
    return null;
  }
  if (selectedEffort != null && efforts.contains(selectedEffort)) {
    return selectedEffort;
  }
  return option?.defaultReasoningEffort;
}

// ==================== AiSettings ====================

class AiSettings {
  final List<AiProvider> providers;
  final String? defaultChatModelId;
  final String? defaultChatReasoningEffort;
  final String? defaultImageModelId;

  /// 插件模型名的显示语言，仅运行时使用，不持久化。
  final Locale? modelNameLocale;

  const AiSettings({
    this.providers = const [],
    this.defaultChatModelId,
    this.defaultChatReasoningEffort,
    this.defaultImageModelId,
    this.modelNameLocale,
  });

  factory AiSettings.defaults() {
    return AiSettings(providers: mergeWithRequiredProviders(const []));
  }

  List<AiProvider> get allConfigs => providers;

  AiProvider? findConfigById(String id) {
    for (final provider in providers) {
      if (provider.id == id) return provider;
    }
    return null;
  }

  factory AiSettings.fromJson(Map<String, dynamic> json) {
    return AiSettings(
      defaultChatModelId: json['defaultChatModelId'] as String?,
      defaultChatReasoningEffort: json['defaultChatReasoningEffort'] as String?,
      defaultImageModelId: json['defaultImageModelId'] as String?,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    if (defaultChatModelId != null) 'defaultChatModelId': defaultChatModelId,
    if (defaultChatReasoningEffort != null)
      'defaultChatReasoningEffort': defaultChatReasoningEffort,
    if (defaultImageModelId != null) 'defaultImageModelId': defaultImageModelId,
  };

  AiSettings copyWith({
    List<AiProvider>? providers,
    Object? defaultChatModelId = _sentinel,
    Object? defaultChatReasoningEffort = _sentinel,
    Object? defaultImageModelId = _sentinel,
    Locale? modelNameLocale,
  }) {
    return AiSettings(
      modelNameLocale: modelNameLocale ?? this.modelNameLocale,
      providers: providers ?? this.providers,
      defaultChatModelId: defaultChatModelId == _sentinel
          ? this.defaultChatModelId
          : defaultChatModelId as String?,
      defaultChatReasoningEffort: defaultChatReasoningEffort == _sentinel
          ? this.defaultChatReasoningEffort
          : defaultChatReasoningEffort as String?,
      defaultImageModelId: defaultImageModelId == _sentinel
          ? this.defaultImageModelId
          : defaultImageModelId as String?,
    );
  }

  AiSettings updateConfig(AiProvider provider) {
    if (!provider.isTypeSupported && !provider.isPluginProvider) {
      throw UnsupportedError('Unsupported AI provider type: ${provider.type}');
    }
    final previous = findConfigById(provider.id);
    final nextProviders = List<AiProvider>.from(providers);
    final index = nextProviders.indexWhere((item) => item.id == provider.id);
    if (index >= 0) {
      nextProviders[index] = provider;
    } else {
      nextProviders.add(provider);
    }
    final updated = copyWith(
      providers: mergeWithRequiredProviders(nextProviders),
    );
    if (previous == null) {
      return updated;
    }
    // 只清理本次编辑明确移除的模型，不根据登录态、凭据或启用状态清理偏好。
    final removedModels = {
      AiModelKind.chat: _normalizeModels(
        previous.models,
      ).toSet().difference(_normalizeModels(provider.models).toSet()),
      AiModelKind.image: _normalizeModels(
        previous.imageModels,
      ).toSet().difference(_normalizeModels(provider.imageModels).toSet()),
      AiModelKind.asr: previous.availableAsrModels.toSet().difference(
        provider.availableAsrModels.toSet(),
      ),
    };
    return updated._clearDefaultSelectionsWhere((kind, optionId) {
      final prefix = '${provider.id}::';
      return optionId.startsWith(prefix) &&
          removedModels[kind]!.contains(optionId.substring(prefix.length));
    });
  }

  AiSettings addCustomConfig(AiProvider provider) {
    return updateConfig(
      provider.copyWith(
        builtin: false,
        models: provider.isCodex && provider.models.isEmpty
            ? codexPresetModels
            : provider.models,
        imageModels: provider.isCodex && provider.imageModels.isEmpty
            ? codexPresetImageModels
            : provider.imageModels.isEmpty
            ? imageModelsForProvider(provider.type)
            : provider.imageModels,
      ),
    );
  }

  AiSettings removeConfig(String id) {
    final provider = findConfigById(id);
    if (provider == null || !provider.canDelete) {
      return this;
    }
    return copyWith(
      providers: providers.where((item) => item.id != id).toList(),
    )._clearDefaultSelectionsWhere(
      (_, optionId) => optionId.startsWith('$id::'),
    );
  }

  AiProvider? findConfigForSelection({
    required String providerId,
    required String? model,
    AiModelKind kind = AiModelKind.chat,
  }) {
    final config = findConfigById(providerId);
    if (config == null || !config.isValid) return null;
    if (!config.supportsModel(model, kind: kind)) return null;
    return config;
  }

  List<AiModelOption> get availableModelOptions =>
      availableModelOptionsForKind(AiModelKind.chat);

  List<AiModelOption> availableModelOptionsForKind(AiModelKind kind) {
    final options = <AiModelOption>[];
    final selectedDefaultId = defaultOptionIdForKind(kind);
    for (final config in providers) {
      if (!config.isTypeSupported || !config.enabled) {
        continue;
      }
      if (!config.isValid) continue;
      for (final model in config.modelsForKind(kind)) {
        final pluginModel = config.isPluginProvider
            ? pluginProviderModels.find(config, kind, model)
            : null;
        if (config.isPluginProvider && pluginModel == null) {
          continue;
        }
        final catalogEfforts = config.isPluginProvider
            ? null
            : normalizeReasoningEfforts(lookupCatalogReasoningEfforts(model));
        final offerUnverifiedEfforts =
            kind == AiModelKind.chat &&
            !config.isPluginProvider &&
            catalogEfforts == null &&
            hasUnknownCatalogReasoningEfforts(model);
        options.add(
          AiModelOption(
            providerId: config.id,
            providerDisplayName: config.displayName,
            providerType: config.type,
            model: model,
            modelDisplayName: pluginModel?.name?.resolve(
              modelNameLocale ?? const Locale('zh', 'CN'),
            ),
            kind: kind,
            isDefault: '${config.id}::$model' == selectedDefaultId,
            reasoningEfforts: catalogEfforts == null
                ? null
                : List.unmodifiable(catalogEfforts),
            offerUnverifiedReasoningEfforts: offerUnverifiedEfforts,
          ),
        );
      }
    }
    return options;
  }

  AiModelOption? findModelOptionById({
    required AiModelKind kind,
    required String? optionId,
  }) {
    if (optionId == null || optionId.trim().isEmpty) return null;
    for (final option in availableModelOptionsForKind(kind)) {
      if (option.id == optionId) return option;
    }
    return null;
  }

  String? defaultOptionIdForKind(AiModelKind kind) => switch (kind) {
    AiModelKind.chat => defaultChatModelId,
    AiModelKind.image => defaultImageModelId,
    AiModelKind.video ||
    AiModelKind.audio ||
    AiModelKind.music ||
    AiModelKind.asr => null,
  };

  AiSettings setDefaultOptionId(AiModelKind kind, String? optionId) {
    _validateDefaultSelection(kind, optionId);
    return switch (kind) {
      AiModelKind.chat => copyWith(
        defaultChatModelId: optionId,
        defaultChatReasoningEffort: optionId == null
            ? null
            : reasoningEffortForOption(
                findModelOptionById(kind: AiModelKind.chat, optionId: optionId),
                optionId == defaultChatModelId
                    ? defaultChatReasoningEffort
                    : null,
              ),
      ),
      AiModelKind.image => copyWith(defaultImageModelId: optionId),
      AiModelKind.video ||
      AiModelKind.audio ||
      AiModelKind.music ||
      AiModelKind.asr => throw UnsupportedError(
        '${kind.name} requests choose their model explicitly',
      ),
    };
  }

  void _validateDefaultSelection(AiModelKind kind, String? optionId) {
    if (optionId == null) {
      return;
    }
    if (findModelOptionById(kind: kind, optionId: optionId) == null) {
      throw ArgumentError.value(optionId, 'optionId', 'Model is unavailable');
    }
  }

  AiSettings _clearDefaultSelectionsWhere(
    bool Function(AiModelKind kind, String optionId) removed,
  ) {
    String? keep(AiModelKind kind, String? optionId) =>
        optionId != null && removed(kind, optionId) ? null : optionId;
    final chatId = keep(AiModelKind.chat, defaultChatModelId);
    return copyWith(
      defaultChatModelId: chatId,
      defaultChatReasoningEffort: chatId == defaultChatModelId
          ? defaultChatReasoningEffort
          : null,
      defaultImageModelId: keep(AiModelKind.image, defaultImageModelId),
    );
  }

  static List<AiProvider> mergeWithRequiredProviders(List<AiProvider> input) {
    final byId = <String, AiProvider>{};
    for (final provider in aiProviderBuiltinDefaults) {
      if (!provider.canDelete) {
        byId[provider.id] = provider;
      }
    }
    for (final provider in input) {
      byId[provider.id] = provider;
    }
    // Sort the DeepSeek preset by name with the remaining providers.
    final fixedOrder = <AiProvider>[
      for (final provider in aiProviderBuiltinDefaults)
        if (provider.id != 'deepseek' && byId.containsKey(provider.id))
          byId[provider.id]!,
    ];
    final fixedIds = fixedOrder.map((provider) => provider.id).toSet();
    final remaining =
        byId.values
            .where((provider) => !fixedIds.contains(provider.id))
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    return [...fixedOrder, ...remaining];
  }
}

const _sentinel = Object();
