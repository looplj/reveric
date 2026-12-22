// 职责: 以作品和画布身份读取制作画布快照、节点归属及提示词引用。
// 关联文件:
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/storyboard/service.dart
//   lib/shared/providers/production_canvas.dart
//   lib/shared/models/work_ref.dart

import 'package:collection/collection.dart';
import 'package:drift/drift.dart'
    show
        BooleanExpressionOperators,
        OrderingTerm,
        JoinedSelectStatement,
        HasResultSet;

import '../../database/novel_content_database.dart';
import '../../models/work_ref.dart';
import '../storyboard/service.dart';
import 'canvas_service.dart';

abstract interface class ProductionCanvasQueries {
  Future<CanvasEntry?> forEpisode(EpisodeRef episode);
  Future<String?> episodeIdForCanvas(String canvasId);
  Future<ProductionCanvasSnapshot> snapshot(CanvasRef target);
  Stream<ProductionCanvasSnapshot> watchSnapshot(CanvasRef target);
  Future<CanvasNode?> node(CanvasRef target, String nodeId);
  Future<CanvasNode?> clipNode(ProductionClipRef clip);
  Future<List<CanvasNode>> members(CanvasRef target, String groupId);
  Stream<Map<String, String>> watchTexts(CanvasRef target);
  Stream<CanvasNode?> watchText(WorkRef work, String nodeId);
  Future<List<CanvasNode>> stagingNodes(WorkRef work, String stagingId);
  Future<CanvasNode?> editingNode(WorkRef work, String editingId);
  Future<VideoStagingRow?> stagingForPreview(WorkRef work, String stagingId);
  Stream<VideoStagingRow?> watchStaging(CanvasRef target, String id);
  Stream<VideoEditingRow?> watchEditing(CanvasRef target, String id);
}

extension RequiredProductionNode on ProductionCanvasQueries {
  Future<CanvasNode> requireNode(CanvasRef target, String id) async =>
      await node(target, id) ??
      (throw const StoryboardException('source_missing'));
}

final class LocalProductionCanvasQueries implements ProductionCanvasQueries {
  const LocalProductionCanvasQueries(this._work, this._shots);

  final WorkRef _work;
  final StoryboardService _shots;

  @override
  bool operator ==(Object other) =>
      other is LocalProductionCanvasQueries &&
      other._work == _work &&
      identical(other._shots, _shots);

  @override
  int get hashCode => Object.hash(_work, identityHashCode(_shots));

  NovelContentDatabase _checked(WorkRef work) {
    if (_work != work || work.source != localSource) {
      throw StateError('production_canvas.work_mismatch');
    }
    return _shots.database;
  }

  @override
  Future<CanvasEntry?> forEpisode(EpisodeRef episode) {
    final db = _checked(episode.work);
    return db.transaction(() async {
      await _shots.requireEpisode(episode.episodeId);
      if (episode.episodeId.isEmpty) {
        return (db.select(db.canvases)
              ..where(
                (t) =>
                    t.kind.equals(canvasKindProduction) &
                    t.deletedAt.equals(notDeletedSentinel),
              )
              ..orderBy([
                (t) => OrderingTerm.asc(t.createdAt),
                (t) => OrderingTerm.asc(t.id),
              ])
              ..limit(1))
            .getSingleOrNull();
      }
      final row = await db.screenplayDao.getEpisode(episode.episodeId);
      final id = row?.canvasId;
      if (id == null) {
        return null;
      }
      final entry = await db.canvasDao.getCanvasById(id);
      if (entry != null && entry.kind != canvasKindProduction) {
        throw const StoryboardException('invalid_reference');
      }
      return entry;
    });
  }

  @override
  Future<String?> episodeIdForCanvas(String canvasId) async {
    final db = _shots.database;
    final row =
        await (db.select(db.screenplayEpisodes)
              ..where(
                (t) =>
                    t.canvasId.equals(canvasId) &
                    t.deletedAt.equals(notDeletedSentinel),
              )
              ..limit(1))
            .getSingleOrNull();
    return row?.id;
  }

  @override
  Future<ProductionCanvasSnapshot> snapshot(CanvasRef target) =>
      ProductionCanvasService.readContent(
        _checked(target.work),
        target.canvasId,
      );

  @override
  Stream<ProductionCanvasSnapshot> watchSnapshot(CanvasRef target) =>
      ProductionCanvasService.watchSnapshot(
        _checked(target.work),
        target.canvasId,
      );

  @override
  Future<CanvasNode?> node(CanvasRef target, String nodeId) {
    final db = _checked(target.work);
    return db.transaction(() async {
      final entry = await db.canvasDao.getCanvasById(target.canvasId);
      if (entry?.kind != canvasKindProduction) {
        return null;
      }
      final node = await db.canvasDao.getNodeById(nodeId);
      if (node == null || node.canvasId != target.canvasId) {
        return null;
      }
      if (node.editingId case final id?) {
        final project = await db.editingDao.get(id);
        if (project != null) {
          return node.copyWith(title: project.title);
        }
      }
      return node;
    });
  }

