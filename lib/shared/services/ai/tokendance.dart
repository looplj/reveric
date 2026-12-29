// 职责: 整份更新和恢复 TokenDance 公开目录，按本次请求的模型用途筛选。
// 关联文件:
//   lib/shared/models/tokendance.dart
//   lib/shared/services/ai/media_catalog_cache.dart
//   lib/shared/widgets/settings/provider_config_panel.dart
import '../../models/ai_provider.dart';
import '../../models/tokendance.dart';
import 'media_catalog_cache.dart';

const _catalog = 'tokendance_models';

Map<String, TokenDanceModel> _parse(List<dynamic> rows) {
  final models = <String, TokenDanceModel>{};
  for (final row in rows.cast<Map>()) {
    final model = TokenDanceModel.fromJson(row);
    if (model.id.isEmpty || models.containsKey(model.id)) {
      throw const FormatException('Invalid TokenDance model ID');
    }
    models[model.id] = model;
  }
  return models;
}

Future<List<String>> tokenDanceModelIds(
  AiProvider provider,
  List<dynamic> rows,
  AiModelKind kind,
  MediaCatalogCache? cache,
) async {
  final models = _parse(rows);
  registerTokenDanceCatalog(provider, models);
  await cache?.write(provider, _catalog, [
    for (final model in models.values) model.toJson(),
  ]);
  return [
    for (final model in models.values)
      if (model.supports(kind)) model.id,
  ];
}

Future<void> restoreTokenDanceCatalogs(
  Iterable<AiProvider> providers,
  MediaCatalogCache cache,
) async {
  for (final provider in providers.where((p) => p.type == 'tokendance')) {
    final models = await cache.read(provider, _catalog, _parse);
    if (models != null) {
      registerTokenDanceCatalog(provider, models, restoring: true);
    }
  }
}
