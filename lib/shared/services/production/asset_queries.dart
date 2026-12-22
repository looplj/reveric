// 职责: 按来源查询素材库、作品可用素材与单项资源版本。
// 关联文件:
//   lib/shared/models/production/library_asset.dart
//   lib/shared/database/daos/asset_dao.dart
//   lib/shared/providers/production_media.dart
//   lib/shared/services/production/asset_resources.dart

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../database/app_database.dart';
import '../../models/production/library_asset.dart';
import '../../models/work_ref.dart';

abstract interface class AssetQueries {
  Stream<List<LibraryAsset>> watchPage(
    SourceRef source,
    AssetQueryFilter filter, {
    required int limit,
  });
  Stream<int> watchCount(SourceRef source, AssetQueryFilter filter);
  Stream<Map<String, Set<String>>> watchLibraryWorkTypes(SourceRef source);
  Stream<LibraryAsset?> watchAsset(AssetRef asset);
  Stream<LibraryAsset?> watchLatestImage(WorkRef work);
  Stream<List<LibraryAsset>> watchAvailable(
    SourceRef source, {
    WorkRef? work,
    bool inLibraryOnly = false,
    String? type,
  });
}

/// 内容摘要相同时，分享搬迁也要更新本地读取句柄。旧记录没有摘要时使用更新时间。
LibraryAsset libraryAssetFromRow(AssetRow row, SourceRef source) {
  final version = sha256
      .convert(
        utf8.encode(
          jsonEncode([
            row.path,
            row.sha256 ?? row.updatedAt.microsecondsSinceEpoch,
            row.type,
          ]),
        ),
      )
      .toString();
  return LibraryAsset(
    resource: (asset: (source: source, assetId: row.id), version: version),
    novelId: row.novelId,
    name: row.name,
    fileName: row.path?.replaceAll('\\', '/').split('/').last,
    type: row.type,
    purpose: row.purpose,
    content: row.content,
    favorite: row.favorite,
    inLibrary: row.inLibrary,
    createdAt: row.createdAt,
  );
}

final class LocalAssetQueries implements AssetQueries {
  const LocalAssetQueries(this._database, {this.source = localSource});

  final AppDatabase _database;
  final SourceRef source;

  void _check(SourceRef target) {
    if (target != source) {
      throw StateError('asset.source_mismatch');
    }
  }

  /// 按明确 ID 获取本机登记记录。跨作品查看和分享分别在调用方核对归属。
  Future<AssetRow?> getById(AssetRef asset) {
    _check(asset.source);
    return _database.assetDao.getAsset(asset.assetId);
  }

  Future<AssetRow?> findFileOwner(String path) =>
      _database.assetDao.findByPath(path);

  Stream<List<ProviderAsset>> watchCertifications(Iterable<String> ids) =>
      _database.providerAssetDao.watchByAssets(ids);

  LibraryAsset? _item(AssetRow? row) =>
      row?.path == null ? null : libraryAssetFromRow(row!, source);

  List<LibraryAsset> _items(List<AssetRow> rows) => [
    for (final row in rows)
      if (row.path != null) libraryAssetFromRow(row, source),
  ];

  @override
  Stream<List<LibraryAsset>> watchPage(
    SourceRef target,
    AssetQueryFilter filter, {
    required int limit,
  }) {
    _check(target);
    return _database.assetDao
        .watchFilteredAssets(filter, limit: limit)
        .map(_items);
  }

  @override
  Stream<int> watchCount(SourceRef target, AssetQueryFilter filter) {
    _check(target);
    return _database.assetDao.watchAssetCount(filter);
  }

  @override
  Stream<Map<String, Set<String>>> watchLibraryWorkTypes(SourceRef target) {
    _check(target);
    return _database.assetDao.watchLibraryWorkTypes();
  }

  @override
  Stream<LibraryAsset?> watchAsset(AssetRef asset) {
    _check(asset.source);
    return _database.assetDao.watchAsset(asset.assetId).map(_item);
  }

  @override
  Stream<LibraryAsset?> watchLatestImage(WorkRef work) {
    _check(work.source);
    return _database.assetDao.watchLatestImage(work.workId).map(_item);
  }

  @override
  Stream<List<LibraryAsset>> watchAvailable(
    SourceRef target, {
    WorkRef? work,
    bool inLibraryOnly = false,
    String? type,
  }) {
    _check(target);
    if (work != null) {
      _check(work.source);
    }
    return _database.assetDao
        .watchAssets(
          novelId: work?.workId,
          inLibrary: inLibraryOnly,
          type: type,
        )
        .map(_items);
  }
}

/// 本机工具的文件工作区和剪辑、画布内嵌播放器仍使用本机媒体记录。
/// 它们只读自己的作品与共享记录，不能把工作区路径作为展示模型传给其他来源。
final class LocalWorkAssets {
  const LocalWorkAssets(this._database, this.work);
  final AppDatabase _database;
  final WorkRef work;

  String get _id {
    if (work.source != localSource) {
      throw StateError('workspace.source_unavailable');
    }
    return work.workId;
  }

  Stream<List<AssetRow>> watchAll({String? type}) =>
      _database.assetDao.watchAssets(novelId: _id, type: type);

  Future<({List<AssetRow> rows, int total})> page({
    String? type,
    String? search,
    required int offset,
    required int limit,
  }) => _database.assetDao.queryWorkPage(
    novelId: _id,
    type: type,
    search: search,
    offset: offset,
    limit: limit,
  );

  Stream<AssetRow?> watch(String id) {
    final workId = _id;
    return _database.assetDao
        .watchAsset(id)
        .map(
          (row) => row?.novelId == null || row?.novelId == workId ? row : null,
        );
  }

  Future<AssetRow?> get(String id) async {
    final workId = _id;
    final row = await _database.assetDao.getAsset(id);
    return row?.novelId == null || row?.novelId == workId ? row : null;
  }
}
