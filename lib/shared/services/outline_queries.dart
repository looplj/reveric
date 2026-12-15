// 职责: 按作品和文档身份查询、订阅小说大纲及其有序节拍。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/providers/outline_providers.dart

import '../models/outline_draft.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';

abstract interface class OutlineQueries {
  Stream<List<OutlineDraft>> watchAll(WorkRef work);
  Stream<OutlineDraft?> watch(OutlineRef target);
  Future<List<OutlineDraft>> getAll(WorkRef work);
  Future<OutlineDraft?> get(OutlineRef target);
  Future<OutlineDraft?> getByTitle(WorkRef work, String title);
}

final class LocalOutlineQueries implements OutlineQueries {
  const LocalOutlineQueries(this._content);

  final NovelContentService _content;

  void _check(WorkRef work) {
    if (work.source != localSource || work.workId != _content.novelId) {
      throw StateError('outline.work_mismatch');
    }
  }

  @override
  Stream<List<OutlineDraft>> watchAll(WorkRef work) {
    _check(work);
    return _content.database.outlineDao.watchAll();
  }

  @override
  Stream<OutlineDraft?> watch(OutlineRef target) {
    _check(target.work);
    return _content.database.outlineDao.watchByDocumentId(target.documentId);
  }

  @override
  Future<List<OutlineDraft>> getAll(WorkRef work) {
    _check(work);
    return _content.outlineReader.getAll();
  }

  @override
  Future<OutlineDraft?> get(OutlineRef target) {
    _check(target.work);
    return _content.outlineReader.getByDocumentId(target.documentId);
  }

  @override
  Future<OutlineDraft?> getByTitle(WorkRef work, String title) {
    _check(work);
    return _content.outlineReader.getByTitle(title);
  }
}
