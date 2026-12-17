// 职责: 按作品校验分集大纲与节拍操作，手动保存与 Agent 写入沿用同一份审阅历史。
// 关联文件:
//   lib/shared/services/screenplay_outline_save.dart
//   lib/shared/services/screenplay_service.dart
//   lib/shared/services/working_overlay.dart
//   lib/shared/providers/screenplay_outline_providers.dart

import '../database/novel_content_database.dart';
import '../models/optional.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';
import 'screenplay_outline_save.dart';
import 'working_overlay.dart';

abstract interface class ScreenplayOutlineCommands {
  Future<bool> saveEpisodeOutline(EpisodeRef target, String outline);
  Future<WorkingChange> stageEpisodeOutline(
    EpisodeRef target, {
    required String expectedText,
    required String outline,
    required String sessionId,
    required String? turnId,
    required String toolName,
  });
  Future<String> createBeat(
    EpisodeRef target, {
    required String screenplayId,
    required int actNumber,
    String title = '',
    String description = '',
    String? beforeBeatId,
    String? afterBeatId,
  });
  Future<void> updateBeat(
    BeatRef target, {
    Optional<String> title = const Optional.absent(),
    Optional<String> description = const Optional.absent(),
  });
  Future<void> moveBeatBefore(BeatRef target, String anchorBeatId);
  Future<void> moveBeatAfter(BeatRef target, String anchorBeatId);
  Future<void> moveBeatToActEnd(BeatRef target, int actNumber);
  Future<void> deleteBeat(BeatRef target);
}

final class LocalScreenplayOutlineCommands
    implements ScreenplayOutlineCommands {
  const LocalScreenplayOutlineCommands(this._content, this._overlay);

  final NovelContentService _content;
  final WorkingOverlayService _overlay;

  void _check(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _content.novelId) {
      throw StateError('screenplay.work_mismatch');
    }
  }

  @override
  Future<bool> saveEpisodeOutline(EpisodeRef target, String outline) {
    _check(target.work);
    _overlay.checkScreenplayOwner(_content);
    return commitEpisodeOutlineManualSave(
      _overlay,
      _content.database,
      episodeId: target.episodeId,
      newOutline: outline,
    );
  }

  @override
  Future<WorkingChange> stageEpisodeOutline(
    EpisodeRef target, {
    required String expectedText,
    required String outline,
    required String sessionId,
    required String? turnId,
    required String toolName,
  }) {
    _check(target.work);
    _overlay.checkScreenplayOwner(_content);
    return _overlay.stageTextChange(
      resourcePath: 'episodes/${target.episodeId}/outline',
      resourceType: workingChangeResourceTypeScreenplayEpisodes,
      resourceId: target.episodeId,
      field: 'outline',
      oldText: expectedText,
      newText: outline,
      source: workingChangeSourceAi,
      sourceSessionId: sessionId,
      sourceTurnId: turnId,
      toolName: toolName,
      summary: 'Update screenplay episode outline',
      expectedCurrentText: expectedText,
    );
  }

  @override
  Future<String> createBeat(
    EpisodeRef target, {
    required String screenplayId,
    required int actNumber,
    String title = '',
    String description = '',
    String? beforeBeatId,
    String? afterBeatId,
  }) {
    _check(target.work);
    return _content.screenplayService.createBeat(
      screenplayId: screenplayId,
      episodeId: target.episodeId,
      actNumber: actNumber,
      title: title,
      description: description,
      beforeBeatId: beforeBeatId,
      afterBeatId: afterBeatId,
    );
  }

  @override
  Future<void> updateBeat(
    BeatRef target, {
    Optional<String> title = const Optional.absent(),
    Optional<String> description = const Optional.absent(),
  }) {
    _check(target.work);
    return _content.screenplayService.updateBeat(
      beatId: target.beatId,
      title: title,
      description: description,
    );
  }

  @override
  Future<void> moveBeatBefore(BeatRef target, String anchorBeatId) {
    _check(target.work);
    return _content.screenplayService.moveBeatBefore(
      target.beatId,
      anchorBeatId,
    );
  }

  @override
  Future<void> moveBeatAfter(BeatRef target, String anchorBeatId) {
    _check(target.work);
    return _content.screenplayService.moveBeatAfter(
      target.beatId,
      anchorBeatId,
    );
  }

  @override
  Future<void> moveBeatToActEnd(BeatRef target, int actNumber) {
    _check(target.work);
    return _content.screenplayService.moveBeatToActEnd(
      target.beatId,
      actNumber,
    );
  }

  @override
  Future<void> deleteBeat(BeatRef target) {
    _check(target.work);
    return _content.screenplayService.deleteBeat(target.beatId);
  }
}
