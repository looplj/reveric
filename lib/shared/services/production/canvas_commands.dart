// 职责: 将制作画布结构操作限定在发起时的作品、画布和本地历史中。
// 关联文件:
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/production/group_service.dart
//   lib/shared/services/production/canvas_history.dart
//   lib/shared/providers/production_canvas.dart

import 'dart:ui';

import '../../database/novel_content_database.dart';
import '../../models/optional.dart';
import '../../models/work_ref.dart';
import '../../models/video/request.dart';
import '../working_overlay.dart';
import '../novel_content.dart';
import 'audio_generation.dart';
import 'generate_orchestrator.dart';
import 'voices.dart';
import '../storyboard/service.dart';
import 'canvas_history.dart';
import 'canvas_service.dart';

/// 装配时固定画布。撤销记录属于编辑会话，同一作品的另一个画布不可复用。
abstract interface class ProductionCanvasCommands {
  CanvasRef get target;
  Future<void> ensureSceneNodes();
  Future<CanvasNode> ensureShotNode(String clipId);
  Future<CanvasNode> addImage();
  Future<CanvasNode> addAudio();
  Future<CanvasNode> addText({String title = '', String content = ''});
  Future<CanvasNode> addMedia(String assetId);
  Future<CanvasNode> addEditing(String title);
  Future<CanvasNode> addDirector(String title);
  Future<CanvasNode> addSubject({
    String? characterId,
    String? locationId,
    String? itemId,
  });
  Future<void> applyLayout(
    Map<String, Offset> positions, {
    Map<String, Rect> groupFrames = const {},
  });
  Future<void> removeNodes(Set<String> ids);
  Future<void> renameNode(String id, String title);
  Future<void> editText(
    String id, {
    Optional<String> title = const Optional.absent(),
    Optional<String> content = const Optional.absent(),
  });
  Future<void> editStoryboardLayout(
    String id, {
    Optional<({int rows, int cols})> size = const Optional.absent(),
    Optional<String> ratio = const Optional.absent(),
    Optional<bool> numbered = const Optional.absent(),
  });
  Future<void> toFree(String id, Map<String, Size> sizes);
  Future<void> toStoryboard(String id, Map<String, Rect> rects);
  Future<void> ungroup(String id, {Map<String, Size> sizes = const {}});
  Future<void> clearGroup(String id);
  Future<void> renameGroup(String id, String title);
  Future<void> swapSlot(String groupId, String memberId, int slot);
  Future<CanvasNode> fillSlot(String groupId, int slot, String assetId);
}

