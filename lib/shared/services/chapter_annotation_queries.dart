// 职责: 按章节身份订阅手动高亮，批注随章节正文一同读取。
// 关联文件:
//   lib/shared/services/chapter_queries.dart
//   lib/shared/providers/chapter_highlight_provider.dart
//   lib/shared/services/novel_content.dart

import '../database/novel_content_database.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';

abstract interface class ChapterAnnotationQueries {
  Stream<List<ChapterHighlight>> watchHighlights(ChapterRef target);
}

final class LocalChapterAnnotationQueries implements ChapterAnnotationQueries {
  const LocalChapterAnnotationQueries(this._content);

  final NovelContentService _content;

  @override
  Stream<List<ChapterHighlight>> watchHighlights(ChapterRef target) {
    final work = target.work;
    if (work.source != localSource || work.workId != _content.novelId) {
      throw StateError('chapter.work_mismatch');
    }
    return _content.watchChapterHighlights(target.chapterId);
  }
}
