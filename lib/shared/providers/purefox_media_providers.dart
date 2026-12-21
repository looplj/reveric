// 职责: 启动时根据已保存的供应商配置恢复模型目录与协议。
// 关联文件:
//   lib/shared/services/ai/purefox_media.dart
//   lib/shared/providers/settings_providers.dart
//   lib/main.dart
//   lib/shared/widgets/production/composer.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../models/openrouter_media.dart';
import '../services/ai/media_catalog_cache.dart';
import '../services/ai/modelgo.dart';
import '../services/ai/purefox_media.dart';
import 'settings_providers.dart';

/// 测试可替换的 HTTP 客户端；默认由各供应商配置自行创建并关闭。
final purefoxMediaHttpClientProvider = Provider<http.Client?>((ref) => null);

/// 冷启动后优先恢复供应商目录缓存。PureFox 没有缓存时仍加载线上目录。
///
/// 只读取一次设置而不 watch：配置每次按键都会写回，watch 会把每次编辑变成一次
/// `/v1/models` 请求。之后新增或变更的配置由设置页的「获取模型」刷新。
///
/// 单个供应商的失败在 service 内记录，界面照常可用。
final mediaModelCatalogsProvider = FutureProvider<void>((ref) async {
  final settings = await ref.read(appSettingsProvider.future);
  final cache = MediaCatalogCache(
    ref.read(appSettingsDatabaseProvider).cacheRecordDao,
  );
  final providers = settings.aiSettings.providers;
  await restoreModelGoChatRoutes(providers, cache);
  await restoreOpenRouterMediaModels(providers, cache);
  await restoreModelGoImageRoutes(providers, cache);
  if (!ref.mounted) {
    return;
  }
  await ensurePurefoxMediaModelsRegistered(
    providers,
    httpClient: ref.read(purefoxMediaHttpClientProvider),
    cache: cache,
  );
});
