// 职责: 按作品、画布和素材版本读取全景、保存视角并串行登记截图与派生节点。
// 关联文件:
//   lib/shared/providers/production_panorama.dart
//   lib/shared/widgets/production/panorama/capture.dart
//   lib/shared/services/production/canvas_service.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/file-access.md
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import '../../database/novel_content_database.dart';
import '../../logger/app_logger.dart';
import '../../models/asset_purpose.dart';
import '../../models/production/panorama.dart';
import '../../models/work_ref.dart';
import '../../widgets/production/panorama/capture.dart';
import '../../widgets/production/panorama/texture.dart';
import 'canvas_service.dart';
import 'ffmpeg_runner.dart';
import 'asset_queries.dart';
import 'asset_resources.dart';
import 'derived_placement.dart';
import '../../models/production/view_presets.dart';
import '../../models/production/media.dart';
import '../../database/app_database.dart' show AssetRow;
import '../storyboard/service.dart';

final _log = AppLogger.forModule('Panorama');

typedef PanoramaCaptureRequest = ({PanoramaView view, String name});
typedef PanoramaRender =
    Future<Uint8List> Function(ui.Image image, PanoramaView view, ui.Size size);

enum PanoramaCaptureStage { render, write, register, placement }

class PanoramaCaptureFailure {
  const PanoramaCaptureFailure(this.stage, this.error);
  final PanoramaCaptureStage stage;
  final Object error;
}

class PanoramaCaptureResult {
  PanoramaCaptureResult(
    this.nodes,
    this.failures, {
    this.byView = const {},
    this.viewFailures = const {},
    this.registeredAssets = const {},
  });
  final List<CanvasNode> nodes;
  final Map<String, PanoramaCaptureFailure> failures;
  final Map<int, CanvasNode> byView;
  final Map<int, PanoramaCaptureFailure> viewFailures;
  final Map<int, AssetRow> registeredAssets;
}

bool isProductionPanoramaSource(CanvasNode node) =>
    {canvasNodeTypeImage, canvasNodeTypeMedia}.contains(node.type) &&
    (PanoramaView.fromStyle(node.style) != null ||
        (node.type == canvasNodeTypeImage &&
            ImageGenerationPreset.fromStyle(node.style).method ==
                ImageGenerationMethod.panorama));

typedef PanoramaTarget = ({
  CanvasRef canvas,
  String nodeId,
  String? clipId,
  AssetResourceRef resource,
});
typedef PanoramaSource = ({
  PanoramaTarget target,
  CanvasNode node,
  String episodeId,
});

PanoramaTarget panoramaTarget(WorkRef work, CanvasNode node, AssetRow asset) =>
    (
      canvas: (work: work, canvasId: node.canvasId),
      nodeId: node.id,
      clipId: node.clipId,
      resource: libraryAssetFromRow(asset, work.source).resource,
    );

abstract interface class PanoramaQueries {
  Future<PanoramaSource> source(WorkRef work, String nodeId);
  Future<PanoramaTexture> texture(PanoramaTarget target);
}

abstract interface class PanoramaCommands {
  Future<void> setView(
    PanoramaTarget target,
    PanoramaView? view, {
    bool onlyIfActive = false,
  });
  Future<PanoramaCaptureResult> capture(
    PanoramaTarget target,
    List<PanoramaCaptureRequest> requests, {
    MediaCancellation? cancellation,
    bool arrangeSiblings = false,
  });
}

abstract interface class PanoramaAccess
    implements PanoramaQueries, PanoramaCommands {}

class PanoramaService implements PanoramaAccess {
  PanoramaService(this.canvas, {this.render = PanoramaCapture.render});
  final ProductionCanvasService canvas;
  final PanoramaRender render;
  bool _capturing = false;

  @override
  Future<PanoramaSource> source(WorkRef work, String nodeId) async {
    if (work != localWorkRef(canvas.novelId)) {
      throw StateError('production_canvas.work_mismatch');
    }
    final (:node, :episodeId, :clip) = await canvas.requireNodeScope(nodeId);
    if (node.type != canvasNodeTypeMedia && node.type != canvasNodeTypeImage) {
      throw const StoryboardException('invalid_reference');
    }
    if (node.clipId != null && clip?.episodeId != episodeId) {
      throw const StoryboardException('invalid_reference');
    }
    final assetId = node.mediaAssetId ?? clip?.adoptedAssetId;
    if (assetId == null) {
      throw const StoryboardException('invalid_reference');
    }
    final asset = await canvas.requireAsset(
      assetId,
      type: 'image',
      checkFile: false,
    );
    return (
      target: panoramaTarget(work, node, asset),
      node: node,
      episodeId: episodeId,
    );
  }

  Future<CanvasNode> _check(PanoramaTarget target) async {
    final current = await source(target.canvas.work, target.nodeId);
    if (current.target != target) {
      throw const StoryboardException('request_conflict');
    }
    return current.node;
  }

  @override
  Future<void> setView(
    PanoramaTarget target,
    PanoramaView? view, {
    bool onlyIfActive = false,
  }) async {
    if (target.canvas.work != localWorkRef(canvas.novelId)) {
      throw StateError('production_canvas.work_mismatch');
    }
    await canvas.setPanoramaView(
      target.nodeId,
      view,
      onlyIfActive: onlyIfActive,
      expectedCanvasId: target.canvas.canvasId,
      expectedClipId: target.clipId,
      checkClipId: true,
      expectedAssetId: target.resource.asset.assetId,
      expectedAssetVersion: target.resource.version,
    );
  }

