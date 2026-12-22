// 职责: 按作品、画布和目标片段读取生成输入，校验来源并保存有序草稿。
// 关联文件:
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/production/generate_orchestrator.dart
//   lib/shared/services/ai/tools_storyboard.dart
//   lib/shared/widgets/production/composer.dart

import '../../database/app_database.dart' show AiProvider, AssetRow;
import '../../database/novel_content_database.dart';
import '../../models/audio/request.dart';
import '../../models/production/image_request.dart';
import '../../models/video/request.dart';
import '../../models/work_ref.dart';
import '../novel_content.dart';
import '../storyboard/edit_orchestrator.dart';
import '../storyboard/service.dart';
import '../working_overlay.dart';
import 'canvas_service.dart';

typedef ProductionInputTarget = ({
  CanvasRef canvas,
  String nodeId,
  String clipId,
});
typedef ProductionInputSnapshot = ({
  CanvasNode node,
  ProductionClipRow clip,
  List<ProductionInput> inputs,
  Map<String, String> texts,
  Map<String, String> nodeAssets,
});

/// 保留原输入 ID 和用途，按快照中的采用结果读取文件，避免异步探测期间换图。
extension FrozenProductionInputs on ProductionInputSnapshot {
  ProductionInput media(ProductionInput input) {
    if (input.refType == ProductionInputType.asset) {
      return input;
    }
    final assetId = nodeAssets[input.refId];
    if (assetId == null || input.isPrompt) {
      throw const StoryboardException('invalid_reference');
    }
    return ProductionInput(
      id: input.id,
      refType: ProductionInputType.asset,
      refId: assetId,
      role: input.role,
    );
  }
}

abstract interface class ProductionInputQueries {
  Stream<List<AiProvider>> watchProviders();
  Future<AiProvider?> provider(String id);
  Future<String> mediaType(String assetId);
  Future<ProductionClipRow> draft(ProductionInputTarget target);
  Future<ProductionInputSnapshot> generation(String nodeId);
  Future<AssetRow> asset(ProductionInput input, {String? canvasId});
  Stream<AssetRow> watchAsset(ProductionInput input, {String? canvasId});
  Future<String> name(ProductionInput input, {required String canvasId});
  Future<Map<String, String>> texts(
    List<ProductionInput> inputs, {
    String? canvasId,
  });
}

void _check(ProductionCanvasService service, WorkRef work) {
  if (work.source != localSource || work.workId != service.novelId) {
    throw StateError('production_canvas.work_mismatch');
  }
}

Future<CanvasNode> _target(
  ProductionCanvasService service,
  ProductionInputTarget target,
) async {
  _check(service, target.canvas.work);
  final node = await service.requireNode(target.nodeId);
  if (node.canvasId != target.canvas.canvasId ||
      node.clipId != target.clipId ||
      !node.isGenerationNode) {
    throw const StoryboardException('source_missing');
  }
  return node;
}

final class LocalProductionInputQueries implements ProductionInputQueries {
  LocalProductionInputQueries(this._service, WorkRef work) {
    _check(_service, work);
  }
  final ProductionCanvasService _service;

  @override
  Stream<List<AiProvider>> watchProviders() =>
      _service.library.database.aiProviderDao.watchAll();

  @override
  Future<AiProvider?> provider(String id) =>
      _service.library.database.aiProviderDao.getById(id);

  @override
  Future<String> mediaType(String assetId) async =>
      (await _service.requireAsset(assetId)).type;

  @override
  Future<ProductionClipRow> draft(ProductionInputTarget target) =>
      _service.db.transaction(() async {
        await _target(_service, target);
        return (await _service.shots.getShot(target.clipId))!;
      });

  // 草稿可保留失效引用供用户修复。提交时才展开文本并检查依赖图。
  @override
  Future<ProductionInputSnapshot> generation(String nodeId) =>
      _service.db.transaction(() async {
        final node = await _service.requireNode(nodeId);
        if (!node.isGenerationNode) {
          throw const StoryboardException('invalid_config');
        }
        final clip = (await _service.shots.getShot(node.clipId!))!;
        if (clip.kind != node.type) {
          throw const StoryboardException('invalid_config');
        }
        final inputs = List<ProductionInput>.unmodifiable(clip.inputs);
        final text = await texts(inputs, canvasId: node.canvasId);
        final sources = inputs
            .where((i) => !i.isPrompt)
            .map((i) => i.sourceNodeId)
            .nonNulls
            .toSet();
        final assets = <String, String>{};
        if (sources.isNotEmpty) {
          final graph = await _service.content(node.canvasId);
          for (final source in graph.nodes) {
            if (!sources.contains(source.id)) {
              continue;
            }
            final asset =
                source.mediaAssetId ??
                graph.clips[source.clipId]?.adoptedAssetId;
            if (asset != null) {
              assets[source.id] = asset;
            }
            _service.checkAcyclic(source.id, nodeId, graph);
          }
        }
        return (
          node: node,
          clip: clip,
          inputs: inputs,
          nodeAssets: Map<String, String>.unmodifiable(assets),
          texts: Map<String, String>.unmodifiable(text),
        );
      });

  @override
  Future<Map<String, String>> texts(
    List<ProductionInput> inputs, {
    String? canvasId,
  }) => _service.promptTexts(inputs, canvasId: canvasId);

