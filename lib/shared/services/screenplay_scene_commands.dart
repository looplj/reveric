// 职责: 按作品、分集和场次校验结构操作、正文编辑与 Agent 审阅变更。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/screenplay_service.dart
//   lib/shared/services/screenplay_create_orchestrator.dart
//   lib/shared/services/screenplay_edit_orchestrator.dart
//   lib/shared/providers/screenplay_scene_providers.dart

import '../database/novel_content_database.dart';
import '../models/optional.dart';
import '../models/screenplay.dart';
import '../models/screenplay_document.dart';
import '../models/screenplay_element.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';
import 'screenplay_create_orchestrator.dart';
import 'screenplay_edit_orchestrator.dart';
import 'screenplay_service.dart';
import 'working_overlay.dart';

abstract interface class ScreenplaySceneCommands {
  Future<String> createScene(
    EpisodeRef target, {
    required String screenplayId,
    String? beatId,
    String? interiorExterior,
    String? locationId,
    String timeLabel = '',
    String synopsis = '',
    String title = '',
    List<String>? emotion,
    List<Map<String, dynamic>>? events,
    String stage = screenplayStageDraft,
  });

  Future<String> createSceneWithHistory(
    EpisodeRef target, {
    required String screenplayId,
    required String stage,
    required String timeLabel,
    required String synopsis,
    required Future<void> Function(String sceneId) stageCreateChange,
    String title = '',
    List<String>? emotion,
    List<Map<String, dynamic>>? events,
    String? beatId,
    String? locationId,
    String? interiorExterior,
    String? beforeSceneId,
    String? afterSceneId,
    List<String>? cast,
    List<ScreenplayElement>? elements,
  });

  Future<void> updateScene(
    SceneRef target, {
    Optional<String?> beatId = const Optional.absent(),
    Optional<String?> interiorExterior = const Optional.absent(),
    Optional<String?> locationId = const Optional.absent(),
    Optional<String> timeLabel = const Optional.absent(),
    Optional<String> synopsis = const Optional.absent(),
    Optional<String> title = const Optional.absent(),
    Optional<List<String>?> emotion = const Optional.absent(),
    Optional<List<Map<String, dynamic>>?> events = const Optional.absent(),
    Optional<String> stage = const Optional.absent(),
  });

  Future<void> moveSceneBefore(SceneRef target, String anchorSceneId);

  Future<void> moveSceneAfter(SceneRef target, String anchorSceneId);

  Future<void> moveSceneToEpisodeEnd(SceneRef target, String episodeId);

  Future<void> deleteScene(SceneRef target);

  Future<void> replaceCast(
    SceneRef target, {
    required List<String> characterIds,
  });

  Future<ScreenplayElementWriteResult> writeElements(
    SceneRef target, {
    required List<ScreenplayElement> elements,
  });

  Future<void> deleteElement(SceneRef target, {required String elementId});

  Future<WorkingChange> stageSceneChange(
    SceneRef target, {
    required String field,
    required String expectedText,
    required String text,
    required String sessionId,
    required String? turnId,
    required String toolName,
  });

  Future<void> validateDocument(
    EpisodeRef episode, {
    required ScreenplayDocument baseline,
    required ScreenplayDocument target,
  });

  Future<ScreenplayDocumentSaveResult> saveDocument(
    EpisodeRef episode, {
    required ScreenplayDocument baseline,
    required ScreenplayDocument target,
  });
}

final class LocalScreenplaySceneCommands implements ScreenplaySceneCommands {
  const LocalScreenplaySceneCommands(this._content, this._overlay);

  final NovelContentService _content;
  final WorkingOverlayService _overlay;

