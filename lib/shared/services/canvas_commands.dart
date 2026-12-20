// 职责: 将构思画布的编辑与布局操作限制在指定作品和画布内。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/canvas_service.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/providers/canvas_providers.dart

import 'dart:ui';

import 'package:drift/drift.dart' show Value;

import '../database/novel_content_database.dart';
import '../models/canvas_layout.dart';
import '../models/optional.dart';
import '../models/work_ref.dart';
import 'canvas_service.dart';
import 'novel_content.dart';

abstract interface class CanvasCommands {
  Future<String> createCanvas(
    WorkRef work, {
    required String name,
    String description = '',
  });
  Future<void> updateMetadata(
    CanvasRef target, {
    String? name,
    String? description,
  });
  Future<void> softDeleteCanvas(CanvasRef target);
  Future<String> addNode(
    CanvasRef target, {
    required String type,
    String? refType,
    String? refId,
    String? title,
    String? content,
    required double x,
    required double y,
    double? width,
    double? height,
    Map<String, dynamic>? style,
  });
  Future<void> updateNode(
    CanvasRef target, {
    required String nodeId,
    String? type,
    Optional<String?> refType = const Optional.absent(),
    Optional<String?> refId = const Optional.absent(),
    String? title,
    String? content,
    double? x,
    double? y,
    Map<String, dynamic>? style,
  });
  Future<void> updateNodePosition(
    CanvasRef target, {
    required String nodeId,
    required double x,
    required double y,
  });
  Future<void> updateNodeContent(
    CanvasRef target, {
    required String nodeId,
    required String content,
  });
  Future<void> updateNodeTitle(
    CanvasRef target, {
    required String nodeId,
    required String title,
  });
  Future<void> updateNodeStyle(
    CanvasRef target, {
    required String nodeId,
    required Map<String, dynamic> style,
  });
  Future<void> updateNodeGeometry(
    CanvasRef target, {
    required String nodeId,
    required Offset position,
    required Size size,
  });
  Future<void> softDeleteNode(CanvasRef target, String nodeId);
  Future<String> addEdge(
    CanvasRef target, {
    required String sourceNodeId,
    required String targetNodeId,
    required String type,
    String? label,
  });
  Future<void> updateEdge(
    CanvasRef target, {
    required String edgeId,
    String? type,
    String? label,
  });
  Future<void> softDeleteEdge(CanvasRef target, String edgeId);
  Future<void> refreshReferenceTitlesForCanvas(CanvasRef target);
  Future<CanvasLayoutSaveResult> applyLayout(CanvasRef target, String mode);
  void registerLayoutBoundary(CanvasRef target, CanvasLayoutBoundary boundary);
  void unregisterLayoutBoundary(
    CanvasRef target,
    CanvasLayoutBoundary boundary,
  );
}

final class LocalCanvasCommands implements CanvasCommands {
  const LocalCanvasCommands(this._content);

  final NovelContentService _content;

