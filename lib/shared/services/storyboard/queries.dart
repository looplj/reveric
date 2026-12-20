// 职责: 按作品身份读取分镜、独立片段、片段输入和制作设置。
// 关联文件:
//   lib/shared/providers/storyboard.dart
//   lib/shared/services/storyboard/service.dart
//   lib/shared/models/work_ref.dart

import '../../database/app_database.dart' show ProductionStyleRow;
import '../../database/novel_content_database.dart';
import '../../models/production/style.dart';
import '../production/canvas_service.dart';
import '../../models/work_ref.dart';
import 'service.dart';

abstract interface class StoryboardQueries {
  /// 分镜表只包含关联场次的镜头，按剧本顺序排列。
  Stream<List<ProductionClipRow>> watchShots(EpisodeRef target);
  Stream<ProductionClipRow?> watchClip(ProductionClipRef target);
  Future<ProductionClipRow?> getClip(ProductionClipRef target);

  /// Agent 列表还要包含未关联场次的独立片段。
  Future<List<ProductionClipRow>> episodeClips(EpisodeRef target);
  Future<List<ProductionClipRow>> sceneShots(
    SceneRef target, {
    String? episodeId,
  });
  Stream<ScreenplayRow?> watchSettings(WorkRef work);
}

final class LocalStoryboardQueries implements StoryboardQueries {
  const LocalStoryboardQueries(this._work, this._service);

  final WorkRef _work;
  final StoryboardService _service;

  StoryboardService _checked(WorkRef target) {
    if (target != _work || target.source != localSource) {
      throw StateError('storyboard.work_mismatch');
    }
    return _service;
  }

  @override
  Stream<List<ProductionClipRow>> watchShots(EpisodeRef target) =>
      _checked(target.work).watchShots(target.episodeId);

  @override
  Stream<ProductionClipRow?> watchClip(ProductionClipRef target) =>
      _checked(target.work).watchClip(target.clipId);

  @override
  Future<ProductionClipRow?> getClip(ProductionClipRef target) =>
      _checked(target.work).getShot(target.clipId);

  @override
  Future<List<ProductionClipRow>> episodeClips(EpisodeRef target) {
    final service = _checked(target.work);
    return service.database.transaction(() async {
      await service.requireEpisode(target.episodeId);
      return service.episodeClips(target.episodeId);
    });
  }

  @override
  Future<List<ProductionClipRow>> sceneShots(
    SceneRef target, {
    String? episodeId,
  }) {
    final service = _checked(target.work);
    return service.database.transaction(() async {
      final scene = await service.requireScene(target.sceneId);
      if (episodeId != null && episodeId != scene.episodeId) {
        throw const StoryboardException('source_missing');
      }
      return service.sceneShots(target.sceneId);
    });
  }

  @override
  Stream<ScreenplayRow?> watchSettings(WorkRef work) =>
      _checked(work).watchSettings();
}

/// 制作设置可以读取当前来源的风格目录；实际预设校验复用画布的生成规则。
abstract interface class StoryboardStyleQueries {
  Stream<List<ProductionStyleRow>> watchStyles(SourceRef source);
  Future<ProductionStyleRow?> getStyle(SourceRef source, String id);
  Future<ProductionStylePrompt> requireStyle(WorkRef work, String id);
}

final class LocalStoryboardStyleQueries implements StoryboardStyleQueries {
  const LocalStoryboardStyleQueries(this._canvas);

  final ProductionCanvasService _canvas;

  void _check(SourceRef source) {
    if (source != localSource) {
      throw StateError('workspace.source_unavailable');
    }
  }

  @override
  Stream<List<ProductionStyleRow>> watchStyles(SourceRef source) {
    _check(source);
    return _canvas.library.database.productionStyleDao.watchStyles();
  }

  @override
  Future<ProductionStyleRow?> getStyle(SourceRef source, String id) {
    _check(source);
    return _canvas.library.database.productionStyleDao.getStyle(id);
  }

  @override
  Future<ProductionStylePrompt> requireStyle(WorkRef work, String id) {
    _check(work.source);
    if (work.workId != _canvas.novelId) {
      throw StateError('storyboard.work_mismatch');
    }
    return _canvas.requireStyle(id);
  }
}