  @override
  Future<CanvasNode?> clipNode(ProductionClipRef clip) {
    final db = _checked(clip.work);
    return db.transaction(() async {
      final row = await _shots.getShot(clip.clipId);
      if (row == null) {
        return null;
      }
      final entry = await forEpisode((
        work: clip.work,
        episodeId: row.episodeId,
      ));
      if (entry == null) {
        return null;
      }
      return (db.select(db.canvasNodes)
            ..where(
              (t) =>
                  t.canvasId.equals(entry.id) &
                  t.refType.equals(canvasNodeRefTypeProductionClip) &
                  t.refId.equals(clip.clipId) &
                  t.deletedAt.equals(notDeletedSentinel),
            )
            ..limit(1))
          .getSingleOrNull();
    });
  }

  @override
  Future<List<CanvasNode>> members(CanvasRef target, String groupId) {
    final db = _checked(target.work);
    return db.transaction(() async {
      if ((await node(target, groupId))?.type != canvasNodeTypeGroup) {
        throw const StoryboardException('source_missing');
      }
      return ProductionGroupService(_shots).members(groupId);
    });
  }

  @override
  Stream<Map<String, String>> watchTexts(CanvasRef target) {
    final db = _checked(target.work);
    return (db.select(db.canvasNodes)..where(
          (t) =>
              t.canvasId.equals(target.canvasId) &
              t.type.equals(canvasNodeTypeText) &
              t.deletedAt.equals(notDeletedSentinel) &
              t.canvasId.isInQuery(_activeCanvases(db)),
        ))
        .watch()
        .map((nodes) => {for (final node in nodes) node.id: node.content})
        .distinct(const DeepCollectionEquality().equals);
  }

  @override
  Stream<CanvasNode?> watchText(WorkRef work, String nodeId) {
    final db = _checked(work);
    return (db.select(db.canvasNodes)..where(
          (t) =>
              t.id.equals(nodeId) &
              t.type.equals(canvasNodeTypeText) &
              t.deletedAt.equals(notDeletedSentinel) &
              t.canvasId.isInQuery(_activeCanvases(db)),
        ))
        .watchSingleOrNull();
  }

  /// 一个导演场景可能挂在多个节点上，导出时由调用方显式消歧。
  @override
  Future<List<CanvasNode>> stagingNodes(WorkRef work, String stagingId) {
    final db = _checked(work);
    return (db.select(db.canvasNodes)..where(
          (t) =>
              t.type.equals(canvasNodeTypeStaging) &
              t.refType.equals(canvasNodeRefTypeStaging) &
              t.refId.equals(stagingId) &
              t.deletedAt.equals(notDeletedSentinel) &
              t.canvasId.isInQuery(_activeCanvases(db)),
        ))
        .get();
  }

  @override
  Future<VideoStagingRow?> stagingForPreview(WorkRef work, String stagingId) {
    final db = _checked(work);
    return db.transaction(() async {
      final nodes = await stagingNodes(work, stagingId);
      if (nodes.length != 1) {
        return null;
      }
      return db.screenplayDao.getStaging(stagingId);
    });
  }

  @override
  Future<CanvasNode?> editingNode(WorkRef work, String editingId) {
    final db = _checked(work);
    return (db.select(db.canvasNodes)..where(
          (t) =>
              t.type.equals(canvasNodeTypeEditing) &
              t.refType.equals(canvasNodeRefTypeEditing) &
              t.refId.equals(editingId) &
              t.deletedAt.equals(notDeletedSentinel) &
              t.canvasId.isInQuery(_activeCanvases(db)),
        ))
        .getSingleOrNull();
  }

  @override
  Stream<VideoStagingRow?> watchStaging(CanvasRef target, String id) {
    final db = _checked(target.work);
    return (db.select(db.videoStagings)..where(
          (t) =>
              t.id.equals(id) &
              t.deletedAt.equals(notDeletedSentinel) &
              t.id.isInQuery(
                _references(
                  db,
                  target,
                  canvasNodeTypeStaging,
                  canvasNodeRefTypeStaging,
                ),
              ),
        ))
        .watchSingleOrNull();
  }

  @override
  Stream<VideoEditingRow?> watchEditing(CanvasRef target, String id) {
    final db = _checked(target.work);
    return (db.select(db.videoEditings)..where(
          (t) =>
              t.id.equals(id) &
              t.deletedAt.equals(notDeletedSentinel) &
              t.id.isInQuery(
                _references(
                  db,
                  target,
                  canvasNodeTypeEditing,
                  canvasNodeRefTypeEditing,
                ),
              ),
        ))
        .watchSingleOrNull();
  }

  JoinedSelectStatement<HasResultSet, dynamic> _references(
    NovelContentDatabase db,
    CanvasRef target,
    String type,
    String refType,
  ) {
    final t = db.canvasNodes;
    return db.selectOnly(t)
      ..addColumns([t.refId])
      ..where(
        t.canvasId.equals(target.canvasId) &
            t.canvasId.isInQuery(_activeCanvases(db)) &
            t.type.equals(type) &
            t.refType.equals(refType) &
            t.deletedAt.equals(notDeletedSentinel),
      );
  }

  JoinedSelectStatement<HasResultSet, dynamic> _activeCanvases(
    NovelContentDatabase db,
  ) => db.selectOnly(db.canvases)
    ..addColumns([db.canvases.id])
    ..where(
      db.canvases.kind.equals(canvasKindProduction) &
          db.canvases.deletedAt.equals(notDeletedSentinel),
    );
}
