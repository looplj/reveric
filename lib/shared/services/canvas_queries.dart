// 职责: 按作品与构思画布身份查询元数据、图内容、资源引用和导出快照。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/canvas_service.dart
//   lib/shared/services/canvas_export/orchestrator.dart
//   lib/shared/providers/canvas_providers.dart

import '../database/novel_content_database.dart';
import '../models/canvas_export.dart';
import '../models/work_ref.dart';
import 'canvas_export/orchestrator.dart';
import 'canvas_service.dart';
import 'novel_content.dart';

typedef CanvasContent = ({List<CanvasNode> nodes, List<CanvasEdge> edges});

abstract interface class CanvasQueries {
  Stream<List<CanvasEntry>> watchCanvases(WorkRef work);
  Stream<CanvasEntry?> watchCanvasById(CanvasRef target);
  Stream<CanvasContent> watchCanvasContent(CanvasRef target);
  Future<List<CanvasEntry>> getAllCanvases(WorkRef work);
  Future<CanvasEntry?> getCanvasByName(WorkRef work, String name);
  Future<CanvasEntry?> getCanvasById(CanvasRef target);
  Future<CanvasNode?> getNodeById(CanvasRef target, String nodeId);
  Future<bool> referenceExists(WorkRef work, String refType, String refId);
  Future<CanvasExportSnapshot> exportSnapshot(
    CanvasRef target, {
    required String contentKind,
  });
}

final class LocalCanvasQueries implements CanvasQueries {
  const LocalCanvasQueries(this._content);

  final NovelContentService _content;

  NovelContentService _checked(WorkRef work) {
    if (work.source != localSource || work.workId != _content.novelId) {
      throw StateError('canvas.work_mismatch');
    }
    return _content;
  }

  @override
  Stream<List<CanvasEntry>> watchCanvases(WorkRef work) =>
      _checked(work).canvasService.watchCanvases();

  @override
  Stream<CanvasEntry?> watchCanvasById(CanvasRef target) => _checked(
    target.work,
  ).database.canvasDao.watchCanvasById(target.canvasId).map(_onlyUserCanvas);

  @override
  Stream<CanvasContent> watchCanvasContent(CanvasRef target) async* {
    if (await getCanvasById(target) == null) {
      throw CanvasServiceException(
        errorCode: 'canvas_not_found',
        message: 'Canvas not found: ${target.canvasId}',
      );
    }
    yield* _content.canvasService.watchCanvasContent(target.canvasId);
  }

  @override
  Future<List<CanvasEntry>> getAllCanvases(WorkRef work) =>
      _checked(work).database.canvasDao.getAllCanvases();

  @override
  Future<CanvasEntry?> getCanvasByName(WorkRef work, String name) =>
      _checked(work).canvasService.getCanvasByName(name);

  @override
  Future<CanvasEntry?> getCanvasById(CanvasRef target) async => _onlyUserCanvas(
    await _checked(target.work).canvasService.getCanvasById(target.canvasId),
  );

  static CanvasEntry? _onlyUserCanvas(CanvasEntry? canvas) =>
      canvas?.kind == canvasKindUser ? canvas : null;

  @override
  Future<CanvasNode?> getNodeById(CanvasRef target, String nodeId) async {
    if (await getCanvasById(target) == null) {
      return null;
    }
    final node = await _content.database.canvasDao.getNodeById(nodeId);
    return node?.canvasId == target.canvasId ? node : null;
  }

  @override
  Future<bool> referenceExists(WorkRef work, String refType, String refId) =>
      _checked(work).canvasService.referenceExists(refType, refId);

  @override
  Future<CanvasExportSnapshot> exportSnapshot(
    CanvasRef target, {
    required String contentKind,
  }) => CanvasExportOrchestrator().snapshot(
    database: _checked(target.work).database,
    canvasId: target.canvasId,
    workId: target.work.workId,
    contentKind: contentKind,
  );
}
