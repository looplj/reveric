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
  // 优先使用通用任务接口，只有未提供它的型号才选其他协议。
  content_generation,
  modelgo_videos,
  openai_video,
  dashscope_video_synthesis,
}

// 每个供应商实例只保留一份目录，各类请求从同一份协议声明选择路由。
final _catalogs =
    <String, ({String connection, Map<String, ModelGoModel> models})>{};

void registerModelGoCatalog(
  AiProvider provider,
  Map<String, ModelGoModel> models, {
  bool restoring = false,
}) {
  final connection = MediaCatalogCache.configurationFor(provider);
  if (restoring && _catalogs[provider.id]?.connection == connection) {
    return;
  }
  _catalogs[provider.id] = (
    connection: connection,
    models: Map.unmodifiable(models),
  );
}

void clearModelGoCatalog(String providerId) {
  _catalogs.remove(providerId);
}

Map<String, ModelGoModel>? modelGoCatalog(AiProvider provider) {
  final entry = _catalogs[provider.id];
  if (entry == null ||
      entry.connection != MediaCatalogCache.configurationFor(provider)) {
    return null;
  }
  return entry.models;
}

bool usesModelGoGeminiImage(AiProvider provider, String modelId) =>
    provider.type == 'modelgo' &&
    _geminiImage(modelGoCatalog(provider), modelId);

bool isModelGoGeminiImageForChannel(String? providerId, String? modelId) =>
    modelId != null && _geminiImage(_catalogs[providerId]?.models, modelId);

bool _geminiImage(Map<String, ModelGoModel>? models, String id) {
  final name = id.trim();
  if (models == null) {
    return name.toLowerCase().split('/').last.startsWith('gemini-');
  }
  final model = models[name];
  return model != null &&
      model.geminiImage &&
      model.supports(AiModelKind.image);
}

GatewayChatProtocol modelGoChatProtocol(AiProvider provider, String model) {
  final entry = modelGoCatalog(provider)?[model.trim()];
  if (entry != null && entry.supports(AiModelKind.chat)) {
    return entry.chatProtocol!;
  }
  // 未获取目录的手填型号使用通用文本接口，Gemini 原生接口需目录明确声明。
  return GatewayChatProtocol.select(model, const {
    GatewayChatProtocol.openai,
    GatewayChatProtocol.anthropic,
    GatewayChatProtocol.responses,
  })!;
}

ModelGoVideoProtocol modelGoVideoProtocol(AiProvider provider, String id) =>
    modelGoCatalog(provider)?[id.trim()]?.videoProtocol ??
    ModelGoVideoProtocol.content_generation;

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

  Map<String, dynamic> toJson() => {
    'id': id,
    'protocols': protocols.toList(),
    'output_modalities': ?outputs?.toList(),
  };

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
      AiModelKind.music || AiModelKind.asr => false,
    };
  }
}
