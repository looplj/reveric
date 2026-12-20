// 职责: 校验分镜编辑目标及归属，按提交字段执行片段变更并保留审阅历史。
// 关联文件:
//   lib/shared/services/storyboard/service.dart
//   lib/shared/services/storyboard/edit_orchestrator.dart
//   lib/shared/services/working_overlay.dart
//   lib/shared/providers/storyboard.dart

import '../../database/novel_content_database.dart';
import '../../models/optional.dart';
import '../../models/production/style.dart';
import '../../models/work_ref.dart';
import '../production/canvas_service.dart';
import '../novel_content.dart';
import '../working_overlay.dart';
import 'edit_orchestrator.dart';
import 'service.dart';

/// 仅收集本次编辑的字段。显式清空和未提供必须能区分。
final class ClipChanges {
  const ClipChanges({
    this.title = const Optional.absent(),
    this.prompt = const Optional.absent(),
    this.styleSelection = const Optional.absent(),
    this.providerId = const Optional.absent(),
    this.modelId = const Optional.absent(),
    this.referenceMode = const Optional.absent(),
    this.durationMs = const Optional.absent(),
    this.generateAudio = const Optional.absent(),
    this.ratio = const Optional.absent(),
    this.resolution = const Optional.absent(),
  });

  final Optional<String> title;
  final Optional<String> prompt;
  final Optional<String?> styleSelection;
  final Optional<String?> providerId;
  final Optional<String?> modelId;
  final Optional<String> referenceMode;
  final Optional<int?> durationMs;
  final Optional<bool?> generateAudio;
  final Optional<String> ratio;
  final Optional<String> resolution;

  Map<String, dynamic> _values() => {
    if (title case Present(:final value)) 'title': value,
    if (prompt case Present(:final value)) 'prompt': value,
    if (styleSelection case Present(:final value)) 'style_selection': value,
    if (providerId case Present(:final value)) 'provider_id': value,
    if (modelId case Present(:final value)) 'model_id': value,
    if (referenceMode case Present(:final value)) 'reference_mode': value,
    if (durationMs case Present(:final value)) 'duration_ms': value,
    if (generateAudio case Present(:final value)) 'generate_audio': value,
    if (ratio case Present(:final value)) 'ratio': value,
    if (resolution case Present(:final value)) 'resolution': value,
  };
}

abstract interface class StoryboardCommands {
  Future<ProductionClipRow> create(
    WorkRef work, {
    SceneRef? scene,
    EpisodeRef? episode,
    String kind = 'video',
    String? characterId,
    String? locationId,
    String? itemId,
    ClipChanges changes = const ClipChanges(),
    ShotEditOrigin origin = const ShotEditOrigin.manual(),
  });

  Future<ProductionClipRow> update(
    ProductionClipRef target, {
    required ClipChanges changes,
    Optional<SceneRef?> scene = const Optional.absent(),
    Optional<int?> sortOrder = const Optional.absent(),
    ShotEditOrigin origin = const ShotEditOrigin.manual(),
  });

  Future<ProductionClipRow> copy(
    ProductionClipRef target,
    SceneRef destination,
  );
  Future<void> reorder(SceneRef target, List<ProductionClipRef> ordered);
  Future<void> delete(ProductionClipRef target);
  Future<void> setErrorDismissed(ProductionClipRef target, bool dismissed);
}

final class LocalStoryboardCommands implements StoryboardCommands {
  const LocalStoryboardCommands(this._content, this._service, this._overlay);

  final NovelContentService _content;
  final StoryboardService _service;
  final WorkingOverlayService _overlay;

  void _check(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _content.novelId ||
        !identical(_service.database, _content.database)) {
      throw StateError('storyboard.work_mismatch');
    }
    _overlay.checkScreenplayOwner(_content);
  }

  @override
  Future<ProductionClipRow> create(
    WorkRef work, {
    SceneRef? scene,
    EpisodeRef? episode,
    String kind = 'video',
    String? characterId,
    String? locationId,
    String? itemId,
    ClipChanges changes = const ClipChanges(),
    ShotEditOrigin origin = const ShotEditOrigin.manual(),
  }) {
    _check(work);
    if (scene != null) {
      _check(scene.work);
    }
    if (episode != null) {
      _check(episode.work);
    }
    return StoryboardEditOrchestrator().create(
      service: _service,
      overlay: _overlay,
      sceneId: scene?.sceneId,
      episodeId: episode?.episodeId,
      values: {
        'kind': kind,
        'episode_id': ?episode?.episodeId,
        'character_id': ?characterId,
        'location_id': ?locationId,
        'item_id': ?itemId,
        ...changes._values(),
      },
      origin: origin,
    );
  }

  @override
  Future<ProductionClipRow> update(
    ProductionClipRef target, {
    required ClipChanges changes,
    Optional<SceneRef?> scene = const Optional.absent(),
    Optional<int?> sortOrder = const Optional.absent(),
    ShotEditOrigin origin = const ShotEditOrigin.manual(),
  }) {
    _check(target.work);
    if (scene case Present(value: final destination?)) {
      _check(destination.work);
    }
    return StoryboardEditOrchestrator().moveOrSave(
      service: _service,
      overlay: _overlay,
      shotId: target.clipId,
      values: {
        ...changes._values(),
        if (scene case Present(:final value)) 'scene_id': value?.sceneId,
        if (sortOrder case Present(:final value)) 'sort_order': value,
      },
      origin: origin,
    );
  }

  @override
  Future<ProductionClipRow> copy(
    ProductionClipRef target,
    SceneRef destination,
  ) {
    _check(target.work);
    _check(destination.work);
    return StoryboardEditOrchestrator().copy(
      service: _service,
      overlay: _overlay,
      shotId: target.clipId,
      sceneId: destination.sceneId,
    );
  }

  @override
  Future<void> reorder(SceneRef target, List<ProductionClipRef> ordered) {
    _check(target.work);
    for (final clip in ordered) {
      _check(clip.work);
    }
    return StoryboardEditOrchestrator().reorder(
      service: _service,
      overlay: _overlay,
      sceneId: target.sceneId,
      ordered: [for (final clip in ordered) clip.clipId],
    );
  }

  @override
  Future<void> delete(ProductionClipRef target) {
    _check(target.work);
    return _service.softDelete(target.clipId);
  }

  @override
  Future<void> setErrorDismissed(ProductionClipRef target, bool dismissed) {
    _check(target.work);
    return _service.setErrorDismissed(target.clipId, dismissed);
  }
}

/// 默认风格属于整部作品，片段可以明确禁用或恢复继承。
abstract interface class StoryboardStyleCommands {
  Future<void> setDefault(WorkRef work, ProductionStyleChoice style);
  Future<void> setClip(ProductionClipRef target, ProductionStyleChoice style);
}

final class LocalStoryboardStyleCommands implements StoryboardStyleCommands {
  const LocalStoryboardStyleCommands(this._canvas);

  final ProductionCanvasService _canvas;

  void _check(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _canvas.novelId) {
      throw StateError('storyboard.work_mismatch');
    }
  }

  @override
  Future<void> setDefault(WorkRef work, ProductionStyleChoice style) {
    _check(work);
    if (style is InheritedProductionStyle) {
      throw const StoryboardException('invalid_config');
    }
    return _canvas.setScreenplayStyle(
      style is NoProductionStyle ? null : style.stored,
    );
  }

  @override
  Future<void> setClip(ProductionClipRef target, ProductionStyleChoice style) {
    _check(target.work);
    return _canvas.setClipStyle(target.clipId, style);
  }
}
