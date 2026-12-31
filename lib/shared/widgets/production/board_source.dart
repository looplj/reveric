// 职责: 统一制片画布节点的只读数据源，收口本机服务与快照在媒体播放、封面元信息和任务反馈上的差异。
// 关联文件:
//   lib/shared/widgets/production/board.dart
//   lib/shared/widgets/production/node_card.dart
//   lib/shared/widgets/production/inline_media.dart
//   lib/shared/widgets/production/editing_node.dart
//   lib/shared/widgets/production/view/panorama_node.dart
//   lib/shared/providers/remote_previews.dart
//   lib/shared/services/remote_access/previews.dart
//   lib/shared/providers/production_canvas.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md

import 'dart:typed_data';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../database/app_database.dart' show AssetRow;
import '../../database/novel_content_database.dart';
import '../../models/production/panorama.dart';
import '../../models/production/library_asset.dart';
import '../../models/work_ref.dart';
import '../../providers/asset_resources.dart';
import '../../providers/director.dart';
import '../../providers/editing.dart';
import '../../providers/production_panorama.dart';
import '../../providers/storyboard.dart';
import '../../providers/remote_previews.dart';
import '../../services/remote_access/previews.dart';
import '../../services/compose/library.dart';
import '../../services/editing/compose_sources.dart';
import '../../services/production/canvas_service.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../../services/production/panorama_service.dart';
import 'history_region.dart';
import 'panorama/controller.dart';
import 'panorama/texture.dart';
import 'task_status.dart';

/// 卡片内联播放的资源租约；关闭时释放本机回环代理（本地文件为空操作）。
typedef ProductionPlaybackLease = ({Future<String> path, VoidCallback close});

typedef ProductionPanoramaBinding = ({
  PanoramaController controller,
  Future<PanoramaTexture> Function() load,
});

/// 剪辑或导演台节点的统一封面元信息，屏蔽本机流与快照 Provider 的差异。
typedef ProductionProjectMeta = ({
  String? title,
  int? frames,
  int? fps,
  int? version,
  bool missing,
  bool canOpen,
  Future<Uint8List?> Function(bool render, MediaCancellation? cancellation)?
  readFrame,
  Object? frameKey,
});

const ProductionProjectMeta _emptyProjectMeta = (
  title: null,
  frames: null,
  fps: null,
  version: null,
  missing: false,
  canOpen: false,
  readFrame: null,
  frameKey: null,
);

/// 画布节点的统一只读数据源。写操作仍通过 [service] 单独控制，纯渲染路径不依赖 `service == null` 猜来源。
sealed class ProductionBoardSource {
  const ProductionBoardSource({required this.target, required this.readOnly});

  final CanvasRef target;
  final bool readOnly;

  WorkRef get work => target.work;

  /// 本机画布服务；仅本地模式存在，供写操作与本机独有交互使用。
  ProductionCanvasService? get service;

  /// 快照模式按素材 ID 查目录；本机模式由 `service.library` 监听数据库行。
  LibraryAsset? assetFor(String? assetId);

  ProductionPanoramaBinding usePanorama(
    WidgetRef ref,
    CanvasNode node,
    String assetId,
    AssetRow? localAsset,
  );

  /// 打开一条可用于全局播放器的路径（本地直接解析文件路径，快照按需建立回环代理）。
  ProductionPlaybackLease openPlayback(
    BuildContext context, {
    String? filePath,
    LibraryAsset? asset,
  });

  /// 为剪辑/导演台节点订阅标题、时长与封面读取器；普通节点直接透传空元信息。
  Widget buildProjectMeta(
    BuildContext context,
    CanvasNode node,
    Widget Function(BuildContext context, ProductionProjectMeta meta) builder,
  );

  /// 渲染生成节点上的任务状态浮层。
  Widget buildTaskStatus(
    BuildContext context, {
    required CanvasNode node,
    required ProductionClipRow? clip,
    ProductionTaskActions? actions,
  });
}

/// 本机画布数据源：基于 [ProductionCanvasService] 订阅本机数据库、渲染器与任务状态。
final class LocalProductionBoardSource extends ProductionBoardSource {
  LocalProductionBoardSource(
    this.localService, {
    required super.target,
    required super.readOnly,
  });