  ScreenplayService _checked(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _content.novelId) {
      throw StateError('screenplay.work_mismatch');
    }
    return _content.screenplayService;
  }

  @override
  Future<String> createScene(
    EpisodeRef target, {
    required String screenplayId,
    String? beatId,
    String? interiorExterior,
    String? locationId,
    String timeLabel = '',
    String synopsis = '',
    String title = '',
    List<String>? emotion,
    List<Map<String, dynamic>>? events,
    String stage = screenplayStageDraft,
  }) => _checked(target.work).createScene(
    screenplayId: screenplayId,
    episodeId: target.episodeId,
    beatId: beatId,
    interiorExterior: interiorExterior,
    locationId: locationId,
    timeLabel: timeLabel,
    synopsis: synopsis,
    title: title,
    emotion: emotion,
    events: events,
    stage: stage,
  );

  @override
  Future<String> createSceneWithHistory(
    EpisodeRef target, {
    required String screenplayId,
    required String stage,
    required String timeLabel,
    required String synopsis,
    required Future<void> Function(String sceneId) stageCreateChange,
    String title = '',
    List<String>? emotion,
    List<Map<String, dynamic>>? events,
    String? beatId,
    String? locationId,
    String? interiorExterior,
    String? beforeSceneId,
    String? afterSceneId,
    List<String>? cast,
    List<ScreenplayElement>? elements,
  }) {
    final service = _checked(target.work);
    _overlay.checkScreenplayOwner(_content);
    return ScreenplayCreateOrchestrator().createScene(
      database: _content.database,
      service: service,
      screenplayId: screenplayId,
      episodeId: target.episodeId,
      stage: stage,
      timeLabel: timeLabel,
      synopsis: synopsis,
      stageCreateChange: stageCreateChange,
      title: title,
      emotion: emotion,
      events: events,
      beatId: beatId,
      locationId: locationId,
      interiorExterior: interiorExterior,
      beforeSceneId: beforeSceneId,
      afterSceneId: afterSceneId,
      cast: cast,
      elements: elements,
    );
  }

  @override
  Future<void> updateScene(
    SceneRef target, {
    Optional<String?> beatId = const Optional.absent(),
    Optional<String?> interiorExterior = const Optional.absent(),
    Optional<String?> locationId = const Optional.absent(),
    Optional<String> timeLabel = const Optional.absent(),
    Optional<String> synopsis = const Optional.absent(),
    Optional<String> title = const Optional.absent(),
    Optional<List<String>?> emotion = const Optional.absent(),
    Optional<List<Map<String, dynamic>>?> events = const Optional.absent(),
    Optional<String> stage = const Optional.absent(),
  }) => _checked(target.work).updateScene(
    sceneId: target.sceneId,
    beatId: beatId,
    interiorExterior: interiorExterior,
    locationId: locationId,
    timeLabel: timeLabel,
    synopsis: synopsis,
    title: title,
    emotion: emotion,
    events: events,
    stage: stage,
  );

  @override
  Future<void> moveSceneBefore(SceneRef target, String anchorSceneId) =>
      _checked(target.work).moveSceneBefore(target.sceneId, anchorSceneId);

  @override
  Future<void> moveSceneAfter(SceneRef target, String anchorSceneId) =>
      _checked(target.work).moveSceneAfter(target.sceneId, anchorSceneId);

  @override
  Future<void> moveSceneToEpisodeEnd(SceneRef target, String episodeId) =>
      _checked(target.work).moveSceneToEpisodeEnd(target.sceneId, episodeId);

  @override
  Future<void> deleteScene(SceneRef target) =>
      _checked(target.work).deleteScene(target.sceneId);

  @override
  Future<void> replaceCast(
    SceneRef target, {
    required List<String> characterIds,
  }) => _checked(target.work).replaceCast(
    sceneId: target.sceneId,
    characterIds: List.unmodifiable(characterIds),
  );

  @override
  Future<ScreenplayElementWriteResult> writeElements(
    SceneRef target, {
    required List<ScreenplayElement> elements,
  }) => _checked(target.work).writeElements(
    sceneId: target.sceneId,
    elements: List.unmodifiable(elements),
  );

  @override
  Future<void> deleteElement(SceneRef target, {required String elementId}) =>
      _checked(
        target.work,
      ).deleteElement(sceneId: target.sceneId, elementId: elementId);

  @override
  Future<WorkingChange> stageSceneChange(
    SceneRef target, {
    required String field,
    required String expectedText,
    required String text,
    required String sessionId,
    required String? turnId,
    required String toolName,
  }) {
    _checked(target.work);
    _overlay.checkScreenplayOwner(_content);
    return _overlay.stageTextChange(
      resourcePath: 'scenes/${target.sceneId}/$field',
      resourceType: workingChangeResourceTypeScreenplayScenes,
      resourceId: target.sceneId,
      field: field,
      oldText: expectedText,
      newText: text,
      source: workingChangeSourceAi,
      sourceSessionId: sessionId,
      sourceTurnId: turnId,
      toolName: toolName,
      summary: 'Update screenplay scene $field',
      expectedCurrentText: expectedText,
    );
  }

  ScreenplayService _documentService(
    EpisodeRef episode,
    ScreenplayDocument baseline,
    ScreenplayDocument target,
  ) {
    final service = _checked(episode.work);
    if (baseline.episodeId != episode.episodeId ||
        target.episodeId != episode.episodeId) {
      throw StateError('screenplay.episode_mismatch');
    }
    return service;
  }

  @override
  Future<void> validateDocument(
    EpisodeRef episode, {
    required ScreenplayDocument baseline,
    required ScreenplayDocument target,
  }) {
    final service = _documentService(episode, baseline, target);
    return _content.database.transaction(() async {
      await service.validateDocumentBaseline(baseline, target);
    });
  }

  @override
  Future<ScreenplayDocumentSaveResult> saveDocument(
    EpisodeRef episode, {
    required ScreenplayDocument baseline,
    required ScreenplayDocument target,
  }) {
    final service = _documentService(episode, baseline, target);
    _overlay.checkScreenplayOwner(_content);
    return ScreenplayEditOrchestrator().save(
      database: _content.database,
      service: service,
      overlay: _overlay,
      baseline: baseline,
      target: target,
    );
  }
}
