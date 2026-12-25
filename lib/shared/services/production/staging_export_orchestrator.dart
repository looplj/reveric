// 职责: 导出导演台的静帧或视频：渲染调度、登记资产，并按需放到画布导演台节点右侧。
// 关联文件:
//   lib/shared/services/director/export_task.dart
//   lib/shared/services/production/director_output_orchestrator.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/director/file_output.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/error-handling.md
import '../../database/app_database.dart';
import '../../database/novel_content_database.dart';
import '../../models/work_ref.dart';
import '../../models/production/library_asset.dart';
import '../screenplay/staging.dart';
import '../screenplay/staging_edit.dart';
import 'asset_queries.dart';
import '../director/bob_renderer.dart';
import '../director/export_task.dart';
import '../director/file_output.dart';
import '../director/renderer.dart';
import '../storyboard/service.dart';
import 'canvas_service.dart';
import 'director_output_orchestrator.dart';

typedef DirectorSource = ({StagingRef target, String nodeId, String canvasId});
typedef DirectorResult = ({DirectorSource source, LibraryAsset asset});

DirectorSource directorSource(WorkRef work, CanvasNode node) => (
  target: (work: work, stagingId: node.stagingId!),
  nodeId: node.id,
  canvasId: node.canvasId,
);

/// 任务持有冻结的输入和发起节点。预览界面离开时，任务及其渲染器继续独立运行。
abstract interface class DirectorOutputs {
  Future<DirectorSnapshot> freeze(DirectorSource source);
  Future<DirectorResult> render(
    DirectorSource source,
    DirectorSnapshot snapshot,
    ExportTaskOrchestrator task, {
    int? frame,
    String? cameraId,
    BobRenderSettings? bob,
  });
  Future<CanvasNode> addOutput(DirectorResult result);
}

final class LocalDirectorOutputs implements DirectorOutputs {
  LocalDirectorOutputs(this._canvas, {this.renderer = DirectorRenderer.new});
  final ProductionCanvasService _canvas;
  final FrameRenderer Function() renderer;
  late final DirectorScenes _scenes = StagingEditService(_canvas.db);

  void _check(DirectorSource source) {
    if (source.target.work != localWorkRef(_canvas.novelId)) {
      throw StateError('production_canvas.work_mismatch');
    }
  }

  @override
  Future<DirectorSnapshot> freeze(DirectorSource source) {
    _check(source);
    return _scenes.freeze(source.target.stagingId);
  }

  @override
  Future<CanvasNode> addOutput(DirectorResult result) {
    final (:source, :asset) = result;
    _check(source);
    if (!asset.visibleIn(source.target.work)) {
      throw StateError('asset.source_mismatch');
    }
    return _canvas.addStagingOutput(
      source.nodeId,
      asset.id,
      expectedCanvasId: source.canvasId,
      expectedStagingId: source.target.stagingId,
    );
  }

  @override
  Future<DirectorResult> render(
    DirectorSource source,
    DirectorSnapshot snapshot,
    ExportTaskOrchestrator task, {
    int? frame,
    String? cameraId,
    BobRenderSettings? bob,
  }) async {
    _check(source);
    final document = snapshot.document;
    if (document.activeCameras.isEmpty) {
      throw const StoryboardException('invalid_config');
    }
    AssetRow? asset;
    Object? registerError;
    StackTrace? registerStack;
    await task.run(
      workspace: await DirectorFileOutput.workspace(
        source.target.stagingId,
        root: _canvas.library.root,
        novelId: _canvas.novelId,
      ),
      document: document,
      renderer: bob == null ? renderer() : BobRenderer(bob),
      cameraMode: cameraId == null ? 'sequence' : 'fixed',
      cameraId: cameraId,
      singleFrame: frame,
      savedRevisionId: '${snapshot.version}',
      onRendered: (frames, manifest) async {
        try {
          asset = await DirectorOutputOrchestrator().run(
            library: _canvas.library,
            novelId: _canvas.novelId,
            documentTitle: document.title,
            cameraName: document.camera(cameraId)?['name'],
            frames: frames,
            manifest: manifest,
            task: task,
          );
        } catch (error, stack) {
          // 导出任务会把所有失败归成 capture_failed；留住真实原因交给调用方。
          registerError = error;
          registerStack = stack;
          rethrow;
        }
      },
    );
    if (registerError != null) {
      Error.throwWithStackTrace(registerError!, registerStack!);
    }
    if (task.state != OutputState.completed || asset == null) {
      throw StateError(task.errorCode ?? 'director_export_failed');
    }
    return (source: source, asset: libraryAssetFromRow(asset!, localSource));
  }
}

/// 从画布工具条直接导出第 0 帧或整段预演。
class StagingExportOrchestrator {
  Future<CanvasNode> run(
    DirectorOutputs outputs,
    DirectorSource source, {
    required bool still,
  }) async {
    final snapshot = await outputs.freeze(source);
    final task = ExportTaskOrchestrator();
    try {
      final result = await outputs.render(
        source,
        snapshot,
        task,
        frame: still ? 0 : null,
      );
      return await outputs.addOutput(result);
    } finally {
      task.dispose();
    }
  }
}
