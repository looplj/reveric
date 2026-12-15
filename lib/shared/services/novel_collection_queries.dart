// 职责: 按书架来源订阅集合定义、类型筛选后的作品与计数、批量成员归属。
// 关联文件:
//   lib/shared/database/daos/novel_collection_dao.dart
//   lib/shared/providers/novel_collection_providers.dart

import '../database/app_database.dart';
import '../database/daos/novel_collection_dao.dart';

/// 每个实例绑定一个来源，集合 ID 和作品 ID 均属于这个来源。
abstract interface class NovelCollectionQueries {
  Stream<List<NovelCollection>> watchDefinitions();
  Stream<Map<String, int?>> watchCounts({String? contentKind});
  Stream<List<Novel>> watchWorks(String id, {String? contentKind});
  Stream<Map<String, Set<String>>> watchMembership(Set<String> workIds);
}

final class LocalNovelCollectionQueries implements NovelCollectionQueries {
  const LocalNovelCollectionQueries(this._dao);

  final NovelCollectionDao _dao;

  @override
  Stream<List<NovelCollection>> watchDefinitions() => _dao.watchDefinitions();

  @override
  Stream<Map<String, int?>> watchCounts({String? contentKind}) =>
      _dao.watchCounts(contentKind: contentKind);

  @override
  Stream<List<Novel>> watchWorks(String id, {String? contentKind}) =>
      _dao.watchWorks(id, contentKind: contentKind);

  @override
  Stream<Map<String, Set<String>>> watchMembership(Set<String> workIds) =>
      _dao.watchMembership(workIds);
}
