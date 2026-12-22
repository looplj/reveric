// 职责: 编排宫格裁切、高清任务和本地拼接，登记资产并事务维护分组与来源连线。
// 关联文件:
//   lib/shared/services/production/grid_split.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/widgets/production/grid/split_bar.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/file-access.md
import 'dart:io';
import 'dart:async';
import 'dart:ui';
import 'package:drift/drift.dart' show Value;
import '../../database/novel_content_database.dart';
import '../../models/asset_purpose.dart';
import '../../models/ai_provider.dart';
import '../../models/production/image_request.dart';
import '../../models/production/view_presets.dart';
import '../../logger/app_logger.dart';
import '../../utils/short_entity_id.dart';
import '../storyboard/service.dart';
import 'image_service.dart';
import 'image_generate_orchestrator.dart';
import 'view_derive_orchestrator.dart';
import '../../models/video/request.dart';
import 'canvas_service.dart';
import 'canvas_history.dart';
import 'ffmpeg_runner.dart';
import 'grid_split.dart';
import 'grid_stitch.dart';
import '../../models/work_ref.dart';
import 'asset_queries.dart';
import 'asset_resources.dart';
import 'inputs.dart';
import 'image_generation.dart';
import 'derived_placement.dart';
import '../../models/production/media.dart';
import '../../database/app_database.dart' show AssetRow;

final _log = AppLogger.forModule('Grid');

/// 支持的倍率必须同时满足分辨率与单张参考图能力，不能静默降级。
Set<int> gridUpscaleMultipliers(ProductionImageCapabilities capabilities) => {
  for (final factor in [2, 4])
    if (capabilities.resolutions.contains('${factor}K') &&
        capabilities.ratios.any((ratio) {
          try {
            capabilities.validate(
              prompt: 'upscale',
              ratio: ratio,
              resolution: '${factor}K',
              references: 1,
            );
            return true;
          } on FormatException {
            return false;
          }
        }))
      factor,
};

enum GridUpscaleStage { preparation, submission }

class GridUpscaleFailure {
  const GridUpscaleFailure({
    required this.title,
    required this.stage,
    required this.recorded,
    this.errorCode,
    this.message,
    this.taskId,
  });
  final String title;
  final GridUpscaleStage stage;
  final bool recorded;
  final String? errorCode, message, taskId;
}

class GridUpscaleResult {
  const GridUpscaleResult(this.group, this.failures, [this.results = const {}]);
  final CanvasNode group;
  final Map<String, GridUpscaleFailure> failures;
  final Map<String, Map<String, dynamic>> results;
}

typedef _GridSeed = ({ProductionImagePreview preview, String title});

/// 不把本机路径带出查询，画布和素材版本随选格一起固定。
typedef GridSource = ({
  CanvasRef canvas,
  String nodeId,
  String? clipId,
  String title,
  String episodeId,
  AssetResourceRef resource,
});

final class GridSelection {
  GridSelection(
    this.source, {
    required this.rows,
    required this.cols,
    Set<int> selected = const {},
  }) : selected = Set.unmodifiable(selected);
  final GridSource source;
  final int rows, cols;
  final Set<int> selected;
}

abstract interface class GridQueries {
  Future<GridSource> source(String nodeId, {CanvasRef? target});
  Future<Map<String, Rect>> memberRects(String groupId, {CanvasRef? target});
  Future<bool> imageMembers(CanvasRef target, List<CanvasNode> members);
}

abstract interface class GridCommands {
  Future<CanvasNode> split(
    GridSelection selection, {
    ProductionNodePlacement Function(Size size)? place,
    MediaCancellation? cancellation,
    void Function(int cell, AssetRow asset)? onImported,
    void Function(CanvasNode group, Map<int, String> members)? onCreated,
  });
  Future<CanvasNode> stitch(
    CanvasRef target, {
    required String groupId,
    required String title,
    required int background,
    required int foreground,
    required ProductionNodePlacement Function(Size) place,
  });
}

abstract interface class GridUpscaleCommands {
  Future<GridUpscaleResult> upscale(
    GridSelection selection, {
    required AiModelOption model,
    required int multiplier,
    ProductionNodePlacement Function(Size size)? place,
    MediaCancellation? cancellation,
    void Function(int cell, AssetRow asset)? onImported,
    void Function(CanvasNode group, Map<int, String> members)? onCreated,
  });
}

