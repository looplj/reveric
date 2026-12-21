// 职责: 校验、去重查询与软删除统一媒体资产，提供按作品及类型筛选的资产流。
// 关联文件:
//   lib/shared/database/app_database.dart
//   lib/shared/database/daos/image_asset_dao.dart
//   lib/shared/services/ai/video/task_service.dart

import 'package:drift/drift.dart';
import 'package:drift/extensions/native.dart' show DriftNativeStringExtensions;

import '../../logger/app_logger.dart';
import '../../models/production/asset_content.dart';
import '../../models/production/builtin_voices.dart';
import '../../models/production/library_asset.dart' show AssetQueryFilter;
import '../app_database.dart';

export '../../models/production/library_asset.dart' show AssetQueryFilter;

part 'asset_dao.drift.dart';

final _log = AppLogger.forModule('AssetDao');

class _AssetSearchExpression extends Expression<bool> {
  const _AssetSearchExpression(
    this.nameColumn,
    this.contentColumn,
    this.pattern,
  );

  final Expression<String> nameColumn;
  final Expression<String> contentColumn;
  final String pattern;

  @override
  void writeInto(GenerationContext context) {
    context.buffer.write('(LOWER(');
    nameColumn.writeInto(context);
    context.buffer.write(') LIKE ');
    Variable.withString(pattern).writeInto(context);
    context.buffer.write(r" ESCAPE '\' OR LOWER(COALESCE(");
    contentColumn.writeInto(context);
    context.buffer.write(", '')) LIKE ");
    Variable.withString(pattern).writeInto(context);
    context.buffer.write(r" ESCAPE '\')");
  }
}

@DriftAccessor(tables: [Assets])
class AssetDao extends DatabaseAccessor<AppDatabase> with _$AssetDaoMixin {
  AssetDao(super.db);

