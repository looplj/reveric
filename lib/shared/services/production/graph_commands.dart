// 职责: 在没有媒体运行时的作品会话中执行制作画布的结构编辑。
// 关联文件:
//   lib/shared/services/ai/tools_production.dart
//   lib/shared/services/production/group_service.dart
//   lib/shared/services/production/canvas_commands.dart
//   lib/shared/services/storyboard/service.dart

import 'package:drift/drift.dart' show Value;

import '../../database/novel_content_database.dart';
import '../../models/optional.dart';
import '../../models/work_ref.dart';
import '../../utils/short_entity_id.dart';
import '../../utils/short_entity_id_allocator.dart';
import '../novel_content.dart';
import '../storyboard/service.dart';
import 'group_service.dart';

/// 创建/关联节点和更改布局不要求页面、播放器或素材库在场。
abstract interface class ProductionGraphCommands {
  Future<CanvasEntry> ensureCanvas(EpisodeRef episode);
  Future<CanvasNode> attachClip(EpisodeRef episode, String clipId, String type);
  Future<CanvasNode> attachStaging(CanvasRef target, String stagingId);
  Future<void> updateNode(
    CanvasRef target,
    String id, {
    Optional<double> x = const Optional.absent(),
    Optional<double> y = const Optional.absent(),
    Optional<String> title = const Optional.absent(),
  });
  Future<void> removeNode(CanvasRef target, String id);
}

final class LocalProductionGraphCommands implements ProductionGraphCommands {
  LocalProductionGraphCommands(this._content, this._shots) {
    if (!identical(_content.database, _shots.database)) {
      throw StateError('production_canvas.work_mismatch');
    }
  }

  final NovelContentService _content;
  final StoryboardService _shots;
  late final _groups = ProductionGroupService(_shots);
  NovelContentDatabase get _db => _shots.database;

  void _check(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _content.novelId) {
      throw StateError('production_canvas.work_mismatch');
    }
  }

  @override
  Future<CanvasEntry> ensureCanvas(EpisodeRef episode) {
    _check(episode.work);
    return _shots.ensureCanvas(episode.episodeId);
  }

  @override
  Future<CanvasNode> attachClip(
    EpisodeRef episode,
    String clipId,
    String type,
  ) {
    _check(episode.work);
    return _shots.write('ATTACH production_clips', clipId, () async {
      final clip = await _shots.getShot(clipId);
      if (clip == null ||
          clip.kind != type ||
          clip.episodeId != episode.episodeId) {
        throw const StoryboardException('invalid_reference');
      }
      return _shots.ensureClipNode(clipId);
    });
  }

  Future<T> _write<T>(CanvasRef target, Future<T> Function() action) {
    _check(target.work);
    return _shots.write(
      'UPDATE canvas_nodes,canvas_edges',
      target.canvasId,
      () async {
        final canvas = await _db.canvasDao.getCanvasById(target.canvasId);
        if (canvas?.kind != canvasKindProduction) {
          throw const StoryboardException('source_missing');
        }
        return action();
      },
    );
  }

  Future<CanvasNode> _node(CanvasRef target, String id) async {
    final node = await _db.canvasDao.getNodeById(id);
    if (node == null || node.canvasId != target.canvasId) {
      throw const StoryboardException('source_missing');
    }
    return node;
  }

  @override
  Future<void> removeNode(CanvasRef target, String id) =>
      _write(target, () async => _groups.remove(await _node(target, id)));

  @override
  Future<void> updateNode(
    CanvasRef target,
    String id, {
    Optional<double> x = const Optional.absent(),
    Optional<double> y = const Optional.absent(),
    Optional<String> title = const Optional.absent(),
  }) => _write(target, () async {
    final node = await _node(target, id);
    if (title case Present(
      :final value,
    ) when node.clipId == null || value != node.title) {
      if (node.clipId != null) {
        throw const StoryboardException.field(
          'invalid_config',
          'title',
          'To move a clip node, send x and y without title. '
              'To rename the clip, use Write on its clips resource with ref_id as the clip ID.',
        );
      }
      if (node.editingId case final editingId?) {
        final project = await _db.editingDao.get(editingId);
        if (project == null) {
          throw const StoryboardException('source_missing');
        }
        await _db.editingDao.save(
          editingId,
          expectedRevision: project.revision,
          title: value,
        );
      }
      await _db.canvasDao.updateActiveNodeFields(
        id,
        CanvasNodesCompanion(title: Value(value)),
      );
    }
    if (x.isPresent || y.isPresent) {
      await _groups.move(node, x.orElse(node.x), y.orElse(node.y));
    }
  });

  @override
  Future<CanvasNode> attachStaging(CanvasRef target, String stagingId) =>
      _write(target, () async {
        final staging = await _db.screenplayDao.getStaging(stagingId);
        if (staging == null) {
          throw const StoryboardException('source_missing');
        }
        var x = 0.0;
        for (final existing in await _db.canvasDao.getNodesByCanvas(
          target.canvasId,
        )) {
          final right = existing.x + (existing.width ?? 300) + 120;
          if (right > x) {
            x = right;
          }
        }
        final id = await insertWithShortEntityId(
          type: ShortEntityIdType.canvasNode,
          tableName: 'canvas_nodes',
          idExists: _db.canvasDao.nodeIdExists,
          insert: (id) => _db
              .into(_db.canvasNodes)
              .insert(
                CanvasNodesCompanion.insert(
                  id: id,
                  canvasId: target.canvasId,
                  type: const Value(canvasNodeTypeStaging),
                  refType: const Value(canvasNodeRefTypeStaging),
                  refId: Value(stagingId),
                  title: Value(staging.title),
                  x: Value(x),
                  y: const Value(80),
                  width: const Value(300),
                  height: const Value(220),
                ),
              ),
        );
        return _node(target, id);
      });
}