  CanvasService _checked(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _content.novelId) {
      throw StateError('canvas.work_mismatch');
    }
    return _content.canvasService;
  }

  // 校验和写入使用同一个作品库事务，防止延迟提交写到已删除或其他画布的对象。
  // 布局另有一致快照与提交时校验，计算和等待编辑器期间不能持有写事务。
  Future<T> _write<T>(
    CanvasRef target,
    Future<T> Function(CanvasService service) action, {
    String? nodeId,
    String? edgeId,
  }) {
    final service = _checked(target.work);
    final db = _content.database;
    return db.transaction(() async {
      final dao = db.canvasDao;
      final id = target.canvasId;
      if ((await dao.getCanvasById(id))?.kind != canvasKindUser) {
        throw CanvasServiceException(
          errorCode: 'canvas_not_found',
          message: 'Canvas not found: $id',
        );
      }
      if (nodeId != null && (await dao.getNodeById(nodeId))?.canvasId != id) {
        throw CanvasServiceException(
          errorCode: 'node_not_found',
          message: 'Node not found: $nodeId',
        );
      }
      if (edgeId != null && (await dao.getEdgeById(edgeId))?.canvasId != id) {
        throw CanvasServiceException(
          errorCode: 'edge_not_found',
          message: 'Edge not found: $edgeId',
        );
      }
      return action(service);
    });
  }

  static Value<String?> _fieldValue(Optional<String?> field) => switch (field) {
    Present(:final value) => Value(value),
    Absent() => const Value.absent(),
  };

  @override
  Future<String> createCanvas(
    WorkRef work, {
    required String name,
    String description = '',
  }) => _checked(work).createCanvas(name: name, description: description);

  @override
  Future<void> updateMetadata(
    CanvasRef target, {
    String? name,
    String? description,
  }) => _write(target, (service) async {
    if (name != null) {
      await service.renameCanvas(canvasId: target.canvasId, name: name);
    }
    if (description != null) {
      await service.updateCanvasDescription(
        canvasId: target.canvasId,
        description: description,
      );
    }
  });

  @override
  Future<void> softDeleteCanvas(CanvasRef target) =>
      _write(target, (service) => service.softDeleteCanvas(target.canvasId));

  @override
  Future<String> addNode(
    CanvasRef target, {
    required String type,
    String? refType,
    String? refId,
    String? title,
    String? content,
    required double x,
    required double y,
    double? width,
    double? height,
    Map<String, dynamic>? style,
  }) => _write(
    target,
    (service) => service.addNode(
      canvasId: target.canvasId,
      type: type,
      refType: refType,
      refId: refId,
      title: title,
      content: content,
      x: x,
      y: y,
      width: width,
      height: height,
      style: style,
    ),
  );

  @override
  Future<void> updateNode(
    CanvasRef target, {
    required String nodeId,
    String? type,
    Optional<String?> refType = const Optional.absent(),
    Optional<String?> refId = const Optional.absent(),
    String? title,
    String? content,
    double? x,
    double? y,
    Map<String, dynamic>? style,
  }) => _write(
    target,
    (service) => service.updateNode(
      nodeId: nodeId,
      type: type,
      refType: _fieldValue(refType),
      refId: _fieldValue(refId),
      title: title,
      content: content,
      x: x,
      y: y,
      style: style,
    ),
    nodeId: nodeId,
  );

  @override
  Future<void> updateNodePosition(
    CanvasRef target, {
    required String nodeId,
    required double x,
    required double y,
  }) => _write(
    target,
    (service) => service.updateNodePosition(nodeId: nodeId, x: x, y: y),
    nodeId: nodeId,
  );

  @override
  Future<void> updateNodeContent(
    CanvasRef target, {
    required String nodeId,
    required String content,
  }) => _write(
    target,
    (service) => service.updateNodeContent(nodeId: nodeId, content: content),
    nodeId: nodeId,
  );

  @override
  Future<void> updateNodeTitle(
    CanvasRef target, {
    required String nodeId,
    required String title,
  }) => _write(
    target,
    (service) => service.updateNodeTitle(nodeId: nodeId, title: title),
    nodeId: nodeId,
  );

  @override
  Future<void> updateNodeStyle(
    CanvasRef target, {
    required String nodeId,
    required Map<String, dynamic> style,
  }) => _write(
    target,
    (service) => service.updateNodeStyle(nodeId: nodeId, style: style),
    nodeId: nodeId,
  );

  @override
  Future<void> updateNodeGeometry(
    CanvasRef target, {
    required String nodeId,
    required Offset position,
    required Size size,
  }) => _write(
    target,
    (service) => service.updateNodeGeometry(
      nodeId: nodeId,
      position: position,
      size: size,
    ),
    nodeId: nodeId,
  );

  @override
  Future<void> softDeleteNode(CanvasRef target, String nodeId) => _write(
    target,
    (service) => service.softDeleteNode(nodeId),
    nodeId: nodeId,
  );

  @override
  Future<String> addEdge(
    CanvasRef target, {
    required String sourceNodeId,
    required String targetNodeId,
    required String type,
    String? label,
  }) => _write(
    target,
    (service) => service.addEdge(
      canvasId: target.canvasId,
      sourceNodeId: sourceNodeId,
      targetNodeId: targetNodeId,
      type: type,
      label: label,
    ),
  );

  @override
  Future<void> updateEdge(
    CanvasRef target, {
    required String edgeId,
    String? type,
    String? label,
  }) => _write(
    target,
    (service) => service.updateEdge(edgeId: edgeId, type: type, label: label),
    edgeId: edgeId,
  );

  @override
  Future<void> softDeleteEdge(CanvasRef target, String edgeId) => _write(
    target,
    (service) => service.softDeleteEdge(edgeId),
    edgeId: edgeId,
  );

  @override
  Future<void> refreshReferenceTitlesForCanvas(CanvasRef target) => _write(
    target,
    (service) => service.refreshReferenceTitlesForCanvas(target.canvasId),
  );

  @override
  Future<CanvasLayoutSaveResult> applyLayout(CanvasRef target, String mode) =>
      _checked(target.work).applyLayout(target.canvasId, mode);

  @override
  void registerLayoutBoundary(
    CanvasRef target,
    CanvasLayoutBoundary boundary,
  ) => _checked(target.work).registerLayoutBoundary(target.canvasId, boundary);

  @override
  void unregisterLayoutBoundary(
    CanvasRef target,
    CanvasLayoutBoundary boundary,
  ) =>
      _checked(target.work).unregisterLayoutBoundary(target.canvasId, boundary);
}