  Expression<bool> _filterPredicate($AssetsTable t, AssetQueryFilter filter) {
    Expression<bool> predicate =
        t.deletedAt.equals(notDeletedSentinel) &
        t.type.isIn(fileAssetTypes) &
        t.path.isNotNull();
    if (filter.sharedOnly) {
      predicate = predicate & t.novelId.isNull();
    } else if (filter.novelId != null) {
      predicate =
          predicate &
          (filter.includeShared
              ? (t.novelId.equals(filter.novelId!) | t.novelId.isNull())
              : t.novelId.equals(filter.novelId!));
    }
    if (filter.type != null) {
      predicate = predicate & t.type.equals(filter.type!);
    }
    if (filter.allowedTypes case final types?) {
      predicate = predicate & t.type.isIn(types);
    }
    if (filter.inLibraryOnly) {
      predicate = predicate & t.inLibrary.equals(true);
    }
    if (filter.favoriteOnly) {
      predicate = predicate & t.favorite.equals(true);
    }
    final trimmed = filter.searchQuery.trim().toLowerCase();
    if (trimmed.isNotEmpty) {
      final escaped = trimmed
          .replaceAll(r'\', r'\\')
          .replaceAll('%', r'\%')
          .replaceAll('_', r'\_');
      final pattern = '%$escaped%';
      Expression<bool> matches = _AssetSearchExpression(
        t.name,
        t.content,
        pattern,
      );
      if (filter.searchMatchIds.isNotEmpty) {
        matches = matches | t.id.isIn(filter.searchMatchIds);
      }
      predicate = predicate & matches;
    }
    return predicate;
  }

  /// 选择器的来源树只需要作品和类型，不能从当前页推断其他作品是否有素材。
  Stream<Map<String, Set<String>>> watchLibraryWorkTypes() {
    final query = selectOnly(assets, distinct: true)
      ..addColumns([assets.novelId, assets.type])
      ..where(
        _filterPredicate(assets, const AssetQueryFilter(inLibraryOnly: true)) &
            assets.novelId.isNotNull(),
      );
    return query.watch().map((rows) {
      final result = <String, Set<String>>{};
      for (final row in rows) {
        final workId = row.read(assets.novelId)!;
        (result[workId] ??= <String>{}).add(row.read(assets.type)!);
      }
      return result;
    });
  }

  /// 按条件实时监听分页资产列表（SQL 层过滤与 limit，避免全表拉取）。
  Stream<List<AssetRow>> watchFilteredAssets(
    AssetQueryFilter filter, {
    required int limit,
    int offset = 0,
  }) {
    final query = select(assets)
      ..where((t) => _filterPredicate(t, filter))
      ..orderBy([
        (t) => OrderingTerm.desc(t.createdAt),
        (t) => OrderingTerm.desc(t.id),
      ])
      ..limit(limit, offset: offset);
    return query.watch();
  }

  /// 按条件实时监听匹配的资产总数，用于展示统计和判断是否还有更多页。
  Stream<int> watchAssetCount(AssetQueryFilter filter) {
    final countExp = assets.id.count();
    final query = selectOnly(assets)
      ..addColumns([countExp])
      ..where(_filterPredicate(assets, filter));
    return query.watchSingle().map((row) => row.read(countExp) ?? 0);
  }

  /// 按条件一次性查询单页资产。
  Future<List<AssetRow>> queryFilteredPage(
    AssetQueryFilter filter, {
    required int limit,
    int offset = 0,
  }) {
    final query = select(assets)
      ..where((t) => _filterPredicate(t, filter))
      ..orderBy([
        (t) => OrderingTerm.desc(t.createdAt),
        (t) => OrderingTerm.desc(t.id),
      ])
      ..limit(limit, offset: offset);
    return query.get();
  }

  Expression<bool> _availableAssets({
    String? novelId,
    String? type,
    bool inLibrary = false,
  }) {
    Expression<bool> filter = assets.deletedAt.equals(notDeletedSentinel);
    if (novelId != null) {
      filter =
          filter & (assets.novelId.equals(novelId) | assets.novelId.isNull());
    }
    if (type != null) {
      filter = filter & assets.type.equals(type);
    }
    if (inLibrary) {
      filter = filter & assets.inLibrary.equals(true);
    }
    return filter;
  }

  SimpleSelectStatement<$AssetsTable, AssetRow> _orderedAssets(
    Expression<bool> filter,
  ) => select(assets)
    ..where((_) => filter)
    ..orderBy([
      (t) => OrderingTerm.desc(t.createdAt),
      (t) => OrderingTerm.desc(t.id),
    ]);

  /// [inLibrary] 为 true 时只列用户收进素材库的资产。
  Stream<List<AssetRow>> watchAssets({
    String? novelId,
    String? type,
    bool inLibrary = false,
  }) => _orderedAssets(
    _availableAssets(novelId: novelId, type: type, inLibrary: inLibrary),
  ).watch();

  /// 作品素材与共享素材按名称做字面子串匹配，包含尚未收入素材库的记录。
  Future<({List<AssetRow> rows, int total})> queryWorkPage({
    required String novelId,
    String? type,
    String? search,
    required int offset,
    required int limit,
  }) {
    var filter = _availableAssets(novelId: novelId, type: type);
    if (search != null && search.isNotEmpty) {
      filter = filter & assets.name.containsCase(search);
    }
    return transaction(() async {
      final count = assets.id.count();
      final result =
          await (selectOnly(assets)
                ..addColumns([count])
                ..where(filter))
              .getSingle();
      final total = result.read(count)!;
      if (offset >= total) {
        return (rows: const <AssetRow>[], total: total);
      }
      final rows = await (_orderedAssets(
        filter,
      )..limit(limit, offset: offset)).get();
      return (rows: rows, total: total);
    });
  }

  /// 作品自己最近入库的一张图片；画布没设封面时拿它当预览。不含跨作品共享资产。
  Stream<AssetRow?> watchLatestImage(String novelId) =>
      (select(assets)
            ..where(
              (t) =>
                  t.novelId.equals(novelId) &
                  t.type.equals('image') &
                  t.path.isNotNull() &
                  t.deletedAt.equals(notDeletedSentinel),
            )
            ..orderBy([
              (t) => OrderingTerm.desc(t.createdAt),
              (t) => OrderingTerm.desc(t.id),
            ])
            ..limit(1))
          .watchSingleOrNull();

  /// 单个资产；不存在或已软删除时为 null。
  Stream<AssetRow?> watchAsset(String id) =>
      (select(assets)..where(
            (t) => t.id.equals(id) & t.deletedAt.equals(notDeletedSentinel),
          ))
          .watchSingleOrNull();

  Future<AssetRow?> getAsset(String id) =>
      (select(assets)..where(
            (t) => t.id.equals(id) & t.deletedAt.equals(notDeletedSentinel),
          ))
          .getSingleOrNull();

  Future<void> insertAsset(AssetsCompanion asset) async {
    validate(asset);
    try {
      await into(assets).insert(asset);
    } catch (error, stack) {
      _log.error(
        '[DB] assets INSERT id=${asset.id.value}',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  /// 同一归属（作品或共享）内同字节的资产；给出 [purpose] 时只找该业务场景的那条。
  Future<AssetRow?> findByHash(
    String hash,
    String type,
    String? novelId, {
    String? purpose,
  }) =>
      (select(assets)
            ..where(
              (t) =>
                  t.sha256.equals(hash) &
                  t.type.equals(type) &
                  (novelId == null
                      ? t.novelId.isNull()
                      : t.novelId.equals(novelId)) &
                  (purpose == null
                      ? const Constant(true)
                      : t.purpose.equals(purpose)) &
                  t.deletedAt.equals(notDeletedSentinel),
            )
            ..limit(1))
          .getSingleOrNull();

  /// 同归属同类型里已有同名资产时，在扩展名前补「 (2)」「 (3)」…直到不重名。
  Future<String> uniqueName(String? novelId, String type, String name) async {
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final extension = dot > 0 ? name.substring(dot) : '';
    final taken = {
      for (final row
          in await (selectOnly(assets)
                ..addColumns([assets.name])
                ..where(
                  (novelId == null
                          ? assets.novelId.isNull()
                          : assets.novelId.equals(novelId)) &
                      assets.type.equals(type) &
                      assets.deletedAt.equals(notDeletedSentinel),
                ))
              .get())
        row.read(assets.name),
    };
    var candidate = name;
    for (var n = 2; taken.contains(candidate); n++) {
      candidate = '$stem ($n)$extension';
    }
    return candidate;
  }

  Future<void> softDeleteAsset(String id) async {
    if (builtinVoiceByAssetId(id) != null) {
      throw StateError('Protected built-in asset cannot be deleted: $id');
    }
    try {
      await (update(assets)..where((t) => t.id.equals(id))).write(
        AssetsCompanion(
          deletedAt: Value(DateTime.now()),
          updatedAt: Value(DateTime.now()),
        ),
      );
    } catch (error, stack) {
      _log.error(
        '[DB] assets UPDATE soft-delete id=$id',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  Future<void> setFavorite(String id, bool favorite) async {
    try {
      await (update(assets)..where(
            (t) => t.id.equals(id) & t.deletedAt.equals(notDeletedSentinel),
          ))
          .write(
            AssetsCompanion(
              favorite: Value(favorite),
              updatedAt: Value(DateTime.now()),
            ),
          );
    } catch (error, stack) {
      _log.error(
        '[DB] assets UPDATE favorite id=$id',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  Future<void> setInLibrary(String id, bool inLibrary) async {
    if (!inLibrary && builtinVoiceByAssetId(id) != null) {
      throw StateError(
        'Protected built-in asset cannot be removed from library: $id',
      );
    }
    try {
      await (update(assets)..where(
            (t) => t.id.equals(id) & t.deletedAt.equals(notDeletedSentinel),
          ))
          .write(
            AssetsCompanion(
              inLibrary: Value(inLibrary),
              updatedAt: Value(DateTime.now()),
            ),
          );
    } catch (error, stack) {
      _log.error(
        '[DB] assets UPDATE in_library id=$id',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  Future<bool> shareInLibrary({
    required String id,
    required String sourceNovelId,
    required String sourcePath,
    required String sharedPath,
    required Set<String> movedPaths,
  }) async {
    try {
      final now = DateTime.now();
      final updated =
          await (update(assets)..where(
                (row) =>
                    row.id.equals(id) &
                    row.novelId.equals(sourceNovelId) &
                    row.path.equals(sourcePath) &
                    row.inLibrary.equals(true) &
                    row.deletedAt.equals(notDeletedSentinel),
              ))
              .write(
                AssetsCompanion(
                  novelId: const Value(null),
                  path: Value(sharedPath),
                  updatedAt: Value(now),
                ),
              );
      if (updated == 1 && movedPaths.isNotEmpty) {
        await (update(assets)..where(
              (row) => row.id.isNotValue(id) & row.path.isIn(movedPaths),
            ))
            .write(
              AssetsCompanion(path: Value(sharedPath), updatedAt: Value(now)),
            );
      }
      return updated == 1;
    } catch (error, stack) {
      _log.error(
        '[DB] assets UPDATE share id=$id',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  /// 导演台导出按操作落到固定路径，续跑时按路径找回已登记的资产。
  Future<AssetRow?> findByPath(String path) =>
      (select(assets)..where(
            (t) => t.path.equals(path) & t.deletedAt.equals(notDeletedSentinel),
          ))
          .getSingleOrNull();

  static void validate(AssetsCompanion asset) {
    if (!asset.type.present || !fileAssetTypes.contains(asset.type.value)) {
      throw ArgumentError('Unsupported asset type');
    }
    if (!asset.path.present ||
        asset.path.value?.trim().isNotEmpty != true ||
        asset.content.value is! MediaAssetContent ||
        (asset.content.value as MediaAssetContent).mimeType
                ?.trim()
                .isNotEmpty !=
            true) {
      throw ArgumentError('Media assets require path and mime type');
    }
    final content = asset.content.value;
    if (content != null) {
      if (content.kind != asset.type.value) {
        throw ArgumentError('Asset content type mismatch');
      }
      AssetContent.fromJson(content.toJson());
    }
    if (asset.type.value != 'image' &&
        asset.batchId.present &&
        asset.batchId.value != null) {
      throw ArgumentError('Non-image assets cannot join an image batch');
    }
  }
}
