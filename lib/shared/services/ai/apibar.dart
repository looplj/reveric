// 职责: 获取 APIBar 公开目录，按供应商实例登记图片和视频规格并恢复缓存。
// 关联文件:
//   lib/shared/widgets/settings/provider_config_panel.dart
//   lib/shared/providers/media_model_catalog_providers.dart
//   lib/shared/models/image/channels.dart
//   lib/shared/models/video/channels.dart

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../logger/app_logger.dart';
import '../../models/ai_provider.dart';
import '../../models/image/channels.dart';
import '../../models/video/catalog.dart';
import '../../models/video/channels.dart';
import '../../models/video/request.dart';
import 'media_catalog_cache.dart';

final _log = AppLogger.forModule('ApiBarModels');
final apiBarModelRevision = ValueNotifier(0);

class ApiBarModelsException implements Exception {
  const ApiBarModelsException(this.statusCode);
  final int statusCode;

  @override
  String toString() => 'Failed to fetch APIBar models ($statusCode)';
}

class ApiBarModelCatalog {
  ApiBarModelCatalog.fromRows(List<dynamic> rows) {
    final seen = <String>{};
    for (final row in rows.cast<Map>()) {
      final id = (row['id'] as String).trim();
      if (id.isEmpty || !seen.add(id)) {
        throw const FormatException('Invalid APIBar model ID');
      }
      switch (row['kind']) {
        case 'chat':
          _chat.add(id);
        case 'image':
          final edits = row['image_edits'] as bool? ?? true;
          _images[id] = ImageChannelModel(
            catalogId: recognizeImageModel(id) ?? id,
            includedInPresets: false,
            capabilities: ImageModelCapabilities(
              referenceTransport: ImageReferenceTransport.uploaded,
              maxReferences: edits ? null : 0,
              unlimitedReferences: edits ? null : false,
            ),
          );
        case 'video':
          _videos[id] = _video(id, row);
      }
    }
  }

  final _chat = <String>[];
  final _images = <String, ImageChannelModel>{};
  final _videos = <String, VideoChannelModel>{};

  List<String> idsOfKind(AiModelKind kind) {
    final ids = switch (kind) {
      AiModelKind.chat => _chat,
      AiModelKind.image => _images.keys,
      AiModelKind.video => _videos.keys,
      _ => const <String>[],
    };
    return ids.toList()..sort();
  }

  // 整份解析成功后才替换，避免失败的刷新清空已登记型号。
  void register(String providerId) {
    apiBarImageModels[providerId] = _images;
    apiBarVideoModels[providerId] = _videos;
    apiBarModelRevision.value++;
  }

  static VideoChannelModel _video(String id, Map row) {
    final caps = row['capabilities'] as Map;
    final seconds = caps['seconds'] as Map;
    final min = seconds['min'] as int;
    final max = seconds['max'] as int;
    final resolutions = (caps['resolution'] as List).cast<String>().toSet();
    final ratios = (caps['aspect_ratio'] as List).cast<String>().toSet();
    if (min < 1 ||
        max < min ||
        max > 3600 ||
        resolutions.isEmpty ||
        ratios.isEmpty ||
        resolutions.contains('') ||
        ratios.contains('')) {
      throw const FormatException('Invalid APIBar video options');
    }
    // 同一模型的不同计费版本共用官方素材规格，渠道只决定可用类型和数量。
    final catalogId =
        recognizeVideoModel(id) ??
        recognizeVideoModel((row['name'] as String?)?.replaceAll(' ', '-'));
    final base = videoModelsCatalog[catalogId]?.capabilities;
    final counts = caps['references'] as Map;
    final references = <VideoMediaKind, VideoReferenceLimits>{};
    var total = 0;
    for (final kind in VideoMediaKind.values) {
      final count = counts[kind.name] as int? ?? 0;
      if (count < 0) {
        throw const FormatException('Invalid APIBar reference count');
      }
      if (count == 0) {
        continue;
      }
      final limit = VideoReferenceLimits(maxCount: count);
      references[kind] = base?.references[kind]?.merge(limit) ?? limit;
      total += count;
    }
    return VideoChannelModel(
      catalogId: catalogId ?? id,
      catalogEntry: VideoModelCatalogEntry(
        requestDefaults: VideoRequestDefaults(
          audio: caps['generate_audio'] == true
              ? const ConfigValue(true)
              : null,
        ),
        capabilities: VideoModelCapabilities(
          resolutions: resolutions,
          ratios: ratios,
          durations: {for (var i = min; i <= max; i++) i},
          supportsAdaptiveTextRatio:
              caps['adaptive_requires_reference'] != true,
          maxPromptCharacters: ConfigValue(
            caps['max_prompt_characters'] as int?,
          ),
          maxReferences: caps['max_references'] as int? ?? total,
          references: references,
          modes: [
            VideoMode.text,
            if (references.containsKey(VideoMediaKind.image))
              VideoMode.first_frame,
            if ((references[VideoMediaKind.image]?.maxCount ?? 0) >= 2)
              VideoMode.first_last_frame,
            if (references.isNotEmpty) VideoMode.reference,
          ],
        ),
      ),
    );
  }
}

Future<ApiBarModelCatalog> fetchApiBarModels(
  AiProvider config, {
  http.Client? httpClient,
  MediaCatalogCache? cache,
  bool preferCache = false,
}) async {
  if (!config.hasApiKey) {
    throw const ApiBarModelsException(401);
  }
  if (preferCache && cache != null) {
    final cached = await cache.read(config, 'all', ApiBarModelCatalog.fromRows);
    if (cached != null) {
      if (!apiBarVideoModels.containsKey(config.id)) {
        cached.register(config.id);
      }
      return cached;
    }
  }
  final uri = Uri.parse('${config.effectiveBaseUrl}/models');
  final client = httpClient ?? config.createProxyClient() ?? http.Client();
  try {
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer ${config.effectiveApiKey}';
    final response = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw ApiBarModelsException(response.statusCode);
    }
    final body = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
    final rows = body['data'] as List;
    final catalog = ApiBarModelCatalog.fromRows(rows);
    if (!preferCache || !apiBarVideoModels.containsKey(config.id)) {
      catalog.register(config.id);
      await cache?.write(config, 'all', rows);
    }
    return catalog;
  } finally {
    if (httpClient == null) {
      client.close();
    }
  }
}

Future<void> ensureApiBarModelsRegistered(
  Iterable<AiProvider> providers, {
  http.Client? httpClient,
  required MediaCatalogCache cache,
}) async {
  for (final provider in providers) {
    if (provider.type != 'apibar' ||
        !provider.hasApiKey ||
        (provider.imageModels.isEmpty && provider.videoModels.isEmpty)) {
      continue;
    }
    try {
      await fetchApiBarModels(
        provider,
        httpClient: httpClient,
        cache: cache,
        preferCache: true,
      );
    } catch (error) {
      _log.warning(
        'Cannot restore APIBar catalog for ${provider.id}: ${error.runtimeType}',
      );
    }
  }
}
