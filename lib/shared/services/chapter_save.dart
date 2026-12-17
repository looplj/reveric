// 职责: 在同一内容库事务内按当前字段基线应用卷章编辑并记录手动或 Agent 历史。
// 关联文件:
//   lib/shared/services/working_overlay.dart
//   lib/shared/services/chapter_commands.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/history.json
//   assets/translations/zh-CN/history.json

part of 'working_overlay.dart';

const String chapterManualSaveMessage =
    'history.commit_message.manual_chapter_save';

extension ChapterSave on WorkingOverlayService {
  Future<List<WorkingChange>> saveChapterChanges(
    String id, {
    required NovelContentService owner,
    Optional<String> title = const Optional.absent(),
    Optional<String> outline = const Optional.absent(),
    Optional<String> content = const Optional.absent(),
    Optional<String> brief = const Optional.absent(),
    ({String? sessionId, String? turnId, String toolName})? agent,
    String? expectedText,
  }) => _writeWorkingChanges('chapters id=$id', () async {
    if (!identical(owner.database, _contentDatabase) ||
        !identical(_contentService.database, _contentDatabase) ||
        (_novelId != null && owner.novelId != _novelId) ||
        (_contentService.novelId != null &&
            owner.novelId != _contentService.novelId)) {
      throw StateError('chapter.work_mismatch');
    }
    final chapter = await _contentDatabase.chapterDao.getContentById(id);
    if (chapter == null) {
      throw StateError('chapter.unavailable');
    }
    if (chapter.isVolume && (content.isPresent || brief.isPresent)) {
      throw StateError('chapter.invalid_volume_field');
    }
    // 章节发布可能发生在工具解析和实际写入之间。发布后仅允许 Write 更新
    // 大纲和摘要；结构化分析字段通过单独的分析命令保存。
    if (agent != null &&
        chapter.isChapter &&
        chapter.stat == chapterStatPublished &&
        (agent.toolName != 'Write' || title.isPresent || content.isPresent)) {
      throw StateError('chapter.locked');
    }
    final kind = chapter.isVolume ? 'volume' : 'chapter';
    final path = '${kind}s/$id';
    final staged = <WorkingChange>[];
    for (final (field, previous, input) in [
      ('title', chapter.title ?? '', title),
      ('outline', chapter.outline, outline),
      ('content', chapter.content, content),
      ('brief', chapter.brief, brief),
    ]) {
      if (input is! Present<String>) {
        continue;
      }
      if (expectedText != null && previous != expectedText) {
        throw WorkingOverlayConflictException(
          resourcePath: '$path/$field',
          resourceId: id,
        );
      }
      final next = field == 'title' && agent == null
          ? input.value.trim()
          : input.value;
      if (previous == next) {
        continue;
      }
      staged.add(
        await _stageTextChangeInTransaction(
          resourcePath: '$path/$field',
          resourceType: '${kind}s',
          resourceId: id,
          field: field,
          oldText: previous,
          newText: next,
          source: agent == null
              ? workingChangeSourceManual
              : workingChangeSourceAi,
          sourceSessionId: agent?.sessionId,
          sourceTurnId: agent?.turnId,
          toolName: agent?.toolName,
          summary: agent == null
              ? 'Update $kind $field'
              : agent.toolName == 'Edit'
              ? 'AI edited $kind $field'
              : 'AI updated $kind $field',
        ),
      );
    }
    if (agent == null && staged.isNotEmpty) {
      await commitManualSave(
        manualChangeIds: [for (final change in staged) change.id],
        resourceScopes: [path],
        manualMessage: chapterManualSaveMessage,
      );
    }
    return staged;
  });
}
