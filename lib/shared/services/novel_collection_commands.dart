// 职责: 按书架来源管理手动集合、重命名、软删除和批量成员归属。
// 关联文件:
//   lib/shared/database/daos/novel_collection_dao.dart
//   lib/shared/providers/novel_collection_providers.dart
//   lib/shared/models/work_ref.dart

import '../database/daos/novel_collection_dao.dart';
import '../models/work_ref.dart';

abstract interface class NovelCollectionCommands {
  Future<String> create({
    required String name,
    required String contentKind,
    Iterable<WorkRef> works = const [],
  });
  Future<void> rename(String id, String name);
  Future<void> softDelete(String id);
  Future<void> setMembership(
    String id,
    Iterable<WorkRef> works, {
    required bool included,
  });
}

final class LocalNovelCollectionCommands implements NovelCollectionCommands {
  const LocalNovelCollectionCommands(this._dao);

  final NovelCollectionDao _dao;

  // 在提交事务前固定成员，拒绝混入其他来源的同 ID 作品。
  Set<String> _workIds(Iterable<WorkRef> works) {
    final ids = <String>{};
    for (final work in works) {
      if (work.source != localSource) {
        throw StateError('collection.source_mismatch');
      }
      ids.add(work.workId);
    }
    return ids;
  }

  @override
  Future<String> create({
    required String name,
    required String contentKind,
    Iterable<WorkRef> works = const [],
  }) => _dao.create(
    name: name,
    contentKind: contentKind,
    workIds: _workIds(works),
  );

  @override
  Future<void> rename(String id, String name) => _dao.rename(id, name);

  @override
  Future<void> softDelete(String id) => _dao.softDelete(id);

  @override
  Future<void> setMembership(
    String id,
    Iterable<WorkRef> works, {
    required bool included,
  }) => _dao.setMembership(id, _workIds(works), included: included);
}
