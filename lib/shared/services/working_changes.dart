// 职责: 按来源和作品隔离待审阅改动、字段快照、接受与退回操作。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/working_overlay.dart
//   lib/shared/services/working_change_summary.dart
//   lib/shared/providers/novel_providers.dart

import '../database/novel_content_database.dart';
import '../models/novel_workspace.dart';
import '../models/work_ref.dart';
import 'working_change_summary.dart';
import 'working_overlay.dart';

abstract interface class WorkingChangeQueries {
  Stream<List<WorkingChange>> watchChanges(WorkRef work);
  Stream<List<WorkingChange>> watchSessionChanges(SessionRef session);
  Stream<List<WorkingFieldReview>> watchFieldReviews(
    WorkRef work,
    List<WorkingChange> changes,
  );
  Future<String?> getShotTitle(WorkRef work, String clipId);
}

final class LocalWorkingChangeQueries implements WorkingChangeQueries {
  const LocalWorkingChangeQueries(this._overlay);
  final WorkingOverlayService _overlay;

  WorkingOverlayService _checked(WorkRef work) {
    if (work.source != localSource || work.workId != _overlay.novelId) {
      throw StateError('working_changes.work_mismatch');
    }
    return _overlay;
  }

  @override
  Stream<List<WorkingChange>> watchChanges(WorkRef work) =>
      _checked(work).watchWorkingChanges();

  @override
  Stream<List<WorkingChange>> watchSessionChanges(SessionRef session) =>
      _checked(session.work).watchSessionChanges(session.sessionId);

  @override
  Stream<List<WorkingFieldReview>> watchFieldReviews(
    WorkRef work,
    List<WorkingChange> changes,
  ) => _checked(work).watchFieldReviews(changes);

  @override
  Future<String?> getShotTitle(WorkRef work, String clipId) =>
      _checked(work).getShotTitle(clipId);
}

abstract interface class WorkingChangeCommands {
  Future<String?> accept(WorkRef work, List<String> ids);
  Future<String?> commitSession(
    SessionRef session, {
    Set<String>? sourceTurnIds,
  });
  Future<TurnRollbackResult> rollbackFields(
    WorkRef work,
    List<WorkingFieldReview> reviews,
  );
  Future<RollbackChangeResult> rollbackFieldLines(
    WorkRef work,
    WorkingFieldReview review,
    Set<String> rejectedLineKeys,
  );
  Future<void> saveDescription(WorkRef work, String oldText, String newText);
}

final class LocalWorkingChangeCommands implements WorkingChangeCommands {
  const LocalWorkingChangeCommands(this._overlay);
  final WorkingOverlayService _overlay;

  WorkingOverlayService _checked(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _overlay.novelId) {
      throw StateError('working_changes.work_mismatch');
    }
    return _overlay;
  }

  @override
  Future<String?> accept(WorkRef work, List<String> ids) =>
      _checked(work).commitWorkingChanges(
        ids,
        source: workingChangeSourceAi,
        message: 'history.commit_message.accept_all_pending_ai_changes',
      );

  @override
  Future<String?> commitSession(
    SessionRef session, {
    Set<String>? sourceTurnIds,
  }) => _checked(session.work).commitActiveAiChangesForSession(
    session.sessionId,
    sourceTurnIds: sourceTurnIds,
    message: 'history.commit_message.auto_commit_ai_changes',
  );

  @override
  Future<TurnRollbackResult> rollbackFields(
    WorkRef work,
    List<WorkingFieldReview> reviews,
  ) {
    final overlay = _checked(work);
    if (reviews.any((review) => review.work != work)) {
      throw StateError('working_changes.work_mismatch');
    }
    return overlay.rollbackFields(reviews);
  }

  @override
  Future<RollbackChangeResult> rollbackFieldLines(
    WorkRef work,
    WorkingFieldReview review,
    Set<String> rejectedLineKeys,
  ) {
    final overlay = _checked(work);
    if (review.work != work) {
      throw StateError('working_changes.work_mismatch');
    }
    return overlay.rollbackFieldLines(review, rejectedLineKeys);
  }

  @override
  Future<void> saveDescription(
    WorkRef work,
    String oldText,
    String newText,
  ) async {
    final overlay = _checked(work);
    final resourcePath = NovelWorkspaceSection.novel_description.aiResourcePath(
      itemId: work.workId,
    )!;
    final change = await overlay.stageTextChange(
      resourcePath: resourcePath,
      resourceType: 'novel',
      resourceId: work.workId,
      field: 'description',
      oldText: oldText,
      newText: newText,
      source: workingChangeSourceManual,
      summary: 'Update novel description',
    );
    await overlay.commitManualSave(
      manualChangeIds: [change.id],
      resourceScopes: [resourcePath],
      manualMessage: 'history.commit_message.manual_novel_description_save',
    );
  }
}