  final ProductionCanvasService localService;
  late final _tasks = localService.clipTasks;

  @override
  ProductionCanvasService get service => localService;

  @override
  LibraryAsset? assetFor(String? assetId) => null;

  @override
  ProductionPanoramaBinding usePanorama(
    WidgetRef ref,
    CanvasNode node,
    String assetId,
    AssetRow? localAsset,
  ) {
    final image = useMemoized(() => panoramaTarget(work, node, localAsset!), [
      work,
      node.id,
      node.canvasId,
      node.clipId,
      localAsset,
    ]);
    final controller = ref.watch(
      productionPanoramaProvider((
        service: localService,
        target: image,
        readOnly: readOnly,
      )),
    );
    final access = ref.watch(productionPanoramaServiceProvider(localService));
    final load = useMemoized(
      () =>
          () => access.texture(image),
      [access, image],
    );
    return (controller: controller, load: load);
  }

  @override
  ProductionPlaybackLease openPlayback(
    BuildContext context, {
    String? filePath,
    LibraryAsset? asset,
  }) => (
    path: Future.value(localService.library.resolvePath(filePath!)),
    close: () {},
  );

  @override
  Widget buildProjectMeta(
    BuildContext context,
    CanvasNode node,
    Widget Function(BuildContext context, ProductionProjectMeta meta) builder,
  ) {
    if (node.editingId case final editingId?) {
      return _LocalEditingMeta(
        service: localService,
        target: target,
        editingId: editingId,
        builder: builder,
      );
    }
    if (node.stagingId case final stagingId?) {
      return _LocalStagingMeta(
        service: localService,
        target: target,
        stagingId: stagingId,
        readOnly: readOnly,
        builder: builder,
      );
    }
    return builder(context, _emptyProjectMeta);
  }

  @override
  Widget buildTaskStatus(
    BuildContext context, {
    required CanvasNode node,
    required ProductionClipRow? clip,
    ProductionTaskActions? actions,
  }) => ProductionTaskStatus.node(
    access: _tasks,
    clipId: node.clipId!,
    clip: clip,
    feedback: null,
    actions: actions,
  );
}

/// 只读快照数据源：基于已订阅的素材目录与跨来源 Provider 渲染，不依赖本机服务。
final class SnapshotProductionBoardSource extends ProductionBoardSource {
  const SnapshotProductionBoardSource({
    required super.target,
    required this.lookup,
  }) : super(readOnly: true);

  final LibraryAsset? Function(String id) lookup;

  @override
  ProductionCanvasService? get service => null;

  @override
  LibraryAsset? assetFor(String? assetId) =>
      assetId == null ? null : lookup(assetId);

  @override
  ProductionPanoramaBinding usePanorama(
    WidgetRef ref,
    CanvasNode node,
    String assetId,
    AssetRow? localAsset,
  ) {
    final resource = lookup(assetId)!.resource;
    final controller = useMemoized(
      () => PanoramaController(
        initial: PanoramaView.fromStyle(node.style)!,
        save: (_) async {},
      ),
      [node.id, work, resource],
    );
    useEffect(() => controller.dispose, [controller]);
    final resources = ref.watch(assetResourcesProvider(work.source));
    final load = useMemoized(
      () => () async {
        final handle = resources.open(resource, work: work);
        try {
          final file = await handle.file;
          return await PanoramaTextures.acquire(file.path, resource: resource);
        } finally {
          await handle.release();
        }
      },
      [resources, work, resource],
    );
    return (controller: controller, load: load);
  }

  @override
  ProductionPlaybackLease openPlayback(
    BuildContext context, {
    String? filePath,
    LibraryAsset? asset,
  }) {
    final lease = ProviderScope.containerOf(context, listen: false).listen(
      remotePlaybackUriProvider((work: work, resource: asset!.resource)).future,
      (_, _) {},
    );
    return (
      path: lease.read().then((uri) => uri.toString()),
      close: lease.close,
    );
  }

