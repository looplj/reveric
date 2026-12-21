// 职责: 按 ModelGo 声明的接口协议分类模型，不用本地能力表限制型号。
// 关联文件:
//   lib/shared/models/ai_provider.dart
//   lib/shared/services/ai/modelgo.dart
//   lib/shared/services/ai/video/modelgo.dart
import '../services/ai/media_catalog_cache.dart';
import 'ai_provider.dart';
import 'gateway_chat_protocol.dart';

// https://modelgo-web-api.modelgo.ai/api/v1/catalog/public-protocols
enum ModelGoVideoProtocol {
  modelgo_videos,
  content_generation,
  openai_video,
  dashscope_video_synthesis,
}

// 只保留每个实例最近一次获取的 Gemini 图片路由，换密钥后不可沿用。
final _geminiImageRoutes = <String, ({String connection, Set<String> ids})>{};

void registerModelGoGeminiImages(
  AiProvider provider,
  Set<String> ids, {
  bool restoring = false,
}) {
  final connection = MediaCatalogCache.configurationFor(provider);
  if (restoring && _geminiImageRoutes[provider.id]?.connection == connection) {
    return;
  }
  _geminiImageRoutes[provider.id] = (connection: connection, ids: ids);
}

void clearModelGoGeminiImages(String providerId) {
  _geminiImageRoutes.remove(providerId);
}

bool _isModelGoGeminiImageFallback(String modelId) =>
    modelId.trim().toLowerCase().split('/').last.startsWith('gemini-');

bool usesModelGoGeminiImage(AiProvider provider, String modelId) {
  if (provider.type != 'modelgo') {
    return false;
  }
  final trimmed = modelId.trim();
  final entry = _geminiImageRoutes[provider.id];
  if (entry != null &&
      entry.connection == MediaCatalogCache.configurationFor(provider)) {
    return entry.ids.contains(trimmed);
  }
  // 手填型号或换密钥尚未刷新目录时，Gemini 图片型号默认走 Gemini generateContent 网关。
  return _isModelGoGeminiImageFallback(trimmed);
}

bool isModelGoGeminiImageForChannel(String? providerId, String? modelId) {
  if (modelId == null) {
    return false;
  }
  final trimmed = modelId.trim();
  final entry = providerId == null ? null : _geminiImageRoutes[providerId];
  if (entry != null) {
    return entry.ids.contains(trimmed);
  }
  return _isModelGoGeminiImageFallback(trimmed);
}

// 只保留每个实例最近一次获取的聊天路由，换密钥后不可沿用。
final _chatRoutes =
    <String, ({String connection, Map<String, GatewayChatProtocol> routes})>{};

void registerModelGoChatRoutes(
  AiProvider provider,
  Map<String, GatewayChatProtocol> routes, {
  bool restoring = false,
}) {
  final connection = MediaCatalogCache.configurationFor(provider);
  if (restoring && _chatRoutes[provider.id]?.connection == connection) {
    return;
  }
  _chatRoutes[provider.id] = (connection: connection, routes: routes);
}

GatewayChatProtocol modelGoChatProtocol(AiProvider provider, String model) {
  final entry = _chatRoutes[provider.id];
  if (entry != null &&
      entry.connection == MediaCatalogCache.configurationFor(provider)) {
    final protocol = entry.routes[model];
    if (protocol != null) {
      return protocol;
    }
  }
  // 手填型号及尚未刷新目录的旧配置使用网关文本接口。Gemini 原生接口需目录明确声明。
  return GatewayChatProtocol.select(model, const {
    GatewayChatProtocol.openai,
    GatewayChatProtocol.anthropic,
    GatewayChatProtocol.responses,
  })!;
}

class ModelGoModel {
  const ModelGoModel(this.id, this.protocols, this.outputs);
  final Set<String>? outputs;

  factory ModelGoModel.fromJson(String id, Map row) => ModelGoModel(
    id,
    (row['protocols'] as List? ?? const []).whereType<String>().toSet(),
    (row['output_modalities'] as List?)?.whereType<String>().toSet(),
  );

  final String id;
  final Set<String> protocols;

  GatewayChatProtocol? get chatProtocol => GatewayChatProtocol.select(id, {
    if (protocols.contains('anthropic_messages')) GatewayChatProtocol.anthropic,
    if (protocols.contains('openai_responses')) GatewayChatProtocol.responses,
    if (protocols.contains('openai_chat_completions'))
      GatewayChatProtocol.openai,
    // Gemini 生图也会输出说明文字，不能据此把图片模型归入聊天。
    if (protocols.contains('gemini_generate_content_managed') &&
        outputs?.contains('text') == true &&
        !outputs!.contains('image'))
      GatewayChatProtocol.gemini,
  });

  ModelGoVideoProtocol? get videoProtocol => ModelGoVideoProtocol.values
      .where((protocol) => protocols.contains(protocol.name))
      .firstOrNull;

  bool get geminiImage =>
      protocols.contains('gemini_generate_content_managed') &&
      !protocols.contains('openai_images');

  bool supports(AiModelKind kind) {
    final output = kind == AiModelKind.chat ? 'text' : kind.name;
    if (outputs != null && !outputs!.contains(output)) {
      return false;
    }
    return switch (kind) {
      AiModelKind.chat => chatProtocol != null,
      AiModelKind.image => protocols.contains('openai_images') || geminiImage,
      AiModelKind.video => videoProtocol != null,
      AiModelKind.audio => protocols.contains('openai_speech'),
      AiModelKind.asr => false,
    };
  }
}