extension ProductionGridAccess on ProductionCanvasService {
  GridQueries get gridQueries => LocalGridQueries(this, localWorkRef(novelId));
  GridCommands gridCommands({CanvasHistory? history}) =>
      LocalGridCommands(this, history: history);
  GridUpscaleCommands gridUpscaleCommands(ImageTaskService jobs) =>
      LocalGridUpscaleCommands(this, jobs);
}

void _checkCanvas(ProductionCanvasService canvas, CanvasRef target) {
  if (target.work != localWorkRef(canvas.novelId)) {
    throw StateError('production_canvas.work_mismatch');
  }
}

/// 在内容库的同一次读取中固定节点与采用结果，再到素材库读取文件。
Future<String> _gridAssetId(
  ProductionCanvasService canvas,
  CanvasNode node,
  String episodeId, {
  ProductionClipRow? clip,
}) async {
  if (!isProductionGroupMemberType(node)) {
    throw const StoryboardException('invalid_reference');
  }
  if (node.mediaAssetId case final id?) {
    return id;
  }
  if (node.clipId case final id?) {
    final resolved = clip ?? await canvas.shots.getShot(id);
    if (resolved != null &&
        resolved.episodeId == episodeId &&
        resolved.kind == canvasNodeTypeImage &&
        resolved.adoptedAssetId != null) {
      return resolved.adoptedAssetId!;
    }
  }
  throw const StoryboardException('invalid_reference');
}

final class LocalGridQueries implements GridQueries {
  LocalGridQueries(this._canvas, this._work) {
    if (_work != localWorkRef(_canvas.novelId)) {
      throw StateError('production_canvas.work_mismatch');
    }
  }
  final ProductionCanvasService _canvas;
  final WorkRef _work;

  @override
  Future<GridSource> source(String nodeId, {CanvasRef? target}) async {
    if (target != null) {
      _checkCanvas(_canvas, target);
    }
    final (
      :node,
      :episodeId,
      :assetId,
    ) = await _canvas.db.transaction(() async {
      final (:node, :episodeId, :clip) = await _canvas.requireNodeScope(nodeId);
      if (target != null && node.canvasId != target.canvasId) {
        throw const StoryboardException('source_missing');
      }
      return (
        node: node,
        episodeId: episodeId,
        assetId: await _gridAssetId(_canvas, node, episodeId, clip: clip),
      );
    });
    final asset = await _canvas.requireAsset(
      assetId,
      type: 'image',
      checkFile: false,
    );
    return (
      canvas: (work: _work, canvasId: node.canvasId),
      nodeId: node.id,
      clipId: node.clipId,
      title: node.title,
      episodeId: episodeId,
      resource: libraryAssetFromRow(asset, _work.source).resource,
    );
  }

  @override
  Future<bool> imageMembers(CanvasRef target, List<CanvasNode> members) async {
    _checkCanvas(_canvas, target);
    final assets = LocalWorkAssets(_canvas.library.database, _work);
    for (final member in members) {
      if (member.canvasId != target.canvasId ||
          !isProductionGroupMemberType(member)) {
        return false;
      }
      if (member.mediaAssetId case final id?) {
        if ((await assets.get(id))?.type != 'image') {
          return false;
        }
      }
    }
    return true;
  }

  @override
  Future<Map<String, Rect>> memberRects(
    String groupId, {
    CanvasRef? target,
  }) async {
    if (target != null) {
      _checkCanvas(_canvas, target);
    }
    final group = await _canvas.requireNode(groupId);
    if (group.type != canvasNodeTypeGroup ||
        (target != null && group.canvasId != target.canvasId)) {
      throw const StoryboardException('source_missing');
    }
    final rects = <String, Rect>{};
    for (final member in await _canvas.groups.members(groupId)) {
      if (member.canvasId != group.canvasId) {
        throw const StoryboardException('invalid_reference');
      }
      double? aspect;
      if (member.clipId case final id?) {
        aspect = productionAspect((await _canvas.shots.getShot(id))?.ratio);
      } else if (member.mediaAssetId case final id?) {
        final asset = await _canvas.requireAsset(
          id,
          type: 'image',
          checkFile: false,
        );
        aspect = productionMediaAspect(asset.content);
      }
      rects[member.id] =
          Offset(member.x, member.y) &
          productionNodeSize(member, aspect: aspect, mediaType: 'image');
    }
    return rects;
  }
}

final class LocalGridCommands implements GridCommands {
  LocalGridCommands(this._canvas, {this._history});
  final ProductionCanvasService _canvas;
  final CanvasHistory? _history;

