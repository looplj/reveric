// 职责: 用 ModelGo 公开目录补全密钥可用型号的协议，缓存聊天、图片和视频请求路由。
// 关联文件:
//   lib/shared/models/modelgo.dart
//   lib/shared/services/ai/media_catalog_cache.dart
//   lib/shared/widgets/settings/provider_config_panel.dart
//   lib/shared/services/ai/video/modelgo.dart
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../logger/app_logger.dart';
import '../../models/ai_provider.dart';
import '../../models/gateway_chat_protocol.dart';
import '../../models/modelgo.dart';
import 'media_catalog_cache.dart';

final _log = AppLogger.forModule('ModelGoModels');
const _catalog = 'https://modelgo-web-api.modelgo.ai/api/v1/catalog/models';
const _chatRoutes = 'modelgo_chat_routes';
const _videoRoutes = 'modelgo_video_routes';
const _geminiImages = 'modelgo_gemini_images';

Future<void> restoreModelGoChatRoutes(
  Iterable<AiProvider> providers,
  MediaCatalogCache cache,
) async {
  for (final provider in providers.where((p) => p.type == 'modelgo')) {
    await cache.read(provider, _chatRoutes, (rows) {
      registerModelGoChatRoutes(provider, {
        for (final row in rows.cast<Map>())
          row['id'] as String: GatewayChatProtocol.values.byName(
            row['protocol'] as String,
          ),
      }, restoring: true);
    });
  }
}

Future<void> restoreModelGoImageRoutes(
  Iterable<AiProvider> providers,
  MediaCatalogCache cache,
) async {
  for (final provider in providers.where((p) => p.type == 'modelgo')) {
    await cache.read(provider, _geminiImages, (ids) {
      registerModelGoGeminiImages(
        provider,
        ids.cast<String>().toSet(),
        restoring: true,
      );
    });
  }
}

// 只向公开站点请求完整目录，不附带 API Key 或用户的型号列表。
Future<Map<String, ModelGoModel>> _publicModels(
  http.Client client,
  Set<String> missing,
) async {
  final result = <String, ModelGoModel>{};
  final cursors = <String>{};
  String? cursor;
  do {
    final uri = Uri.parse(
      _catalog,
    ).replace(queryParameters: {'page_size': '100', 'cursor': ?cursor});
    final response = await client.get(uri).timeout(const Duration(seconds: 30));
    final body = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (_log.isDebugEnabled) {
      _log.debug('GET $uri status=${response.statusCode} body=$body');
    }
    if (response.statusCode != 200) {
      throw http.ClientException(
        'ModelGo catalog HTTP ${response.statusCode}',
        uri,
      );
    }
    final page = jsonDecode(body) as Map;
    if (page['code'] != 0) {
      throw FormatException('ModelGo catalog error ${page['code']}');
    }
    final data = page['data'] as Map;
    for (final item in (data['items'] as List).whereType<Map>()) {
      final id = item['model_id'];
      if (id is String && missing.contains(id)) {
        result[id] = ModelGoModel.fromJson(id, item);
      }
    }
    if (data['has_more'] != true || result.length == missing.length) {
      break;
    }
    cursor = data['next_cursor'] as String?;
    if (cursor == null || cursor.isEmpty || !cursors.add(cursor)) {
      throw const FormatException('Invalid ModelGo catalog cursor');
    }
  } while (true);
  return result;
}

Future<List<String>> modelGoModelIds(
  AiProvider provider,
  List<dynamic> data,
  AiModelKind kind,
  http.Client client,
  MediaCatalogCache? cache,
) async {
  final accessible = <String>{};
  final declared = <String, ModelGoModel>{};
  for (final row in data.cast<Map>()) {
    final id = (row['id'] as String).trim();
    if (id.isEmpty) {
      continue;
    }
    accessible.add(id);
    if (row['protocols'] is List) {
      final model = ModelGoModel.fromJson(id, row);
      declared[id] = model;
    }
  }
  final missing = accessible.difference(declared.keys.toSet());
  if (missing.isNotEmpty) {
    declared.addAll(await _publicModels(client, missing));
  }
  final models = declared.values
      .where((model) => model.supports(kind))
      .toList();
  if (kind == AiModelKind.chat) {
    final routes = {for (final model in models) model.id: model.chatProtocol!};
    registerModelGoChatRoutes(provider, routes);
    await cache?.write(provider, _chatRoutes, [
      for (final entry in routes.entries)
        {'id': entry.key, 'protocol': entry.value.name},
    ]);
  }
  if (kind == AiModelKind.image) {
    final ids = {
      for (final model in models)
        if (model.geminiImage) model.id,
    };
    registerModelGoGeminiImages(provider, ids);
    await cache?.write(provider, _geminiImages, ids.toList());
  }
  if (kind == AiModelKind.video) {
    await cache?.write(provider, _videoRoutes, [
      for (final model in models)
        {'id': model.id, 'protocol': model.videoProtocol!.name},
    ]);
  }
  return models.map((model) => model.id).toList();
}

Future<ModelGoVideoProtocol?> modelGoVideoProtocol(
  AiProvider provider,
  String id,
  http.Client client,
  MediaCatalogCache cache,
) async {
  final saved = await cache.read(provider, _videoRoutes, (rows) {
    for (final row in rows.cast<Map>()) {
      if (row['id'] == id) {
        return ModelGoVideoProtocol.values.byName(row['protocol'] as String);
      }
    }
    return null;
  });
  if (saved != null) {
    return saved;
  }
  final models = await _publicModels(client, {id});
  return models[id]?.videoProtocol;
}
