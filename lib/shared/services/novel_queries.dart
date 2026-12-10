// 职责: 定义按来源与作品身份读取作品记录的查询契约，并提供本机实现。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/database/daos/novel_dao.dart
//   lib/shared/providers/novel_providers.dart

import '../database/app_database.dart';
import '../models/work_ref.dart';

abstract interface class NovelQueries {
  /// 活动作品，含草稿；书架与草稿箱的筛选和排序仍由调用方完成。
  Stream<List<Novel>> watchWorks(SourceRef source);

  /// null 表示作品已删除或不存在。
  Stream<Novel?> watchWork(WorkRef work);

  Future<Novel?> getWork(WorkRef work);

  /// 书架上同名的作品，不含草稿和已删除作品。
  Future<Novel?> findWorkByTitle(SourceRef source, String title);
}

final class LocalNovelQueries implements NovelQueries {
  const LocalNovelQueries(this._database, {this.source = localSource});

  final AppDatabase _database;
  final SourceRef source;

  void _check(SourceRef target) {
    if (target != source) {
      throw StateError('novel.source_mismatch');
    }
  }

  @override
  Stream<List<Novel>> watchWorks(SourceRef target) {
    _check(target);
    return _database.novelDao.watchAll();
  }

  @override
  Stream<Novel?> watchWork(WorkRef work) {
    _check(work.source);
    return _database.novelDao.watch(work.workId);
  }

  @override
  Future<Novel?> getWork(WorkRef work) {
    _check(work.source);
    return _database.novelDao.get(work.workId);
  }

  @override
  Future<Novel?> findWorkByTitle(SourceRef target, String title) {
    _check(target);
    return _database.novelDao.getShelfByTitle(title);
  }
}