  Future<PanoramaTexture> _openTexture(PanoramaTarget target) async {
    final handle = LocalAssetResources(
      canvas.library,
    ).open(target.resource, work: target.canvas.work);
    try {
      final file = await handle.file;
      return await PanoramaTextures.acquire(
        file.path,
        resource: target.resource,
      );
    } finally {
      await handle.release();
    }
  }

  @override
  Future<PanoramaTexture> texture(PanoramaTarget target) async {
    if (!isProductionPanoramaSource(await _check(target))) {
      throw const StoryboardException('invalid_reference');
    }
    return _openTexture(target);
  }

  @override
  Future<PanoramaCaptureResult> capture(
    PanoramaTarget target,
    List<PanoramaCaptureRequest> requests, {
    MediaCancellation? cancellation,
    bool arrangeSiblings = false,
  }) async {
    final nodeId = target.nodeId;
    if (_capturing || requests.isEmpty || requests.length > 4) {
      throw StateError('Invalid or active capture');
    }
    requests = List.unmodifiable(requests);
    for (final request in requests) {
      request.view.validate();
    }
    final token = cancellation ?? MediaCancellation();
    void checkCancelled() {
      if (token.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
    }

    _capturing = true;
    try {
      checkCancelled();
      final source = await _check(target);
      if (!isProductionPanoramaSource(source)) {
        throw const StoryboardException('invalid_reference');
      }
      final size = panoramaCaptureSize(
        (await canvas.shots.requireSettings()).ratio,
      );
      final placement = arrangeSiblings
          ? await defaultProductionDerivedPlacement(
              canvas,
              nodeId,
              ui.Size(
                requests.length == 1 ? 300 : 640,
                requests.length <= 2 ? 300 : 640,
              ),
            )
          : null;
      final origin =
          placement?.at ??
          panoramaGroupOrigin(
            source,
            await canvas.db.canvasDao.getNodesByCanvas(source.canvasId),
            requests.length,
          );
      final texture = await _openTexture(target);
      try {
        final temporary = await Directory.systemTemp.createTemp(
          'reveric_panorama_capture_',
        );
        try {
          final completed = <CanvasNode>[];
          final failures = <String, PanoramaCaptureFailure>{};
          final byView = <int, CanvasNode>{};
          final viewFailures = <int, PanoramaCaptureFailure>{};
          final registered = <int, AssetRow>{};
          for (final (index, request) in requests.indexed) {
            var stage = PanoramaCaptureStage.render;
            try {
              checkCancelled();
              final bytes = await render(texture.image, request.view, size);
              checkCancelled();
              stage = PanoramaCaptureStage.write;
              final file = await File(
                '${temporary.path}/$index.png',
              ).writeAsBytes(bytes, flush: true);
              checkCancelled();
              stage = PanoramaCaptureStage.register;
              // 已加载的图可在退出预览后继续取景；原图归属或版本变化时不可再登记截图。
              final asset = await canvas.requireAsset(
                target.resource.asset.assetId,
                type: 'image',
                checkFile: false,
              );
              if (libraryAssetFromRow(
                    asset,
                    target.canvas.work.source,
                  ).resource !=
                  target.resource) {
                throw const StoryboardException('request_conflict');
              }
              checkCancelled();
              final saved = await canvas.library.importFile(
                file,
                name: '${request.name}.png',
                novelId: canvas.novelId,
                purpose: AssetPurpose.production_output,
                cancellation: token,
                source: 'panorama_capture',
              );
              registered[index] = saved;
              stage = PanoramaCaptureStage.placement;
              final node = await canvas.addDerivedOutput(
                nodeId,
                saved.id,
                title: request.name,
                expectedCanvasId: target.canvas.canvasId,
                placement: (
                  at: (
                    x: origin.x + (index % 2) * 340,
                    y: origin.y + (index ~/ 2) * 340,
                  ),
                  moves: placement?.moves ?? {},
                ),
              );
              completed.add(node);
              byView[index] = node;
            } catch (error, stack) {
              final failure = PanoramaCaptureFailure(stage, error);
              failures[request.name] = failure;
              viewFailures[index] = failure;
              _log.error(
                'capture failed index=$index node=$nodeId',
                error: error,
                stackTrace: stack,
              );
            }
          }
          return PanoramaCaptureResult(
            completed,
            failures,
            byView: Map.unmodifiable(byView),
            viewFailures: Map.unmodifiable(viewFailures),
            registeredAssets: Map.unmodifiable({
              for (final entry in registered.entries)
                if (!byView.containsKey(entry.key)) entry.key: entry.value,
            }),
          );
        } finally {
          await temporary.delete(recursive: true);
        }
      } finally {
        texture.dispose();
      }
    } finally {
      _capturing = false;
    }
  }
}

/// 整组先找空位，空槽也为失败的方向保留，保证四向始终是同一 2×2 布局。
({double x, double y}) panoramaGroupOrigin(
  CanvasNode source,
  List<CanvasNode> nodes,
  int count,
) {
  final x = source.x + math.max(source.width ?? 300, 300) + 120;
  var y = source.y;
  final width = count == 1 ? 300.0 : 640.0;
  final height = count <= 2 ? 300.0 : 640.0;
  while (nodes.any(
    (n) => ui.Rect.fromLTWH(
      n.x,
      n.y,
      math.max(n.width ?? 300, 300),
      math.max(n.height ?? 300, 300),
    ).inflate(24).overlaps(ui.Rect.fromLTWH(x, y, width, height)),
  )) {
    y += height + 40;
  }
  return (x: x, y: y);
}