  @override
  Future<CanvasNode> split(
    GridSelection selection, {
    ProductionNodePlacement Function(Size size)? place,
    MediaCancellation? cancellation,
    void Function(int cell, AssetRow asset)? onImported,
    void Function(CanvasNode group, Map<int, String> members)? onCreated,
  }) => GridOrchestrator()._create(
    canvas: _canvas,
    selection: selection,
    place: place,
    cancellation: cancellation,
    onImported: onImported,
    onCreated: onCreated,
    history: _history,
  );

  @override
  Future<CanvasNode> stitch(
    CanvasRef target, {
    required String groupId,
    required String title,
    required int background,
    required int foreground,
    required ProductionNodePlacement Function(Size) place,
  }) async {
    _checkCanvas(_canvas, target);
    final (:layout, :ids) = await _canvas.db.transaction(() async {
      final (node: group, :episodeId, clip: _) = await _canvas.requireNodeScope(
        groupId,
      );
      if (group.canvasId != target.canvasId ||
          group.type != canvasNodeTypeGroup) {
        throw const StoryboardException('source_missing');
      }
      final layout = ProductionGroupLayout.fromStyle(group.style);
      if (layout is! StoryboardGroupLayout) {
        throw const StoryboardException('invalid_config');
      }
      final ids = <int, String>{};
      for (final member in await _canvas.groups.members(groupId)) {
        if (member.canvasId != target.canvasId ||
            ids.containsKey(member.sortOrder)) {
          throw const StoryboardException('invalid_reference');
        }
        ids[member.sortOrder] = await _gridAssetId(_canvas, member, episodeId);
      }
      return (layout: layout, ids: ids);
    });
    final inputs = <int, AssetResourceRef>{};
    for (final entry in ids.entries) {
      final asset = await _canvas.requireAsset(
        entry.value,
        type: 'image',
        checkFile: false,
      );
      inputs[entry.key] = libraryAssetFromRow(
        asset,
        target.work.source,
      ).resource;
    }
    final temporary = await Directory.systemTemp.createTemp(
      'reveric_grid_stitch_',
    );
    final handles = <AssetReadHandle>[];
    try {
      final files = <int, String>{};
      final resources = LocalAssetResources(_canvas.library);
      for (final entry in inputs.entries) {
        final handle = resources.open(entry.value, work: target.work);
        handles.add(handle);
        files[entry.key] = (await handle.file).path;
      }
      final file = File('${temporary.path}/stitch.png');
      await stitchProductionGrid(
        layout: layout,
        files: files,
        outputPath: file.path,
        background: background,
        foreground: foreground,
      );
      for (final input in inputs.values) {
        await _requireResource(_canvas, input);
      }
      final asset = await _canvas.library.importFile(
        file,
        name: '$title.png',
        novelId: target.work.workId,
        purpose: AssetPurpose.production_output,
        cancellation: MediaCancellation(),
        source: 'grid_stitch',
      );
      final size = storyboardStitchSize(layout);
      return await _canvas.addDerivedOutput(
        groupId,
        asset.id,
        expectedCanvasId: target.canvasId,
        title: title,
        placement: place(productionCardSize(size.width / size.height)),
      );
    } finally {
      try {
        await Future.wait(handles.map((handle) => handle.release()));
      } finally {
        await temporary.delete(recursive: true);
      }
    }
  }
}

Future<void> _requireResource(
  ProductionCanvasService canvas,
  AssetResourceRef resource,
) async {
  final row = await canvas.requireAsset(
    resource.asset.assetId,
    type: 'image',
    checkFile: false,
  );
  if (libraryAssetFromRow(row, localSource).resource != resource) {
    throw const StoryboardException('request_conflict');
  }
}

final class LocalGridUpscaleCommands implements GridUpscaleCommands {
  LocalGridUpscaleCommands(this.canvas, this.jobs);
  final ProductionCanvasService canvas;
  final ImageTaskService jobs;

