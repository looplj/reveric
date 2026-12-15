// 职责: 在本机按书架来源保存集合导航顺序，沿用本机书架的原设置键。
// 关联文件:
//   lib/shared/database/daos/app_settings_dao.dart
//   lib/shared/providers/novel_collection_providers.dart
//   lib/shared/models/novel_collection.dart

import 'dart:convert';

import '../database/daos/app_settings_dao.dart';
import '../logger/app_logger.dart';
import '../models/novel_collection.dart';
import '../models/work_ref.dart';

final _log = AppLogger.forModule('CollectionOrder');

final class CollectionOrderService {
  CollectionOrderService(this._settings, SourceRef source)
    : _key = source == localSource
          ? 'library.collection_order'
          : 'library.collection_order.${source.sourceId}';

  final AppSettingsDao _settings;
  final String _key;

  Stream<List<String>?> watch() => _settings.watch(_key).map((raw) {
    if (raw == null) {
      return null;
    }
    final value = jsonDecode(raw);
    if (value is! List || value.any((id) => id is! String)) {
      throw const FormatException('Invalid collection navigation order');
    }
    return value.cast<String>();
  });

  Future<void> save(
    List<LibraryCollection> definitions,
    List<String> ids,
  ) async {
    final normalized = orderCollections(definitions, ids);
    try {
      await _settings.set(
        key: _key,
        value: jsonEncode(normalized.map((c) => c.id).toList()),
      );
    } catch (error, stackTrace) {
      _log.error(
        '[DB][app_settings][INSERT_OR_UPDATE] id=$_key',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }
}
