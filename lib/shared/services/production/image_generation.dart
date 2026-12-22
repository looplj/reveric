// 职责: 将制片图片的预览、提交、历史和结果操作绑定到发起作品与片段。
// 关联文件:
//   lib/shared/services/production/image_generate_orchestrator.dart
//   lib/shared/services/production/image_service.dart
//   lib/shared/services/production/generation_tasks.dart
//   lib/shared/widgets/production/image_submit.dart
//   lib/shared/services/ai/media/production.dart

import '../../database/app_database.dart' show GenerationKind, GenerationTask;
import '../../database/novel_content_database.dart';
import '../../models/work_ref.dart';
import '../storyboard/service.dart';
import 'canvas_service.dart';
import 'generation_tasks.dart';
import 'image_generate_orchestrator.dart';
import 'image_service.dart';
import 'inputs.dart';

abstract interface class ImageGenerationQueries {
  Future<ProductionImagePreview> preview(String nodeId);
  Stream<List<GenerationTask>> watchSource(String clipId);
  Future<GenerationTask> requireRun(String clipId, String taskId);
}

abstract interface class ImageGenerationCommands {
  Future<String> submit(
    ProductionImagePreview preview, {
    Future<void> Function(String)? onPrepared,
    void Function(String diagnostic, String? code)? onFailure,
  });
  Future<void> cancel(String clipId, String taskId);
  Future<void> retrySaveOutput(String clipId, String taskId);
  Future<void> adopt(
    ProductionInputTarget target,
    String taskId, {
    String? assetId,
  });
}

void _checkWork(ProductionCanvasService canvas, WorkRef work) {
  if (work != localWorkRef(canvas.novelId)) {
    throw StateError('production_canvas.work_mismatch');
  }
}

Future<GenerationTask> _imageTask(
  ProductionCanvasService canvas,
  String clipId,
  String taskId,
) async {
  final task = await canvas.generationTasks.get(
    taskId,
    clipId: clipId,
    kind: GenerationKind.image,
  );
  if (task == null) {
    throw const StoryboardException('source_missing');
  }
  return task;
}

final class LocalImageGenerationQueries implements ImageGenerationQueries {
  LocalImageGenerationQueries(this._canvas, WorkRef work) {
    _checkWork(_canvas, work);
  }

  final ProductionCanvasService _canvas;

  @override
  Future<ProductionImagePreview> preview(String nodeId) =>
      ProductionImageGenerateOrchestrator().preview(_canvas, nodeId);

  @override
  Stream<List<GenerationTask>> watchSource(String clipId) => _canvas
      .generationTasks
      .watchSource(clipId)
      .map(
        (rows) => rows
            .where((task) => task.kind == GenerationKind.image)
            .toList(growable: false),
      );

  @override
  Future<GenerationTask> requireRun(String clipId, String taskId) =>
      _imageTask(_canvas, clipId, taskId);
}

final class LocalImageGenerationCommands implements ImageGenerationCommands {
  LocalImageGenerationCommands(this._canvas, WorkRef work, this._jobs) {
    _checkWork(_canvas, work);
    if (!identical(_canvas.library.database, _jobs.database)) {
      throw StateError('production_canvas.work_mismatch');
    }
  }

  final ProductionCanvasService _canvas;
  final ImageTaskService _jobs;

  Future<void> _checkTarget(ProductionInputTarget target) async {
    _checkWork(_canvas, target.canvas.work);
    final node = await _canvas.requireNode(target.nodeId);
    if (node.canvasId != target.canvas.canvasId ||
        node.clipId != target.clipId ||
        node.type != canvasNodeTypeImage) {
      throw const StoryboardException('source_missing');
    }
  }

  @override
  Future<String> submit(
    ProductionImagePreview preview, {
    Future<void> Function(String)? onPrepared,
    void Function(String diagnostic, String? code)? onFailure,
  }) async {
    // 审批后沿用冻结请求，只复核节点归属和素材权限，不重新编译提示词。
    await _checkTarget(preview.target);
    for (final reference in preview.request.references) {
      await _canvas.requireAsset(
        reference.assetId,
        type: 'image',
        checkFile: false,
      );
    }
    return _jobs.submit(
      novelId: preview.novelId,
      sourceType: preview.sourceType,
      sourceId: preview.sourceId,
      request: preview.request,
      onPrepared: onPrepared,
      onFailure: onFailure,
    );
  }

  @override
  Future<void> cancel(String clipId, String taskId) async {
    await _imageTask(_canvas, clipId, taskId);
    await _jobs.cancel(taskId);
  }

  @override
  Future<void> retrySaveOutput(String clipId, String taskId) async {
    await _imageTask(_canvas, clipId, taskId);
    await _jobs.retrySaveOutput(taskId);
  }

  @override
  Future<void> adopt(
    ProductionInputTarget target,
    String taskId, {
    String? assetId,
  }) async {
    _checkWork(_canvas, target.canvas.work);
    return _canvas.adoptGenerated(
      target.nodeId,
      taskId,
      assetId: assetId,
      expectedCanvasId: target.canvas.canvasId,
      expectedClipId: target.clipId,
      expectedNodeType: canvasNodeTypeImage,
    );
  }
}

extension ProductionImageGenerationAccess on ProductionCanvasService {
  ImageGenerationQueries get imageGenerationQueries =>
      LocalImageGenerationQueries(this, localWorkRef(novelId));
  ImageGenerationCommands imageGenerationCommands(ImageTaskService jobs) =>
      LocalImageGenerationCommands(this, localWorkRef(novelId), jobs);
}
