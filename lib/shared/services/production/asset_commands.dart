// 职责: 按素材身份执行入库、收藏、分享、软删除与用户发起的媒体导入导出。
// 关联文件:
//   lib/shared/services/production/library_service.dart
//   lib/shared/services/production/share_asset_orchestrator.dart
//   lib/shared/providers/production_media.dart
//   lib/shared/models/production/library_asset.dart

import 'dart:io';

import '../../database/app_database.dart' show AssetRow;
import '../../models/asset_purpose.dart';
import '../../models/optional.dart';
import '../../models/production/library_asset.dart';
import '../../models/work_ref.dart';
import 'asset_queries.dart' show libraryAssetFromRow;
import 'ffmpeg_runner.dart';
import 'library_service.dart';
import 'share_asset_orchestrator.dart';

abstract interface class AssetCommands {
  Future<void> update(
    AssetRef asset, {
    required String? ownerId,
    Optional<bool> inLibrary = const Optional.absent(),
    Optional<bool> favorite = const Optional.absent(),
  });
  Future<void> delete(AssetRef asset, {required String? ownerId});
  Future<LibraryAsset> share(
    AssetRef asset, {
    required WorkRef owner,
    bool addToLibrary = false,
  });
  Future<LibraryAsset> importMedia(
    SourceRef source, {
    required WorkRef? work,
    required File file,
    required String name,
    required bool addToLibrary,
  });
  Future<void> exportMedia(AssetRef asset, {required String destination});
}

final class LocalAssetCommands implements AssetCommands {
  const LocalAssetCommands(this._library);

  final MediaLibraryService _library;

  void _check(SourceRef source) {
    if (source != localSource) {
      throw StateError('workspace.read_only');
    }
  }

  @override
  Future<void> update(
    AssetRef asset, {
    required String? ownerId,
    Optional<bool> inLibrary = const Optional.absent(),
    Optional<bool> favorite = const Optional.absent(),
  }) {
    _check(asset.source);
    return _library.updateLibraryFlags(
      asset.assetId,
      ownerId: ownerId,
      inLibrary: inLibrary,
      favorite: favorite,
    );
  }

  @override
  Future<void> delete(AssetRef asset, {required String? ownerId}) {
    _check(asset.source);
    return _library.deleteFromLibrary(asset.assetId, ownerId: ownerId);
  }

  @override
  Future<LibraryAsset> share(
    AssetRef asset, {
    required WorkRef owner,
    bool addToLibrary = false,
  }) async => libraryAssetFromRow(
    await shareForHost(asset, owner: owner, addToLibrary: addToLibrary),
    asset.source,
  );

  /// 本机工具的既有结果含文件工作区路径；展示端只接收素材引用。
  Future<AssetRow> shareForHost(
    AssetRef asset, {
    required WorkRef owner,
    bool addToLibrary = false,
  }) {
    _check(asset.source);
    _check(owner.source);
    return ShareAssetOrchestrator().run(
      library: _library,
      assetId: asset.assetId,
      sourceNovelId: owner.workId,
      addToLibrary: addToLibrary,
    );
  }

  @override
  Future<LibraryAsset> importMedia(
    SourceRef source, {
    required WorkRef? work,
    required File file,
    required String name,
    required bool addToLibrary,
  }) async {
    _check(source);
    if (work != null) {
      _check(work.source);
    }
    final row = await _library.importFile(
      file,
      name: name,
      novelId: work?.workId,
      purpose: work == null
          ? AssetPurpose.library_general
          : AssetPurpose.production_upload,
      addToLibrary: addToLibrary,
      cancellation: MediaCancellation(),
    );
    return libraryAssetFromRow(row, source);
  }

  @override
  Future<void> exportMedia(AssetRef asset, {required String destination}) {
    _check(asset.source);
    return _library.exportById(asset.assetId, destination);
  }
}
