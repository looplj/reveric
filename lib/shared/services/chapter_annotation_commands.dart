// 职责: 按来源、作品和章节校验批注编辑、选区高亮与配色命令。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/providers/chapter_highlight_provider.dart

import '../models/optional.dart';
import '../models/work_ref.dart';
import '../utils/chapter_highlight_anchor.dart';
import 'novel_content.dart';

abstract interface class ChapterAnnotationCommands {
  Future<String> createComment(
    ChapterRef target, {
    required int start,
    required int end,
    required String quote,
    required String content,
  });
  Future<void> updateComment(
    ChapterRef target, {
    required String commentId,
    Optional<String> content = const Optional.absent(),
    Optional<bool> resolved = const Optional.absent(),
  });
  Future<void> deleteComment(ChapterRef target, {required String commentId});
  Future<void> writeHighlight(
    ChapterRef target, {
    required String expectedContent,
    required ChapterHighlightRange selection,
    bool clear = false,
  });
  Future<void> setHighlightColor(
    ChapterRef target, {
    required String highlightId,
    required int? colorArgb,
  });
}

final class LocalChapterAnnotationCommands
    implements ChapterAnnotationCommands {
  const LocalChapterAnnotationCommands(this._content);

  final NovelContentService _content;

  void _check(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _content.novelId) {
      throw StateError('chapter.work_mismatch');
    }
  }

  @override
  Future<String> createComment(
    ChapterRef target, {
    required int start,
    required int end,
    required String quote,
    required String content,
  }) {
    _check(target.work);
    return _content.createChapterComment(
      chapterId: target.chapterId,
      start: start,
      end: end,
      quote: quote,
      content: content,
    );
  }

  @override
  Future<void> updateComment(
    ChapterRef target, {
    required String commentId,
    Optional<String> content = const Optional.absent(),
    Optional<bool> resolved = const Optional.absent(),
  }) {
    _check(target.work);
    return _content.updateChapterComment(
      chapterId: target.chapterId,
      commentId: commentId,
      content: content,
      resolved: resolved,
    );
  }

  @override
  Future<void> deleteComment(ChapterRef target, {required String commentId}) {
    _check(target.work);
    return _content.deleteChapterComment(
      chapterId: target.chapterId,
      commentId: commentId,
    );
  }

  @override
  Future<void> writeHighlight(
    ChapterRef target, {
    required String expectedContent,
    required ChapterHighlightRange selection,
    bool clear = false,
  }) {
    _check(target.work);
    return _content.writeChapterHighlight(
      chapterId: target.chapterId,
      expectedContent: expectedContent,
      selection: selection,
      clear: clear,
    );
  }

  @override
  Future<void> setHighlightColor(
    ChapterRef target, {
    required String highlightId,
    required int? colorArgb,
  }) {
    _check(target.work);
    return _content.setChapterHighlightColor(
      chapterId: target.chapterId,
      highlightId: highlightId,
      colorArgb: colorArgb,
    );
  }
}