  @override
  Future<AssetRow> asset(ProductionInput input, {String? canvasId}) =>
      _service.inputAsset(input, canvasId: canvasId);

  @override
  Stream<AssetRow> watchAsset(ProductionInput input, {String? canvasId}) =>
      _service.watchInputAsset(input, canvasId: canvasId);

  @override
  Future<String> name(ProductionInput input, {required String canvasId}) =>
      _service.inputName(input, canvasId: canvasId);
}

abstract interface class ProductionInputCommands {
  Future<void> saveVideo(
    ProductionInputTarget target, {
    required VideoRequest request,
    required String title,
    required String? providerId,
    required List<ProductionInput> inputs,
  });
  Future<void> saveImage(
    ProductionInputTarget target, {
    required ProductionImageDraft draft,
    required List<ProductionInput> inputs,
  });
  Future<void> saveAudio(
    ProductionInputTarget target, {
    required String prompt,
    required String? providerId,
    required String? modelId,
    required List<ProductionInput> inputs,
    required AudioRequestDefaults parameters,
  });
  Future<void> saveDraft(
    ProductionInputTarget target, {
    required Map<String, dynamic> values,
    required List<ProductionInput> inputs,
    required ShotEditOrigin origin,
  });
  Future<ProductionClipRow> createClipWithInputs({
    required List<ProductionInput> inputs,
    required ShotEditOrigin origin,
    String? sceneId,
    String? episodeId,
    required Map<String, dynamic> values,
  });
  Future<void> validate(
    ProductionInputTarget target, {
    required Map<String, dynamic> values,
    required List<ProductionInput> inputs,
    required ShotEditOrigin origin,
  });
}

final class LocalProductionInputCommands implements ProductionInputCommands {
  LocalProductionInputCommands(this._service, WorkRef work, this._overlay) {
    _check(_service, work);
    _overlay.checkScreenplayOwner(
      NovelContentService(_service.db, novelId: work.workId),
    );
  }
  final ProductionCanvasService _service;
  final WorkingOverlayService _overlay;

  Future<void> _save(
    ProductionInputTarget target,
    String? kind,
    Future<void> Function() save,
  ) => _service.write(target.nodeId, () async {
    final node = await _target(_service, target);
    if (kind != null && node.type != kind) {
      throw const StoryboardException('invalid_config');
    }
    await save();
  });

  @override
  Future<void> saveVideo(
    ProductionInputTarget target, {
    required VideoRequest request,
    required String title,
    required String? providerId,
    required List<ProductionInput> inputs,
  }) => _save(
    target,
    canvasNodeTypeVideo,
    () => _service.save(
      nodeId: target.nodeId,
      request: request,
      title: title,
      providerId: providerId,
      inputs: inputs,
      overlay: _overlay,
    ),
  );
  @override
  Future<void> saveImage(
    ProductionInputTarget target, {
    required ProductionImageDraft draft,
    required List<ProductionInput> inputs,
  }) => _save(
    target,
    canvasNodeTypeImage,
    () => _service.saveImage(
      nodeId: target.nodeId,
      draft: draft,
      inputs: inputs,
      overlay: _overlay,
    ),
  );
  @override
  Future<void> saveAudio(
    ProductionInputTarget target, {
    required String prompt,
    required String? providerId,
    required String? modelId,
    required List<ProductionInput> inputs,
    required AudioRequestDefaults parameters,
  }) => _save(
    target,
    canvasNodeTypeAudio,
    () => _service.saveAudio(
      nodeId: target.nodeId,
      prompt: prompt,
      providerId: providerId,
      modelId: modelId,
      inputs: inputs,
      parameters: parameters,
      overlay: _overlay,
    ),
  );
  @override
  Future<void> saveDraft(
    ProductionInputTarget target, {
    required Map<String, dynamic> values,
    required List<ProductionInput> inputs,
    required ShotEditOrigin origin,
  }) => _save(
    target,
    null,
    () => _service.saveDraft(
      nodeId: target.nodeId,
      values: values,
      inputs: inputs,
      origin: origin,
      overlay: _overlay,
    ),
  );
  @override
  Future<ProductionClipRow> createClipWithInputs({
    required List<ProductionInput> inputs,
    required ShotEditOrigin origin,
    String? sceneId,
    String? episodeId,
    required Map<String, dynamic> values,
  }) => _service.createClipWithInputs(
    overlay: _overlay,
    inputs: inputs,
    origin: origin,
    sceneId: sceneId,
    episodeId: episodeId,
    values: values,
  );
  @override
  Future<void> validate(
    ProductionInputTarget target, {
    required Map<String, dynamic> values,
    required List<ProductionInput> inputs,
    required ShotEditOrigin origin,
  }) async => _service.validateInputs(
    node: await _target(_service, target),
    values: values,
    inputs: inputs,
    origin: origin,
  );
}

extension ProductionInputAccess on ProductionCanvasService {
  ProductionInputTarget inputTarget(CanvasNode node) => (
    canvas: (work: localWorkRef(novelId), canvasId: node.canvasId),
    nodeId: node.id,
    clipId: node.clipId ?? (throw const StoryboardException('source_missing')),
  );
  ProductionInputQueries get inputQueries =>
      LocalProductionInputQueries(this, localWorkRef(novelId));
  ProductionInputCommands inputCommands(WorkingOverlayService overlay) =>
      LocalProductionInputCommands(this, localWorkRef(novelId), overlay);
}