  @override
  Widget buildProjectMeta(
    BuildContext context,
    CanvasNode node,
    Widget Function(BuildContext context, ProductionProjectMeta meta) builder,
  ) {
    final projectId = node.editingId ?? node.stagingId;
    if (projectId == null) {
      return builder(context, _emptyProjectMeta);
    }
    return Consumer(
      builder: (context, ref, _) {
        final poster = ref.watch(
          productionNodePosterProvider((
            target: PreviewTarget(canvas: target, id: projectId),
            editing: node.editingId != null,
          )),
        );
        final cover = poster.value;
        return builder(context, (
          title: cover?.title,
          frames: cover?.frames,
          fps: cover?.fps,
          version: cover?.version,
          missing: poster.hasError,
          canOpen: false,
          readFrame: cover?.read == null
              ? null
              : (render, _) async => render ? await cover!.read!() : null,
          frameKey: cover?.version,
        ));
      },
    );
  }

  @override
  Widget buildTaskStatus(
    BuildContext context, {
    required CanvasNode node,
    required ProductionClipRow? clip,
    ProductionTaskActions? actions,
  }) {
    if (clip == null) {
      return const SizedBox.shrink();
    }
    return Consumer(
      builder: (_, ref, _) => ProductionTaskStatus.node(
        access: null,
        clipId: node.clipId!,
        clip: clip,
        feedback: ref
            .watch(
              productionClipTaskFeedbackProvider((
                work: work,
                clipId: clip.id,
                adoptedAssetId: clip.adoptedAssetId,
              )),
            )
            .value,
        actions: null,
      ),
    );
  }
}

class _LocalEditingMeta extends HookConsumerWidget {
  const _LocalEditingMeta({
    required this.service,
    required this.target,
    required this.editingId,
    required this.builder,
  });
  final ProductionCanvasService service;
  final CanvasRef target;
  final String editingId;
  final Widget Function(BuildContext context, ProductionProjectMeta meta)
  builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queries = ProductionHistoryScope.queriesFor(context, service);
    final editing = useStream(
      useMemoized(() => queries.watchEditing(target, editingId), [
        queries,
        target,
        editingId,
      ]),
      preserveState: false,
    );
    final renderer = ref.watch(editingPostersProvider(service));
    final row = editing.data;
    final scripts = useMemoized(() {
      if (row == null) {
        return null;
      }
      final ids = {
        for (final (ref, _) in row.document.scripts)
          if (ref.revision == null) ref.composeId,
      };
      if (ids.isEmpty) {
        return null;
      }
      return ComposeLibrary.publicationsFor(
        target.work.workId,
      ).where(ids.contains).map((_) => Object());
    }, [row, target.work]);
    final published = useStream(scripts).data;
    final missing =
        editing.hasError ||
        (editing.connectionState == ConnectionState.active && row == null);
    return builder(context, (
      title: row?.title,
      frames: row?.document.totalFrames,
      fps: row?.document.fps,
      version: row?.revision,
      missing: missing,
      canOpen: !missing && row != null,
      readFrame: row == null
          ? null
          : (render, cancellation) async => render
                ? await renderer.firstFrame(
                    row.document,
                    cancellation: cancellation!,
                  )
                : null,
      frameKey: (renderer, row?.revision, published),
    ));
  }
}

class _LocalStagingMeta extends HookConsumerWidget {
  const _LocalStagingMeta({
    required this.service,
    required this.target,
    required this.stagingId,
    required this.readOnly,
    required this.builder,
  });
  final ProductionCanvasService service;
  final CanvasRef target;
  final String stagingId;
  final bool readOnly;
  final Widget Function(BuildContext context, ProductionProjectMeta meta)
  builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queries = ProductionHistoryScope.queriesFor(context, service);
    final staging = useStream(
      useMemoized(() => queries.watchStaging(target, stagingId), [
        queries,
        target,
        stagingId,
      ]),
      preserveState: false,
    ).data;
    final poster = readOnly
        ? ref.watch(
            galleryDirectorPosterProvider((
              canvas: service,
              stagingId: stagingId,
            )),
          )
        : ref.watch(
            directorPreviewsProvider((
              target: (work: target.work, stagingId: stagingId),
              canvas: service,
            )),
          );
    final update = useStream(useMemoized(() => poster.updates, [poster])).data;
    return builder(context, (
      title: staging?.title,
      frames: null,
      fps: null,
      version: staging?.version,
      missing: false,
      canOpen: true,
      readFrame: (render, _) =>
          poster.read(document: render ? staging?.document : null),
      frameKey: (poster, update, staging?.version),
    ));
  }
}
