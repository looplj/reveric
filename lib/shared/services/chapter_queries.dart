// 职责: 以作品和章节身份读取卷章目录、正文、阅读与编辑位置。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/database/novel_content_daos/chapter_dao.dart
//   lib/shared/providers/chapter_providers.dart

import '../database/novel_content_daos/chapter_dao.dart';
import '../database/novel_content_database.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';

abstract interface class ChapterQueries {
  /// 目录只含树节点和摘要字段，不含正文、批注或大纲。
  Stream<List<Chapter>> watchChapterTree(WorkRef work);
  Future<List<Chapter>> getChapterTree(WorkRef work);
  Future<List<Chapter>> getChapters(WorkRef work);
  Future<ChapterListStats> getChapterListStats(WorkRef work);
  Future<List<String>> getChapterIdsWithContent(WorkRef work);
  Future<String?> getChapterBodyById(ChapterRef target);
  Future<Chapter?> getChapterById(ChapterRef target, {Set<String>? types});
  Future<Chapter?> getPreviousChapter(ChapterRef target);
  Stream<Chapter?> watchChapterById(ChapterRef target);

  /// 编辑器不依赖计算章号，避免每次编辑执行窗口查询。
  Stream<Chapter?> watchChapterContentById(ChapterRef target);
  Stream<Chapter?> watchLastWrittenChapter(WorkRef work);
  Stream<Chapter?> watchLastEditedChapter(WorkRef work);
}

final class LocalChapterQueries implements ChapterQueries {
  const LocalChapterQueries(this._content);

  final NovelContentService _content;

  ChapterDao _chapters(WorkRef work) {
    if (work.source != localSource || work.workId != _content.novelId) {
      throw StateError('chapter.work_mismatch');
    }
    return _content.database.chapterDao;
  }

  @override
  Stream<List<Chapter>> watchChapterTree(WorkRef work) =>
      _chapters(work).watchTree();

  @override
  Future<List<Chapter>> getChapterTree(WorkRef work) =>
      _chapters(work).getTree();

  @override
  Future<List<Chapter>> getChapters(WorkRef work) => _chapters(work).getAll();

  @override
  Future<ChapterListStats> getChapterListStats(WorkRef work) =>
      _chapters(work).getListStats();

  @override
  Future<List<String>> getChapterIdsWithContent(WorkRef work) =>
      _chapters(work).getIdsWithContent();

  @override
  Future<String?> getChapterBodyById(ChapterRef target) =>
      _chapters(target.work).getBodyById(target.chapterId);

  @override
  Future<Chapter?> getChapterById(ChapterRef target, {Set<String>? types}) =>
      _chapters(target.work).getById(target.chapterId, types: types);

  @override
  Future<Chapter?> getPreviousChapter(ChapterRef target) =>
      _chapters(target.work).getPrevious(target.chapterId);

  @override
  Stream<Chapter?> watchChapterById(ChapterRef target) =>
      _chapters(target.work).watchById(target.chapterId);

  @override
  Stream<Chapter?> watchChapterContentById(ChapterRef target) =>
      _chapters(target.work).watchContentById(target.chapterId);

  @override
  Stream<Chapter?> watchLastWrittenChapter(WorkRef work) =>
      _chapters(work).watchLastWritten();

  @override
  Stream<Chapter?> watchLastEditedChapter(WorkRef work) =>
      _chapters(work).watchLastEdited();
}
