// 职责: 按作品和片段查询视频生成记录，提交冻结的预览并控制样片、恢复与采用。
// 关联文件:
//   lib/shared/services/production/generate_orchestrator.dart
//   lib/shared/services/production/generation_tasks.dart
//   lib/shared/services/ai/video/task_service.dart
//   lib/shared/widgets/production/history.dart
//   lib/shared/services/ai/media/production.dart

import 'dart:io';

import '../../database/app_database.dart'
    show
        GenerationKind,
        GenerationTask,
        GenerationTaskStatus,
        GenerationTaskRequest;
import '../../database/novel_content_database.dart';
import '../../models/video/request.dart';
import '../../models/work_ref.dart';
import '../ai/video/task_service.dart';
import '../storyboard/service.dart';
import 'asset_queries.dart';
import 'canvas_service.dart';
import 'generate_orchestrator.dart';
import 'generation_tasks.dart';
import 'inputs.dart';
import 'result_service.dart';

typedef VideoTaskLoader = Future<VideoTaskService> Function();

abstract interface class VideoGenerationQueries {
  Future<ProductionPreview> preview(String nodeId, {bool draft = false});
  Stream<List<GenerationTask>> watchSource(String clipId);
  Future<GenerationTask> inspectDraft(String clipId, String taskId);
}

abstract interface class VideoGenerationCommands {
  Future<bool> needsReferenceUpload(String clipId, ProductionPreview preview);
  Future<bool> needsPreparedUpload(String clipId, String taskId);
  Future<String> submit(
    String clipId,
    ProductionPreview preview, {
    required bool acknowledgeReferenceUpload,
    void Function()? beforeCreate,
    Future<void> Function(String)? onPrepared,
    bool Function()? cancelled,
  });
  Future<String> completeDraft(
    String clipId,
    String draftTaskId, {
    void Function()? beforeCreate,
    Future<void> Function(String)? onPrepared,
    bool Function()? cancelled,
  });
  Future<void> confirm(
    String clipId,
    String taskId, {
    required bool acknowledgeReferenceUpload,
  });
  Future<void> retry(String clipId, String taskId);
  Future<bool> stopWaiting(String clipId, String taskId);
  Future<void> adopt(ProductionInputTarget target, String taskId);
}

void _checkWork(ProductionCanvasService canvas, WorkRef work) {
  if (work != localWorkRef(canvas.novelId)) {
    throw StateError('production_canvas.work_mismatch');
  }
}

Future<VideoTaskService> _runtime(
  ProductionCanvasService canvas,
  VideoTaskLoader load,
) async {
  final tasks = await load();
  if (!identical(tasks.database, canvas.library.database)) {
    throw StateError('production_canvas.work_mismatch');
  }
  return tasks;
}

Future<GenerationTask> _task(
  ProductionCanvasService canvas,
  String clipId,
  String taskId,
) async {
  final task = await canvas.generationTasks.get(
    taskId,
    clipId: clipId,
    kind: GenerationKind.video,
  );
  if (task == null) {
    throw const StoryboardException('source_missing');
  }
  return task;
}

final class LocalVideoGenerationQueries implements VideoGenerationQueries {
  LocalVideoGenerationQueries(this._canvas, WorkRef work, [this._load]) {
    _checkWork(_canvas, work);
  }
  final ProductionCanvasService _canvas;
  final VideoTaskLoader? _load;

  @override
  Future<ProductionPreview> preview(String nodeId, {bool draft = false}) =>
      ProductionGenerateOrchestrator().preview(_canvas, nodeId, draft: draft);

  @override
  Stream<List<GenerationTask>> watchSource(String clipId) => _canvas
      .generationTasks
      .watchSource(clipId)
      .map(
        (rows) => rows
            .where((task) => task.kind == GenerationKind.video)
            .toList(growable: false),
      );

  @override
  Future<GenerationTask> inspectDraft(String clipId, String taskId) async {
    final load = _load;
    if (load == null) {
      throw StateError('video_generation.runtime_unavailable');
    }
    await _task(_canvas, clipId, taskId);
    return (await _runtime(_canvas, load)).inspectDraftCompletion(taskId);
  }
}

final class LocalVideoGenerationCommands implements VideoGenerationCommands {
  LocalVideoGenerationCommands(
    this._canvas,
    WorkRef work,
    this._load,
    this._results,
  ) {
    _checkWork(_canvas, work);
    if (!identical(_results.database, _canvas.library.database)) {
      throw StateError('production_canvas.work_mismatch');
    }
  }
  final ProductionCanvasService _canvas;
  final VideoTaskLoader _load;
  final ProductionResultService _results;

  Future<void> _checkTarget(String clipId, ProductionInputTarget target) async {
    _checkWork(_canvas, target.canvas.work);
    final node = await _canvas.requireNode(target.nodeId);
    if (node.canvasId != target.canvas.canvasId ||
        node.clipId != target.clipId ||
        node.type != canvasNodeTypeVideo ||
        target.clipId != clipId) {
      throw const StoryboardException('source_missing');
    }
  }

  @override
  Future<bool> needsReferenceUpload(
    String clipId,
    ProductionPreview preview,
  ) async {
    await _checkTarget(clipId, preview.target);
    return (await _runtime(_canvas, _load)).needsReferenceUpload(
      providerId: preview.providerId,
      modelId: preview.request.modelId,
      assetIds: preview.inputs.map((input) => input.assetId),
    );
  }

