// 职责: 按作品身份读取和订阅有效伏笔。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/providers/foreshadowing_providers.dart
//   lib/shared/services/novel_content.dart

import '../database/novel_content_database.dart' show Foreshadowing;
import '../models/work_ref.dart';
import 'novel_content.dart';

abstract interface class ForeshadowingQueries {
  Stream<List<Foreshadowing>> watchAll(WorkRef work);
  Future<List<Foreshadowing>> getAll(WorkRef work);
  Future<Foreshadowing?> get(ForeshadowingRef target);
}

final class LocalForeshadowingQueries implements ForeshadowingQueries {
  const LocalForeshadowingQueries(this._content);
  final NovelContentService _content;

  void _check(WorkRef work) {
    if (work.source != localSource || work.workId != _content.novelId) {
      throw StateError('foreshadowing.work_mismatch');
    }
  }

  @override
  Stream<List<Foreshadowing>> watchAll(WorkRef work) {
    _check(work);
    return _content.database.foreshadowingDao.watchAll();
  }

  @override
  Future<List<Foreshadowing>> getAll(WorkRef work) {
    _check(work);
    return _content.database.foreshadowingDao.getAll();
  }

  @override
  Future<Foreshadowing?> get(ForeshadowingRef target) {
    _check(target.work);
    return _content.database.foreshadowingDao.getById(target.foreshadowingId);
  }
}
