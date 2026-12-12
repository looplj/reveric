// 职责: 校验伏笔的作品归属，区分直接保存、手动提交历史和 Agent 待审修改。
// 关联文件:
//   lib/shared/models/foreshadowing_edit.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/services/working_overlay.dart

import '../database/novel_content_database.dart'
    show WorkingChange, foreshadowingStatusPlanted;
import '../models/foreshadowing_edit.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';
import 'working_overlay.dart';

typedef ForeshadowingEditSource = ({
  String? sessionId,
  String? turnId,
  String toolName,
});

abstract interface class ForeshadowingCommands {
  Future<String> create(
    WorkRef work, {
    String? defaultTitle,
    String? title,
    String setup = '',
    String payoff = '',
    String status = foreshadowingStatusPlanted,
    String? setupChapterId,
    String? payoffChapterId,
    String? setupSceneId,
    String? payoffSceneId,
  });
  Future<void> update(ForeshadowingRef target, ForeshadowingEdit edit);
  Future<List<WorkingChange>> saveChanges(
    ForeshadowingRef target,
    ForeshadowingEdit edit, {
    ForeshadowingEditSource? agent,
  });
  Future<void> delete(ForeshadowingRef target);
}

final class LocalForeshadowingCommands implements ForeshadowingCommands {
  const LocalForeshadowingCommands(this._content, this._overlay);
  final NovelContentService _content;
  final WorkingOverlayService _overlay;

  void _check(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _content.novelId) {
      throw StateError('foreshadowing.work_mismatch');
    }
  }

  @override
  Future<String> create(
    WorkRef work, {
    String? defaultTitle,
    String? title,
    String setup = '',
    String payoff = '',
    String status = foreshadowingStatusPlanted,
    String? setupChapterId,
    String? payoffChapterId,
    String? setupSceneId,
    String? payoffSceneId,
  }) {
    _check(work);
    return _content.createForeshadowing(
      defaultTitle: defaultTitle,
      title: title,
      setup: setup,
      payoff: payoff,
      status: status,
      setupChapterId: setupChapterId,
      payoffChapterId: payoffChapterId,
      setupSceneId: setupSceneId,
      payoffSceneId: payoffSceneId,
    );
  }

  @override
  Future<void> update(ForeshadowingRef target, ForeshadowingEdit edit) {
    _check(target.work);
    return _content.updateForeshadowing(
      entryId: target.foreshadowingId,
      edit: edit,
    );
  }

  @override
  Future<List<WorkingChange>> saveChanges(
    ForeshadowingRef target,
    ForeshadowingEdit edit, {
    ForeshadowingEditSource? agent,
  }) {
    _check(target.work);
    return _overlay.saveForeshadowingChanges(
      target.foreshadowingId,
      edit,
      agent: agent,
    );
  }

  @override
  Future<void> delete(ForeshadowingRef target) {
    _check(target.work);
    return _content.deleteForeshadowing(target.foreshadowingId);
  }
}