final class LocalProductionCanvasCommands implements ProductionCanvasCommands {
  LocalProductionCanvasCommands(
    this._service,
    this.target, {
    CanvasHistory? history,
  }) : _history = history {
    if (target.work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (target.work.workId != _service.novelId) {
      throw StateError('production_canvas.work_mismatch');
    }
    if (history != null &&
        (!identical(history.shots, _service.shots) ||
            history.target != target)) {
      throw StateError('production_canvas.history_mismatch');
    }
  }

  @override
  final CanvasRef target;
  final ProductionCanvasService _service;
  final CanvasHistory? _history;
  String get _id => target.canvasId;

  @override
  Future<void> ensureSceneNodes() => _service.ensureSceneNodes(_id);

  @override
  Future<CanvasNode> ensureShotNode(String clipId) =>
      _service.write(_id, () async {
        final clip = await _service.shots.getShot(clipId);
        if (clip == null ||
            clip.episodeId != await _service.episodeForCanvas(_id)) {
          throw const StoryboardException('invalid_reference');
        }
        final node = await _service.ensureShotNode(clipId);
        if (node.canvasId != _id) {
          throw const StoryboardException('invalid_reference');
        }
        return node;
      });

  @override
  Future<CanvasNode> addImage() => _service.addImage(_id, history: _history);

  @override
  Future<CanvasNode> addAudio() => _service.addAudio(_id, history: _history);

  @override
  Future<CanvasNode> addText({String title = '', String content = ''}) =>
      _service.addText(_id, title: title, content: content, history: _history);

  @override
  Future<CanvasNode> addMedia(String assetId) =>
      _service.addMedia(_id, assetId, history: _history);

  @override
  Future<CanvasNode> addEditing(String title) =>
      _service.addEditing(_id, title: title, history: _history);

  @override
  Future<CanvasNode> addDirector(String title) =>
      _service.addDirector(_id, title, history: _history);

  @override
  Future<CanvasNode> addSubject({
    String? characterId,
    String? locationId,
    String? itemId,
  }) => _service.addSubject(
    _id,
    characterId: characterId,
    locationId: locationId,
    itemId: itemId,
    history: _history,
  );

  /// ID 的归属在写事务中检查。即使由无页面任务调用、未开启历史记录也不能跨画布写入。
  Future<T> _change<T>(
    String label,
    Iterable<String> ids,
    Future<T> Function() action,
  ) {
    final roots = ids.toSet();
    return withCanvasHistory(
      _history,
      _service.shots,
      label,
      roots,
      () => _service.write(_id, () async {
        await _service.requireCanvas(_id);
        for (final id in roots) {
          if ((await _service.db.canvasDao.getNodeById(id))?.canvasId != _id) {
            throw const StoryboardException('invalid_reference');
          }
        }
        return action();
      }),
    );
  }

  @override
  Future<void> applyLayout(
    Map<String, Offset> positions, {
    Map<String, Rect> groupFrames = const {},
  }) {
    final moves = {
      for (final entry in positions.entries)
        entry.key: (x: entry.value.dx, y: entry.value.dy),
    };
    final frames = Map.of(groupFrames);
    return _change('applyLayout', {...moves.keys, ...frames.keys}, () async {
      if (moves.isNotEmpty) {
        await _service.moveNodes(_id, moves);
      }
      for (final entry in frames.entries) {
        await _service.groups.resizeFree(entry.key, entry.value);
      }
    });
  }

  @override
  Future<void> removeNodes(Set<String> ids) =>
      _service.removeNodes(_id, Set.of(ids), history: _history);

  @override
  Future<void> renameNode(String id, String title) =>
      _service.renameNode(id, title, history: _history, expectedCanvasId: _id);

  @override
  Future<void> editText(
    String id, {
    Optional<String> title = const Optional.absent(),
    Optional<String> content = const Optional.absent(),
  }) => _change('editText', [
    id,
  ], () => _service.editText(id, title: title, content: content));

  @override
  Future<void> editStoryboardLayout(
    String id, {
    Optional<({int rows, int cols})> size = const Optional.absent(),
    Optional<String> ratio = const Optional.absent(),
    Optional<bool> numbered = const Optional.absent(),
  }) => _change(
    'editStoryboardLayout',
    [id],
    () => _service.groups.editStoryboardLayout(
      id,
      size: size,
      ratio: ratio,
      numbered: numbered,
    ),
  );

  @override
  Future<void> toFree(String id, Map<String, Size> sizes) =>
      _change('toFree', [id], () => _service.groups.toFree(id, sizes));

  @override
  Future<void> toStoryboard(String id, Map<String, Rect> rects) => _change(
    'toStoryboard',
    [id],
    () => _service.groups.toStoryboard(id, rects),
  );

  @override
  Future<void> ungroup(String id, {Map<String, Size> sizes = const {}}) =>
      _change('ungroup', [id], () => _service.groups.ungroup(id, sizes: sizes));

  @override
  Future<void> clearGroup(String id) =>
      _change('clearGroup', [id], () => _service.groups.clear(id));

  @override
  Future<void> renameGroup(String id, String title) =>
      _change('renameGroup', [id], () => _service.groups.rename(id, title));

  @override
  Future<void> swapSlot(String groupId, String memberId, int slot) => _change(
    'swapSlot',
    [groupId, memberId],
    () => _service.groups.swapSlot(groupId, memberId, slot),
  );

  @override
  Future<CanvasNode> fillSlot(String groupId, int slot, String assetId) =>
      _change('fillSlot', [
        groupId,
      ], () => _service.fillStoryboardSlot(groupId, slot, assetId));
}

/// 涉及片段和审阅历史的画布操作。连线增删按输入 ID 更新，始终保留其他作者的更改。
abstract interface class ProductionConnectionCommands {
  Future<CanvasNode> addVideo();
  Future<CanvasNode> copyVideo(String nodeId);
  Future<CanvasNode> addGroupReference(
    String groupId, {
    required bool video,
    required ProductionNodePlacement placement,
  });
  Future<void> connect(
    String sourceId,
    String targetId, {
    VideoInputRole? role,
  });
  Future<void> disconnect(String targetId, String inputId);
}

final class LocalProductionConnectionCommands
    extends LocalProductionCanvasCommands
    implements ProductionConnectionCommands {
  LocalProductionConnectionCommands(
    ProductionCanvasService service,
    CanvasRef target,
    this._overlay, {
    super.history,
  }) : super(service, target) {
    _overlay.checkScreenplayOwner(
      NovelContentService(service.db, novelId: service.novelId),
    );
  }

  final WorkingOverlayService _overlay;

  @override
  Future<CanvasNode> addVideo() =>
      _service.addFree(_id, overlay: _overlay, history: _history);

  @override
  Future<CanvasNode> copyVideo(String nodeId) => _change('copyVideo', [
    nodeId,
  ], () => _service.copyVideo(nodeId, overlay: _overlay));

  @override
  Future<CanvasNode> addGroupReference(
    String groupId, {
    required bool video,
    required ProductionNodePlacement placement,
  }) => _change(
    'addGroupReference',
    [groupId, ...placement.moves.keys],
    () => _service.addStoryboardReference(
      groupId,
      video: video,
      placement: placement,
      overlay: _overlay,
    ),
  );

  @override
  Future<void> connect(
    String sourceId,
    String targetId, {
    VideoInputRole? role,
  }) => _change('connect', [targetId], () async {
    final source = await _service.db.canvasDao.getNodeById(sourceId);
    if (source == null || source.canvasId != _id) {
      throw const StoryboardException('invalid_reference');
    }
    final (node: target, :clip, episodeId: _) = await _service.requireNodeScope(
      targetId,
    );
    if (target.clipId == null || clip == null) {
      throw const StoryboardException('invalid_reference');
    }
    if (source.type == canvasNodeTypeGroup) {
      await _service.attachStoryboardGroup(
        sourceId,
        targetId,
        overlay: _overlay,
      );
      return;
    }
    final current = clip.inputs;
    final ProductionInput input;
    if (source.type == canvasNodeTypeText) {
      if (current.any((i) => i.isPrompt && i.refId == sourceId)) {
        return;
      }
      input = ProductionInput.text(sourceId);
    } else {
      if (role == null) {
        throw const StoryboardException('invalid_config');
      }
      final previous = current
          .where(
            (i) =>
                i.refType == ProductionInputType.node &&
                i.refId == sourceId &&
                i.role == role,
          )
          .firstOrNull;
      final next = previous ?? ProductionInput.node(sourceId, role);
      input =
          previous == null &&
              target.type == canvasNodeTypeVideo &&
              !productionUsesFrames(shotVideoRequest(clip).mode)
          ? await _service.withDefaultVoice(next)
          : next;
    }
    final inputs = [
      for (final item in current)
        if (item.identity != input.identity) item,
      input,
    ];
    if (target.type == canvasNodeTypeAudio && !input.isPrompt) {
      await _service.audioQueries.references(
        _id,
        clip.modelId ?? '',
        inputs,
        providerId: clip.providerId,
      );
    }
    await _service.saveDraft(
      nodeId: targetId,
      values: const {},
      inputs: inputs,
      overlay: _overlay,
    );
  });

  @override
  Future<void> disconnect(String targetId, String inputId) =>
      _change('disconnect', [targetId], () async {
        final inputs = await _service.inputs(targetId);
        if (!inputs.any((i) => i.id == inputId)) {
          throw const StoryboardException('source_missing');
        }
        await _service.saveDraft(
          nodeId: targetId,
          values: const {},
          inputs: inputs.where((i) => i.id != inputId).toList(),
          overlay: _overlay,
        );
      });
}
