// 职责: 为已打开的画布创建独立剪辑任务，把成片登记为受控资产并挂回原节点。
// 关联文件:
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/editing/service.dart
//   lib/shared/services/editing/render_service.dart
//   lib/shared/widgets/production/editing_node.dart
//   lib/shared/services/ai/media/editing.dart
import 'dart:io';
import '../../database/novel_content_database.dart';
import '../../models/asset_purpose.dart';
import '../../models/production/media.dart';
import '../../models/work_ref.dart';
import '../editing/service.dart';
import '../editing/render_service.dart';
import 'canvas_service.dart';
import 'ffmpeg_runner.dart';

/// 画布与 Agent 各次渲染独占队列，不受工作台预览释放的影响。
abstract interface class CanvasEditing {
  EditingProjects get projects;
  EditingRenderer openPosters();
  EditingRenderer openRenderer(EditingRef target);
  Future<CanvasNode> addOutput(
    EditingRef target,
    CanvasNode source,
    File file,
    String name,
    MediaCancellation cancellation,
  );
}

final class LocalCanvasEditing implements CanvasEditing {
  LocalCanvasEditing(this._canvas, {FfmpegRunner? runner})
    : _runner = runner ?? FfmpegRunner();

  final ProductionCanvasService _canvas;
  final FfmpegRunner _runner;

  @override
  late final EditingService projects = EditingService(
    _canvas.db,
    _canvas.library,
    novelId: _canvas.novelId,
  );

  @override
  EditingRenderer openPosters() => EditingRenderService(projects, _runner);

  @override
  EditingRenderer openRenderer(EditingRef target) {
    if (target.work != projects.work) {
      throw StateError('editing.work_mismatch');
    }
    return EditingRenderService(projects, _runner);
  }

  @override
  Future<CanvasNode> addOutput(
    EditingRef target,
    CanvasNode source,
    File file,
    String name,
    MediaCancellation cancellation,
  ) => EditingOutputOrchestrator().run(
    this,
    target,
    source,
    file,
    name,
    cancellation,
  );
}

class EditingOutputOrchestrator {
  Future<CanvasNode> run(
    LocalCanvasEditing editing,
    EditingRef target,
    CanvasNode source,
    File file,
    String name,
    MediaCancellation cancellation,
  ) async {
    if (target.work != editing.projects.work) {
      throw StateError('editing.work_mismatch');
    }
    final node = await editing.projects.nodeForEditing(target.editingId);
    if (node.id != source.id || node.canvasId != source.canvasId) {
      throw StateError('editing.project_mismatch');
    }
    final service = editing._canvas;
    final asset = await service.library.importFile(
      file,
      name: name,
      novelId: target.work.workId,
      purpose: AssetPurpose.production_output,
      cancellation: cancellation,
    );
    if (cancellation.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    return service.addDerivedOutput(
      node.id,
      asset.id,
      title: name,
      expectedCanvasId: node.canvasId,
      expectedEditingId: target.editingId,
    );
  }
}
