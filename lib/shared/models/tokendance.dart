// 职责: 按 TokenDance 模型目录声明选择聊天、图片和视频协议。
// 关联文件:
//   lib/shared/models/ai_provider.dart
//   lib/shared/services/ai/tokendance.dart
//   lib/shared/services/ai/video/tokendance.dart
//   lib/shared/models/image/channels.dart
import '../services/ai/media_catalog_cache.dart';
import 'ai_provider.dart';
import 'gateway_chat_protocol.dart';
import 'video/request.dart';

// TokenDance 按完整 App URL 归因，包括路径和末尾斜杠。仅用于模型请求。
Map<String, String>? tokenDanceAppHeaders(String providerType) =>
    providerType == 'tokendance'
    ? const {
        'X-App-URL': 'https://tokendance.space/apps/01MAYY79E73V1CXCD20Y1J8QVJ',
      }
    : null;

final _catalogs =
    <String, ({String connection, Map<String, TokenDanceModel> models})>{};

void registerTokenDanceCatalog(
  AiProvider provider,
  Map<String, TokenDanceModel> models, {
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

void clearTokenDanceCatalog(String id) {
  _catalogs.remove(id);
}

TokenDanceModel? tokenDanceModel(AiProvider provider, String id) {
  final entry = _catalogs[provider.id];
  if (entry == null ||
      entry.connection != MediaCatalogCache.configurationFor(provider)) {
    return null;
  }
  return entry.models[id.trim()];
}

enum TokenDanceImageApi { openai, ark, gemini, hunyuan, kling, kling_long }

TokenDanceImageApi? tokenDanceImageApi(String? id, TokenDanceModel? model) {
  if (model != null) {
    return model.imageApi;
  }
  // 手动填写型号或恢复旧任务时可能没有本地目录。
  return switch (id?.trim()) {
    'hy-image-v3.5-preview' => TokenDanceImageApi.hunyuan,
    'kling-image-4.0' => TokenDanceImageApi.kling,
    'kling-image-4.0-long-image' => TokenDanceImageApi.kling_long,
    final String name when name.startsWith('gemini-') =>
      TokenDanceImageApi.gemini,
    _ => null,
  };
}

TokenDanceImageApi? tokenDanceChannelImageApi(String? providerId, String? id) =>
    tokenDanceImageApi(id, _catalogs[providerId]?.models[id?.trim()]);

// 各接口互不兼容，目录分类、素材传输和任务提交都使用同一份协议映射。
const _videoRoutes = {
  'seedance:generations': 'ark',
  'wan3:video-synthesis': 'wan3',
  'happywan:video-synthesis': 'happywan',
  'happyhorse:video-synthesis': 'happyhorse',
  'minimax:video_generation_v2': 'minimax',
  'pixverse:video': 'pixverse',
  'kling:text2video': 'kling/v1/text2video',
  'kling:image2video': 'kling/v1/image2video',
  'kling:omni-video': 'kling/v1/omni-video',
  'kling:text2video-v2': 'kling/v2/text2video',
  'kling:image2video-v2': 'kling/v2/image2video',
  'kling:omni-video-v2': 'kling/v2/omni-video',
  'kling:text2video-v3': 'kling/v3/text2video',
  'kling:image2video-v3': 'kling/v3/image2video',
};

String? tokenDanceVideoRoute(AiProvider provider, String id, VideoMode? mode) {
  final declaration = tokenDanceModel(provider, id);
  final op = switch (mode) {
    VideoMode.text => 'text2video',
    VideoMode.first_frame || VideoMode.first_last_frame => 'image2video',
    _ => 'omni-video',
  };
  if (declaration != null) {
    String? omni;
    for (final protocol in declaration.protocols) {
      final route = _videoRoutes[protocol];
      if (route == null) {
        continue;
      }
      if (mode == null ||
          !route.startsWith('kling/') ||
          route.endsWith('/$op')) {
        return route;
      }
      if (route.endsWith('/omni-video')) {
        omni = route;
      }
    }
    return omni;
  }
  // 手动填写型号时，只推断已知系列。
  if (id.startsWith('seedance-') || id == 'magi-2') {
    return 'ark';
  }
  for (final family in ['wan3', 'happywan', 'happyhorse', 'pixverse']) {
    if (id.startsWith(family)) {
      return family;
    }
  }
  return switch (id) {
    'minimax-h3' || 'minimax-h3-max' => 'minimax',
    'kling-3.0-omni' => 'kling/v1/omni-video',
    'kling-3.0' || 'kling-3.0-turbo' => 'kling/v1/$op',
    'kling-4.0' || 'kling-4.0-flash' => 'kling/v2/$op',
    'kling-4.5-preview' => 'kling/v3/$op',
    _ => null,
  };
}

class TokenDanceModel {
  TokenDanceModel.fromJson(Map row)
    : id = (row['id'] as String).trim(),
      protocols = (row['supported_protocols'] as List? ?? const [])
          .cast<String>()
          .toSet(),
      outputs = (row['output_modalities'] as List?)?.cast<String>().toSet();

  final String id;
  final Set<String> protocols;
  final Set<String>? outputs;

  Map<String, dynamic> toJson() => {
    'id': id,
    'supported_protocols': protocols.toList(),
    'output_modalities': ?outputs?.toList(),
  };

  // GenerateContent 同时用于对话和 Nano Banana，公开目录可能省略输出模态。
  bool get geminiImage =>
      protocols.contains('gemini:generate-content') &&
      (outputs?.contains('image') ??
          (id.contains('-image') || id.contains('nano-banana')));

  GatewayChatProtocol? get chatProtocol {
    if (geminiImage ||
        id.startsWith('mimo-v2.5-tts') ||
        (outputs != null && !outputs!.contains('text'))) {
      return null;
    }
    return GatewayChatProtocol.select(id, {
      if (protocols.contains('openai:chat-completions'))
        GatewayChatProtocol.openai,
      if (protocols.contains('openai:responses')) GatewayChatProtocol.responses,
      if (protocols.contains('anthropic:messages'))
        GatewayChatProtocol.anthropic,
      if (protocols.contains('gemini:generate-content'))
        GatewayChatProtocol.gemini,
    });
  }

  TokenDanceImageApi? get imageApi {
    if (geminiImage) {
      return TokenDanceImageApi.gemini;
    }
    if (protocols.contains('openai:image-generations')) {
      return TokenDanceImageApi.openai;
    }
    if (protocols.contains('ark:image-generations')) {
      return TokenDanceImageApi.ark;
    }
    if (protocols.contains('tencent:hy-image-generations')) {
      return TokenDanceImageApi.hunyuan;
    }
    if (protocols.contains('kling:long-image-generation')) {
      return TokenDanceImageApi.kling_long;
    }
    if (protocols.contains('kling:image-generation')) {
      return TokenDanceImageApi.kling;
    }
    return null;
  }

  bool get video => protocols.any(_videoRoutes.containsKey);

  bool supports(AiModelKind kind) => switch (kind) {
    AiModelKind.chat => chatProtocol != null,
    AiModelKind.image => imageApi != null,
    AiModelKind.video => video,
    _ => false,
  };
}
