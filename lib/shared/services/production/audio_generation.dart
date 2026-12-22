// 职责: 按作品和片段准备音频请求，限制提交、取消、重试与采用的目标。
// 关联文件:
//   lib/shared/services/production/audio_generate_orchestrator.dart
//   lib/shared/services/production/audio_service.dart
//   lib/shared/services/production/generation_tasks.dart
//   lib/shared/widgets/production/audio_submit.dart
//   lib/shared/widgets/production/audio_history.dart

import '../../database/app_database.dart' show GenerationKind, GenerationTask;
import '../../database/novel_content_database.dart';
import '../../models/audio/request.dart';
import '../../models/work_ref.dart';
import '../storyboard/service.dart';
import 'audio_generate_orchestrator.dart';
import 'audio_service.dart';
import 'canvas_service.dart';
import 'generation_tasks.dart';
import 'inputs.dart';

abstract interface class AudioGenerationQueries {
  Future<ProductionAudioPreview> preview(String nodeId);
  Stream<List<GenerationTask>> watchSource(String clipId);
  Future<List<AudioReference>> references(
    String canvasId,
    String modelId,
    List<ProductionInput> inputs, {
    required String? providerId,
  });
}

abstract interface class AudioGenerationCommands {
  Future<String> submit(
    String clipId,
    ProductionAudioPreview preview, {
    Future<void> Function(String)? onPrepared,
  });
  Future<void> cancel(String clipId, String taskId);
  Future<void> retrySaveOutput(String clipId, String taskId);
  Future<void> adopt(ProductionInputTarget target, String taskId);
}

void _checkWork(ProductionCanvasService canvas, WorkRef work) {
  if (work != localWorkRef(canvas.novelId)) {
    throw StateError('production_canvas.work_mismatch');
  }
}

final class LocalAudioGenerationQueries implements AudioGenerationQueries {
  LocalAudioGenerationQueries(this._canvas, WorkRef work) {
    _checkWork(_canvas, work);
  }

  final ProductionCanvasService _canvas;

  @override
  Future<ProductionAudioPreview> preview(String nodeId) =>
      ProductionAudioGenerateOrchestrator().preview(_canvas, nodeId);

  @override
  Stream<List<GenerationTask>> watchSource(String clipId) => _canvas
      .generationTasks
      .watchSource(clipId)
      .map(
        (rows) => rows
            .where((task) => task.kind == GenerationKind.audio)
            .toList(growable: false),
      );

  @override
  Future<List<AudioReference>> references(
    String canvasId,
    String modelId,
    List<ProductionInput> inputs, {
    required String? providerId,
  }) => resolveAudioReferences(
    _canvas,
    modelId,
    inputs,
    canvasId: canvasId,
    providerId: providerId,
  );
}

final class LocalAudioGenerationCommands implements AudioGenerationCommands {
  LocalAudioGenerationCommands(this._canvas, WorkRef work, this._jobs) {
    _checkWork(_canvas, work);
    if (!identical(_jobs.database, _canvas.library.database) ||
        !identical(_jobs.library.database, _jobs.database)) {
      throw StateError('production_canvas.work_mismatch');
    }
  }

  final ProductionCanvasService _canvas;
  final AudioTaskService _jobs;

  Future<void> _checkTarget(ProductionInputTarget target) async {
    _checkWork(_canvas, target.canvas.work);
    final node = await _canvas.requireNode(target.nodeId);
    if (node.type != canvasNodeTypeAudio ||
        node.clipId != target.clipId ||
        node.canvasId != target.canvas.canvasId) {
      throw const StoryboardException('source_missing');
    }
  }

  @override
  Future<String> submit(
    String clipId,
    ProductionAudioPreview preview, {
    Future<void> Function(String)? onPrepared,
  }) async {
    if (preview.novelId != _canvas.novelId || preview.sourceId != clipId) {
      throw const StoryboardException('invalid_reference');
    }
    // 确认期间允许编辑草稿，但不能把已确认的请求投给另一个片段。
    await _checkTarget(preview.target);
    for (final reference in preview.request.references) {
      await _canvas.requireAsset(
        reference.assetId,
        type: reference.kind,
        checkFile: false,
      );
    }
    return _jobs.submit(
      novelId: preview.novelId,
      sourceType: preview.sourceType,
      sourceId: clipId,
      request: preview.request,
      onPrepared: onPrepared,
    );
  }

  Future<void> _requireTask(String clipId, String taskId) async {
    final task = await _canvas.generationTasks.get(
      taskId,
      clipId: clipId,
      kind: GenerationKind.audio,
    );
    if (task == null) {
      throw const StoryboardException('source_missing');
    }
  }

  @override
  Future<void> cancel(String clipId, String taskId) async {
    await _requireTask(clipId, taskId);
    await _jobs.cancel(taskId);
  }

  @override
  Future<void> retrySaveOutput(String clipId, String taskId) async {
    await _requireTask(clipId, taskId);
    await _jobs.retrySaveOutput(taskId);
  }

  @override
  Future<void> adopt(ProductionInputTarget target, String taskId) async {
    _checkWork(_canvas, target.canvas.work);
    return _canvas.adoptGenerated(
      target.nodeId,
      taskId,
      expectedCanvasId: target.canvas.canvasId,
      expectedClipId: target.clipId,
      expectedNodeType: canvasNodeTypeAudio,
    );
  }
}

extension ProductionAudioAccess on ProductionCanvasService {
  AudioGenerationQueries get audioQueries =>
      LocalAudioGenerationQueries(this, localWorkRef(novelId));
  AudioGenerationCommands audioCommands(AudioTaskService jobs) =>
      LocalAudioGenerationCommands(this, localWorkRef(novelId), jobs);
}
