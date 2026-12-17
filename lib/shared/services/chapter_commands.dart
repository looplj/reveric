// 职责: 以作品及章节身份校验目录操作、手动编辑、Agent 修改和批量排版。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/services/chapter_save.dart
//   lib/shared/services/chapter_format_all.dart
//   lib/shared/providers/chapter_providers.dart

import '../database/novel_content_database.dart';
import '../models/optional.dart';
import '../models/work_ref.dart';
import 'chapter_format_all.dart' as formatting;
import 'novel_content.dart';
import 'working_overlay.dart';

typedef ChapterEditSource = ({
  String? sessionId,
  String? turnId,
  String toolName,
});

abstract interface class ChapterCommands {
  Future<String> createChapter(
    WorkRef work, {
    required String title,
    String type = nodeTypeChapter,
    String? parentId,
    String outline = '',
    String content = '',
    String brief = '',
  });
  Future<String> createVolume(
    WorkRef work, {
    required String title,
    String? description,
  });
  Future<void> renameVolume(ChapterRef target, String title);
  Future<void> moveToVolume(ChapterRef target, String volumeId);
  Future<void> moveOutOfVolume(ChapterRef target);
  Future<void> moveSiblingToPosition(ChapterRef target, int newPosition);
  Future<void> updateChapterNodeType(ChapterRef target, String type);
  Future<void> updateChapterStat(ChapterRef target, {required String stat});
  Future<void> deleteChapter(ChapterRef target);
  Future<List<WorkingChange>> saveChapterChanges(
    ChapterRef target, {
    Optional<String> title = const Optional.absent(),
    Optional<String> outline = const Optional.absent(),
    Optional<String> content = const Optional.absent(),
    Optional<String> brief = const Optional.absent(),
    ChapterEditSource? agent,
    String? expectedText,
  });
  Future<void> updateChapterAnalysis(
    ChapterRef target, {
    Optional<int?> tension = const Optional.absent(),
    Optional<List<String>> emotion = const Optional.absent(),
    Optional<List<Map<String, dynamic>>> events = const Optional.absent(),
  });
  Future<int> formatAllChapterContents(
    WorkRef work, {
    required List<String> chapterIds,
    int indentCount = 2,
    bool blankLineBetweenParagraphs = true,
    bool allowSpaces = true,
    void Function(int done, int total)? onProgress,
  });
}

final class LocalChapterCommands implements ChapterCommands {
  const LocalChapterCommands(this._content, this._overlay);

  final NovelContentService _content;
  final WorkingOverlayService _overlay;

  void _check(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _content.novelId) {
      throw StateError('chapter.work_mismatch');
    }
  }

  @override
  Future<String> createChapter(
    WorkRef work, {
    required String title,
    String type = nodeTypeChapter,
    String? parentId,
    String outline = '',
    String content = '',
    String brief = '',
  }) {
    _check(work);
    return _content.createChapter(
      title: title,
      type: type,
      parentId: parentId,
      outline: outline,
      content: content,
      brief: brief,
    );
  }

  @override
  Future<String> createVolume(
    WorkRef work, {
    required String title,
    String? description,
  }) {
    _check(work);
    return _content.createVolume(title: title, description: description);
  }

  @override
  Future<void> renameVolume(ChapterRef target, String title) {
    _check(target.work);
    return _content.renameVolume(target.chapterId, title);
  }

  @override
  Future<void> moveToVolume(ChapterRef target, String volumeId) {
    _check(target.work);
    return _content.moveToVolume(target.chapterId, volumeId);
  }

  @override
  Future<void> moveOutOfVolume(ChapterRef target) {
    _check(target.work);
    return _content.moveOutOfVolume(target.chapterId);
  }

  @override
  Future<void> moveSiblingToPosition(ChapterRef target, int newPosition) {
    _check(target.work);
    return _content.moveSiblingToPosition(target.chapterId, newPosition);
  }

  @override
  Future<void> updateChapterNodeType(ChapterRef target, String type) {
    _check(target.work);
    return _content.updateChapterNodeType(target.chapterId, type);
  }

  @override
  Future<void> updateChapterStat(ChapterRef target, {required String stat}) {
    _check(target.work);
    return _content.updateChapterStat(chapterId: target.chapterId, stat: stat);
  }

  @override
  Future<void> deleteChapter(ChapterRef target) {
    _check(target.work);
    return _content.deleteChapter(target.chapterId);
  }

  @override
  Future<List<WorkingChange>> saveChapterChanges(
    ChapterRef target, {
    Optional<String> title = const Optional.absent(),
    Optional<String> outline = const Optional.absent(),
    Optional<String> content = const Optional.absent(),
    Optional<String> brief = const Optional.absent(),
    ChapterEditSource? agent,
    String? expectedText,
  }) {
    _check(target.work);
    return _overlay.saveChapterChanges(
      target.chapterId,
      owner: _content,
      title: title,
      outline: outline,
      content: content,
      brief: brief,
      agent: agent,
      expectedText: expectedText,
    );
  }

  @override
  Future<void> updateChapterAnalysis(
    ChapterRef target, {
    Optional<int?> tension = const Optional.absent(),
    Optional<List<String>> emotion = const Optional.absent(),
    Optional<List<Map<String, dynamic>>> events = const Optional.absent(),
  }) {
    _check(target.work);
    return _content.updateChapterAnalysis(
      chapterId: target.chapterId,
      tension: tension,
      emotion: emotion,
      events: events,
    );
  }

  @override
  Future<int> formatAllChapterContents(
    WorkRef work, {
    required List<String> chapterIds,
    int indentCount = 2,
    bool blankLineBetweenParagraphs = true,
    bool allowSpaces = true,
    void Function(int done, int total)? onProgress,
  }) {
    _check(work);
    return formatting.formatAllChapterContents(
      contentService: _content,
      chapterIds: List.unmodifiable(chapterIds),
      indentCount: indentCount,
      blankLineBetweenParagraphs: blankLineBetweenParagraphs,
      allowSpaces: allowSpaces,
      onProgress: onProgress,
    );
  }
}