  @override
  Future<GridUpscaleResult> upscale(
    GridSelection selection, {
    required AiModelOption model,
    required int multiplier,
    ProductionNodePlacement Function(Size size)? place,
    MediaCancellation? cancellation,
    void Function(int cell, AssetRow asset)? onImported,
    void Function(CanvasNode group, Map<int, String> members)? onCreated,
  }) async {
    _checkCanvas(canvas, selection.source.canvas);
    final commands = canvas.imageGenerationCommands(jobs);
    final selected = selection.selected;
    final provider = await canvas.inputQueries.provider(model.providerId);
    if (selected.isEmpty ||
        provider == null ||
        !provider.enabled ||
        !provider.imageModels.contains(model.model) ||
        model.kind != AiModelKind.image) {
      throw const StoryboardException('invalid_config');
    }
    final capabilities = ProductionImageCapabilities(provider, model.model);
    if (!gridUpscaleMultipliers(capabilities).contains(multiplier)) {
      throw const StoryboardException('invalid_config');
    }
    final seeds = <String, _GridSeed>{};
    final group = await GridOrchestrator()._create(
      canvas: canvas,
      selection: selection,
      place: place,
      upscale: (capabilities: capabilities, multiplier: multiplier),
      seeds: seeds,
      cancellation: cancellation,
      onImported: onImported,
      onCreated: onCreated,
    );
    final results = <String, Map<String, dynamic>>{};
    final failures = <String, GridUpscaleFailure>{};
    for (final entry in seeds.entries) {
      String? failureId;
      final preview = entry.value.preview;
      var stage = GridUpscaleStage.preparation;
      String? preparedTaskId;
      try {
        if (cancellation?.cancelled == true) {
          throw const MediaException(MediaFailure.cancelled);
        }
        stage = GridUpscaleStage.submission;
        final prepared = Completer<String>();
        final job = commands.submit(
          preview,
          onPrepared: (id) async {
            preparedTaskId = id;
            if (cancellation?.cancelled == true) {
              await commands.cancel(preview.sourceId, id);
              throw const MediaException(MediaFailure.cancelled);
            }
            prepared.complete(id);
          },
        );
        // 后台失败由本次已建行的任务处理；建行前失败交由下面的独立边界处理。
        final taskId = await Future.any([prepared.future, job]);
        results[entry.key] = {'ok': true, 'submitted': true, 'task_id': taskId};
      } catch (error, stack) {
        _log.error(
          'image preparation/submission failed node=${entry.key}',
          error: error,
          stackTrace: stack,
        );
        var recorded = false;
        try {
          if (cancellation?.cancelled != true) {
            failureId =
                preparedTaskId ??
                buildShortEntityId(ShortEntityIdType.generationTask);
            await jobs.recordSubmissionFailure(
              preview,
              provider.type,
              error,
              stack,
              taskId: failureId,
            );
            recorded = true;
          }
        } catch (recordError, recordStack) {
          _log.error(
            'failed to record rejected task node=${entry.key}',
            error: recordError,
            stackTrace: recordStack,
          );
        }
        failures[entry.key] = GridUpscaleFailure(
          title: entry.value.title,
          stage: stage,
          recorded: recorded,
          errorCode: error is MediaException
              ? error.reason.name
              : error is StoryboardException
              ? error.code
              : 'internal',
          message: error is StoryboardException
              ? 'StoryboardException(${error.code})'
              : error.toString(),
          taskId: preparedTaskId ?? (recorded ? failureId : null),
        );
      }
    }
    return GridUpscaleResult(
      group,
      Map.unmodifiable(failures),
      Map.unmodifiable(results),
    );
  }
}

