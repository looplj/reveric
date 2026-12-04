// 职责: 读写应用数据库中带命名空间和过期时间的缓存记录。
// 关联文件:
//   lib/shared/database/app_database.dart
//   lib/shared/services/ai/media_catalog_cache.dart

import 'package:drift/drift.dart';

import '../../logger/app_logger.dart';
import '../app_database.dart';

part 'cache_record_dao.drift.dart';

final _log = AppLogger.forModule('CacheRecordDao');

@DriftAccessor(tables: [CacheRecords])
class CacheRecordDao extends DatabaseAccessor<AppDatabase>
    with _$CacheRecordDaoMixin {
  CacheRecordDao(super.db);

  Future<String?> read(String namespace, String key, {DateTime? now}) async {
    final record =
        await (select(cacheRecords)..where(
              (row) =>
                  row.namespace.equals(namespace) &
                  row.key.equals(key) &
                  (row.expiredAt.isNull() |
                      row.expiredAt.isBiggerThanValue(now ?? DateTime.now())),
            ))
            .getSingleOrNull();
    return record?.value;
  }

  Future<void> write(
    String namespace,
    String key,
    String value, {
    DateTime? expiredAt,
    DateTime? now,
  }) async {
    final timestamp = now ?? DateTime.now();
    try {
      await into(cacheRecords).insert(
        CacheRecordsCompanion.insert(
          namespace: namespace,
          key: key,
          value: value,
          createdAt: timestamp,
          updatedAt: timestamp,
          expiredAt: Value(expiredAt),
        ),
        onConflict: DoUpdate(
          (_) => CacheRecordsCompanion(
            value: Value(value),
            updatedAt: Value(timestamp),
            expiredAt: Value(expiredAt),
          ),
          target: [cacheRecords.namespace, cacheRecords.key],
        ),
      );
    } catch (error, stackTrace) {
      _log.error(
        '[DB] cache_records UPSERT namespace=$namespace key=$key',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }
}