  @override
  Future<bool> needsPreparedUpload(String clipId, String taskId) async {
    final task = await _task(_canvas, clipId, taskId);
    return task.draftTaskId == null &&
        await (await _runtime(_canvas, _load)).needsReferenceUpload(
          providerId: task.providerId,
          modelId: task.modelId,
          assetIds: task.videoInputs.map((input) => input.assetId),
        );
  }

  // 审批后按原素材身份重新打开文件。换版、撤销共享或被删除都不能替换已确认的输入。
  Future<VideoSourceInput> _source(
    ProductionPreview preview,
    VideoInput input,
  ) async {
    final asset = await _canvas.requireAsset(
      input.assetId,
      type: input.role.kind.name,
    );
    if (libraryAssetFromRow(asset, localSource).resource.version !=
        preview.inputVersions[asset.id]) {
      throw const StoryboardException('invalid_reference');
    }
    return VideoSourceInput(
      file: File(_canvas.library.resolve(asset)),
      assetId: asset.id,
      role: input.role,
      mimeType: input.mimeType,
    );
  }

  @override
  Future<String> submit(
    String clipId,
    ProductionPreview preview, {
    required bool acknowledgeReferenceUpload,
    void Function()? beforeCreate,
    Future<void> Function(String)? onPrepared,
    bool Function()? cancelled,
  }) async {
    await _checkTarget(clipId, preview.target);
    final tasks = await _runtime(_canvas, _load);
    final inputs = [
      for (final input in preview.inputs) await _source(preview, input),
    ];
    beforeCreate?.call();
    final id = await tasks.create(
      providerId: preview.providerId,
      novelId: _canvas.novelId,
      sourceType: preview.sourceType,
      sourceId: clipId,
      request: preview.request,
      inputs: inputs,
      draft: preview.draft,
    );
    return _submit(
      tasks,
      id,
      acknowledgeReferenceUpload,
      onPrepared,
      cancelled,
    );
  }

  @override
  Future<String> completeDraft(
    String clipId,
    String draftTaskId, {
    void Function()? beforeCreate,
    Future<void> Function(String)? onPrepared,
    bool Function()? cancelled,
  }) async {
    await _task(_canvas, clipId, draftTaskId);
    final tasks = await _runtime(_canvas, _load);
    beforeCreate?.call();
    final id = await tasks.createDraftCompletion(draftTaskId);
    return _submit(tasks, id, false, onPrepared, cancelled);
  }

  // 状态已写库后先交回任务 ID，允许审批方在发出上游请求之前完成取消。
  Future<String> _submit(
    VideoTaskService tasks,
    String id,
    bool acknowledge,
    Future<void> Function(String)? onPrepared,
    bool Function()? cancelled,
  ) async {
    await onPrepared?.call(id);
    if (cancelled?.call() != true) {
      await tasks.submit(id, acknowledgeReferenceUpload: acknowledge);
      await tasks.start();
    }
    return id;
  }

  Future<GenerationTask> _prepareAction(String clipId, String taskId) async {
    final task = await _task(_canvas, clipId, taskId);
    if ((await _results.latest(_canvas.novelId, task.sourceType, clipId))?.id ==
        task.id) {
      await _canvas.shots.setErrorDismissed(clipId, false);
    }
    return task;
  }

  @override
  Future<void> confirm(
    String clipId,
    String taskId, {
    required bool acknowledgeReferenceUpload,
  }) async {
    final tasks = await _runtime(_canvas, _load);
    await _prepareAction(clipId, taskId);
    await tasks.submit(
      taskId,
      acknowledgeReferenceUpload: acknowledgeReferenceUpload,
    );
  }

  @override
  Future<void> retry(String clipId, String taskId) async {
    final tasks = await _runtime(_canvas, _load);
    final task = await _prepareAction(clipId, taskId);
    if (task.path != null && task.errorCode == 'asset_registration_failed') {
      await tasks.retryResultRegistration(taskId);
    } else if (task.status == GenerationTaskStatus.saving) {
      await tasks.retryDownload(taskId);
    } else if (task.status == GenerationTaskStatus.reconciliation_required) {
      await tasks.refresh(taskId);
    } else {
      await tasks.resumeAfterConfigurationFixed(taskId);
    }
    await _results.recover();
  }

  @override
  Future<bool> stopWaiting(String clipId, String taskId) async {
    await _task(_canvas, clipId, taskId);
    return _results.stopVideoWait(taskId);
  }

  @override
  Future<void> adopt(ProductionInputTarget target, String taskId) async {
    _checkWork(_canvas, target.canvas.work);
    return _canvas.adoptGenerated(
      target.nodeId,
      taskId,
      expectedCanvasId: target.canvas.canvasId,
      expectedClipId: target.clipId,
      expectedNodeType: canvasNodeTypeVideo,
    );
  }
}

extension ProductionVideoGenerationAccess on ProductionCanvasService {
  VideoGenerationQueries get videoGenerationQueries =>
      LocalVideoGenerationQueries(this, localWorkRef(novelId));
  VideoGenerationQueries videoGenerationQueriesWith(VideoTaskLoader video) =>
      LocalVideoGenerationQueries(this, localWorkRef(novelId), video);
  VideoGenerationCommands videoGenerationCommands(
    VideoTaskLoader video,
    ProductionResultService results,
  ) =>
      LocalVideoGenerationCommands(this, localWorkRef(novelId), video, results);
}