class GridOrchestrator {
  Future<CanvasNode> _create({
    required ProductionCanvasService canvas,
    required GridSelection selection,
    ProductionNodePlacement Function(Size size)? place,
    MediaCancellation? cancellation,
    void Function(int cell, AssetRow asset)? onImported,
    void Function(CanvasNode group, Map<int, String> members)? onCreated,
    ({ProductionImageCapabilities capabilities, int multiplier})? upscale,
    Map<String, _GridSeed>? seeds,
    CanvasHistory? history,
  }) async {
    final GridSelection(source: input, :rows, :cols, :selected) = selection;
    final token = cancellation ?? MediaCancellation();
    if (token.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    _checkCanvas(canvas, input.canvas);
    if (history != null &&
        (!identical(history.shots, canvas.shots) ||
            history.target != input.canvas)) {
      throw StateError('production_canvas.history_mismatch');
    }
    final sourceNodeId = input.nodeId;
    final current = await canvas.gridQueries.source(
      sourceNodeId,
      target: input.canvas,
    );
    if (current.clipId != input.clipId || current.resource != input.resource) {
      throw const StoryboardException('request_conflict');
    }
    final temporary = await Directory.systemTemp.createTemp(
      'reveric_grid_split_',
    );
    final handle = LocalAssetResources(
      canvas.library,
    ).open(input.resource, work: input.canvas.work);
    try {
      final crops = await splitProductionGrid(
        sourcePath: (await handle.file).path,
        directory: temporary.path,
        rows: rows,
        cols: cols,
        selected: selected,
        cancellation: token,
      );
      await _requireResource(canvas, input.resource);
      final assets = <String>[];
      for (final crop in crops) {
        if (token.cancelled) {
          throw const MediaException(MediaFailure.cancelled);
        }
        final asset = await canvas.library.importFile(
          File(crop.path),
          name: '${current.title} ${crop.row + 1}-${crop.col + 1}.png',
          novelId: canvas.novelId,
          purpose: AssetPurpose.production_output,
          cancellation: token,
          source: 'grid_split',
        );
        assets.add(asset.id);
        onImported?.call(crop.index, asset);
      }
      final ratio = productionNearestRatio(
        crops.first.width / crops.first.height,
      );
      final layout = selected.isEmpty
          ? StoryboardGroupLayout(rows: rows, cols: cols, ratio: ratio)
          : StoryboardGroupLayout.fitting(crops.length, ratio: ratio);
      final placement =
          place?.call(layout.frameSize) ??
          await defaultProductionDerivedPlacement(
            canvas,
            sourceNodeId,
            layout.frameSize,
          );
      final memberMap = <int, String>{};
      final group = await withCanvasHistory(
        history,
        canvas.shots,
        'splitGroup',
        placement.moves.keys,
        () => canvas.write(sourceNodeId, () async {
          final source = await canvas.requireNode(sourceNodeId);
          if (source.canvasId != input.canvas.canvasId ||
              source.clipId != input.clipId) {
            throw const StoryboardException('source_missing');
          }
          await canvas.moveNodes(input.canvas.canvasId, placement.moves);
          final members = <String>[];
          for (final (index, asset) in assets.indexed) {
            if (token.cancelled) {
              throw const MediaException(MediaFailure.cancelled);
            }
            final crop = crops[index];
            final CanvasNode member;
            if (upscale == null) {
              member = await canvas.addMedia(input.canvas.canvasId, asset);
            } else {
              final config = upscale;
              final ratio = nearestImageRatio(
                crop.width,
                crop.height,
                config.capabilities.ratios,
              );
              final reference = ProductionInput.asset(
                asset,
                VideoInputRole.reference_image,
              );
              const preset = ImageGenerationPreset(
                method: ImageGenerationMethod.upscale,
              );
              config.capabilities.validate(
                prompt: preset.assemble('', reference.id),
                ratio: ratio,
                resolution: '${config.multiplier}K',
                references: 1,
              );
              member = await canvas.addImage(input.canvas.canvasId);
              final clip = (await canvas.shots.getShot(member.clipId!))!;
              await canvas.shots.apply(clip.id, {
                ...canvas.shots.snapshot(clip),
                'title': '${current.title} ${crop.row + 1}-${crop.col + 1}',
                'prompt': '',
                'provider_id': config.capabilities.provider.id,
                'model_id': config.capabilities.model,
                'ratio': ratio,
                'resolution': '${config.multiplier}K',
              });
              await canvas.shots.restoreInputs(clip.id, [reference.toJson()]);
              await canvas.db.canvasDao.updateActiveNodeFields(
                member.id,
                CanvasNodesCompanion(
                  style: Value({
                    ...?member.style,
                    'imageGeneration': preset.toJson(),
                  }),
                ),
              );
            }
            await canvas.db.canvasDao.updateActiveNodeFields(
              member.id,
              CanvasNodesCompanion(
                title: Value(
                  '${current.title} ${crop.row + 1}-${crop.col + 1}',
                ),
              ),
            );
            if (seeds != null) {
              // 建组时组装本次执行的各格请求；后续编辑不改写请求，也不再逐格比较旧快照。
              // 保留请求内容，供提交失败时记录该格的失败历史。
              seeds[member.id] = (
                preview: await canvas.imageGenerationQueries.preview(member.id),
                title: '${current.title} ${crop.row + 1}-${crop.col + 1}',
              );
            }
            members.add(member.id);
            memberMap[crop.index] = member.id;
          }
          return canvas.createStoryboardGroup(
            input.canvas.canvasId,
            layout: layout,
            origin: Offset(placement.at.x, placement.at.y),
            memberIds: members,
            sourceNodeId: sourceNodeId,
          );
        }),
      );
      onCreated?.call(group, Map.unmodifiable(memberMap));
      return group;
    } finally {
      try {
        await handle.release();
      } finally {
        await temporary.delete(recursive: true);
      }
    }
  }
}
