// 职责: 按作品身份查询技能、物品、势力和生物条目。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/database/novel_content_daos/item_dao.dart
//   lib/shared/providers/item_providers.dart

import '../database/novel_content_database.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';

abstract interface class ItemQueries {
  Stream<List<Item>> watchItems(WorkRef work, String type);
  Future<List<Item>> getItems(WorkRef work, String type);
  Future<Item?> getItem(ItemRef target);
  Future<Item?> findByTitle(WorkRef work, String type, String title);
  Future<List<Item>> getItemsByIds(WorkRef work, Set<String> ids);
}

final class LocalItemQueries implements ItemQueries {
  LocalItemQueries(this._content);

  final NovelContentService _content;

  void _check(WorkRef work) {
    if (work.source != localSource || work.workId != _content.novelId) {
      throw StateError('item.work_mismatch');
    }
  }

  @override
  Stream<List<Item>> watchItems(WorkRef work, String type) {
    _check(work);
    return _content.database.itemDao.watchByType(type);
  }

  @override
  Future<List<Item>> getItems(WorkRef work, String type) {
    _check(work);
    return _content.database.itemDao.getByType(type);
  }

  @override
  Future<Item?> getItem(ItemRef target) {
    _check(target.work);
    return _content.database.itemDao.getById(target.itemId);
  }

  @override
  Future<Item?> findByTitle(WorkRef work, String type, String title) {
    _check(work);
    return _content.database.itemDao.getByTypeAndTitle(type, title);
  }

  @override
  Future<List<Item>> getItemsByIds(WorkRef work, Set<String> ids) {
    _check(work);
    return _content.database.itemDao.getByIds(ids);
  }
}
