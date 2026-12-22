// 职责: 描述可跨来源展示的素材及素材库筛选条件，不携带存储路径和私有元数据。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/production/asset_queries.dart
//   lib/shared/database/daos/asset_dao.dart

import 'package:collection/collection.dart';

import '../work_ref.dart';
import 'asset_content.dart';
import 'builtin_voices.dart';

class LibraryAsset {
  const LibraryAsset({
    required this.resource,
    required this.novelId,
    required this.name,
    this.fileName,
    required this.type,
    required this.purpose,
    required this.content,
    required this.favorite,
    required this.inLibrary,
    required this.createdAt,
  });

  final AssetResourceRef resource;
  final String? novelId;
  final String name;
  final String? fileName;
  final String type;
  final String purpose;
  final AssetContent? content;
  final bool favorite;
  final bool inLibrary;
  final DateTime createdAt;

  AssetRef get ref => resource.asset;
  String get id => ref.assetId;
  bool get isProtectedBuiltin => builtinVoiceByAssetId(id) != null;
  String? get mimeType => switch (content) {
    MediaAssetContent(:final mimeType) => mimeType,
    _ => null,
  };

  bool visibleIn(WorkRef work) =>
      ref.source == work.source && (novelId == null || novelId == work.workId);
}

/// 统一媒体资产查询条件，供全局与作品级资产库共享。
class AssetQueryFilter {
  const AssetQueryFilter({
    this.novelId,
    this.includeShared = false,
    this.sharedOnly = false,
    this.type,
    this.allowedTypes,
    this.inLibraryOnly = false,
    this.favoriteOnly = false,
    this.searchQuery = '',
    this.searchMatchIds = const [],
  });

  /// 非空时限定该作品资产；与 [includeShared] 配合可同时含共享资产。
  final String? novelId;

  /// 当 [novelId] 非空时是否一并包含 `novelId == null` 的共享资产。
  final bool includeShared;

  /// 仅列出 `novelId == null` 的全局共享资产。
  final bool sharedOnly;

  /// `image` / `video` / `audio`，为空时不限类型。
  final String? type;

  /// 选择器允许的类型范围，切换到「全部」时仍然生效。
  final Set<String>? allowedTypes;

  final bool inLibraryOnly;
  final bool favoriteOnly;
  final String searchQuery;

  /// 在界面上按译名匹配的资产 ID，仍需满足其他筛选条件。
  final List<String> searchMatchIds;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AssetQueryFilter &&
          novelId == other.novelId &&
          includeShared == other.includeShared &&
          sharedOnly == other.sharedOnly &&
          type == other.type &&
          const SetEquality<String>().equals(
            allowedTypes,
            other.allowedTypes,
          ) &&
          inLibraryOnly == other.inLibraryOnly &&
          favoriteOnly == other.favoriteOnly &&
          searchQuery == other.searchQuery &&
          const ListEquality<String>().equals(
            searchMatchIds,
            other.searchMatchIds,
          );

  @override
  int get hashCode => Object.hash(
    novelId,
    includeShared,
    sharedOnly,
    type,
    const SetEquality<String>().hash(allowedTypes),
    inLibraryOnly,
    favoriteOnly,
    searchQuery,
    Object.hashAll(searchMatchIds),
  );
}
