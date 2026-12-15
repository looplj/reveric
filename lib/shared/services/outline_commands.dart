// 职责: 限制小说大纲写入的来源与作品归属，保存编辑差异和 Agent 待审字段。
// 关联文件:
//   lib/shared/models/outline_edit.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/services/working_overlay.dart
//   lib/shared/providers/outline_providers.dart

import '../database/novel_content_database.dart' show WorkingChange;
import '../models/outline_draft.dart';
import '../models/outline_edit.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';
import 'working_overlay.dart';

typedef OutlineFieldChange = ({
  String field,
  String oldText,
  String newText,
  String summary,
});

abstract interface class OutlineCommands {
  Future<String> create(
    WorkRef work, {
    String? defaultTitle,
    String content = '',
    String status = outlineStatusPending,
    int startChapterNum = 1,
    List<OutlineBeatDraft> beats = const [],
  });
  OutlineBeatDraft newBeat(WorkRef work);
  Future<OutlineDraft> update(OutlineRef target, OutlineEdit edit);
  Future<void> delete(OutlineRef target);
  Future<List<WorkingChange>> stageChanges(
    OutlineRef target,
    List<OutlineFieldChange> changes, {
    required String toolName,
    String? sessionId,
    String? turnId,
  });
}

final class LocalOutlineCommands implements OutlineCommands {
  const LocalOutlineCommands(this._content, this._overlay);
  final NovelContentService _content;
  final WorkingOverlayService _overlay;

  void _check(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _content.novelId) {
      throw StateError('outline.work_mismatch');
    }
  }

  @override
  Future<String> create(
    WorkRef work, {
    String? defaultTitle,
    String content = '',
    String status = outlineStatusPending,
    int startChapterNum = 1,
    List<OutlineBeatDraft> beats = const [],
  }) {
    _check(work);
    return _content.outlineService.createOutline(
      defaultTitle: defaultTitle,
      content: content,
      status: status,
      startChapterNum: startChapterNum,
      beats: beats,
    );
  }

  @override
  OutlineBeatDraft newBeat(WorkRef work) {
    _check(work);
    return _content.outlineService.createBeatDraft();
  }

  @override
  Future<OutlineDraft> update(OutlineRef target, OutlineEdit edit) {
    _check(target.work);
    return _content.outlineService.updateOutline(target.documentId, edit);
  }

  @override
  Future<void> delete(OutlineRef target) {
    _check(target.work);
    return _content.outlineService.deleteOutline(target.documentId);
  }

  @override
  Future<List<WorkingChange>> stageChanges(
    OutlineRef target,
    List<OutlineFieldChange> changes, {
    required String toolName,
    String? sessionId,
    String? turnId,
  }) {
    _check(target.work);
    final id = target.documentId;
    return _overlay.stageTextChangesAtomically(
      changes: [
        for (final change in changes)
          WorkingTextChangeRequest(
            resourcePath: 'outlines/$id/${change.field}',
            resourceType: 'outlines',
            resourceId: id,
            field: change.field,
            oldText: change.oldText,
            expectedCurrentText: change.oldText,
            newText: change.newText,
            summary: change.summary,
          ),
      ],
      source: workingChangeSourceAi,
      toolName: toolName,
      sourceSessionId: sessionId,
      sourceTurnId: turnId,
    );
  }
}

/// 由编辑页持有，按保存队列顺序推进基线。离页时仍然绑定原来的文档。
final class OutlineEditSession {
  OutlineEditSession(WorkRef work, OutlineDraft initial)
    : target = (work: work, documentId: initial.documentId),
      _baseline = initial;

  final OutlineRef target;
  OutlineDraft _baseline;

  Future<OutlineDraft> save(
    OutlineCommands commands,
    OutlineDraft draft,
  ) async {
    final edit = OutlineEdit.between(_baseline, draft);
    final saved = await commands.update(target, edit);
    // 入队中的后续输入基于本地草稿；标题去重等规范化结果不能被误判为新编辑。
    _baseline = draft;
    return saved;
  }
}
