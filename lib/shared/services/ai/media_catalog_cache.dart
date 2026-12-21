// 职责: 按供应商连接和目录种类读写模型目录缓存。
// 关联文件:
//   lib/shared/database/daos/cache_record_dao.dart
//   lib/shared/models/openrouter_media.dart
//   lib/shared/services/ai/purefox_media.dart

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../database/daos/cache_record_dao.dart';
import '../../logger/app_logger.dart';
import '../../models/ai_provider.dart';

final _log = AppLogger.forModule('MediaCatalogCache');

class MediaCatalogCache {
  const MediaCatalogCache(this.records);

  static const namespace = 'media_model_catalog';

  final CacheRecordDao records;

  String _key(AiProvider provider, String catalog) => '${provider.id}:$catalog';

  static String configurationFor(AiProvider provider) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            provider.type,
            provider.effectiveBaseUrl,
            provider.effectiveApiKey,
          ]),
        ),
      )
      .toString();

  Future<T?> read<T>(
    AiProvider provider,
    String catalog,
    T Function(List<dynamic>) decode,
  ) async {
    final key = _key(provider, catalog);
    try {
      final value = await records.read(namespace, key);
      if (value == null) {
        return null;
      }
      final entry = jsonDecode(value) as Map<String, dynamic>;
      if (entry['version'] != 1 ||
          entry['configuration'] != configurationFor(provider)) {
        return null;
      }
      return decode(entry['models'] as List<dynamic>);
    } catch (error, stackTrace) {
      // 缓存可以重新生成。数据库或目录结构损坏按未命中处理。
      _log.error(
        'Read media catalog cache failed for $key',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  Future<void> write(
    AiProvider provider,
    String catalog,
    List<dynamic> models,
  ) async {
    final key = _key(provider, catalog);
    try {
      await records.write(
        namespace,
        key,
        jsonEncode({
          'version': 1,
          'configuration': configurationFor(provider),
          'models': models,
        }),
      );
    } catch (error, stackTrace) {
      _log.error(
        'Save media catalog cache failed for $key',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}
