// 职责: 用同一套 flow 画布展示本机和远端的制作快照，在编辑模式下同步回库。
// 关联文件:
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/widgets/production/node_card.dart
//   lib/desktop/features/production/region.dart
//   lib/desktop/features/canvas/widgets/canvas_board.dart
//   lib/shared/widgets/canvas/floating_cluster.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
//   assets/translations/en/canvas.json
//   assets/translations/zh-CN/canvas.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/performance.md

import '../../providers/production_canvas.dart';
import '../../models/provider_model.dart';
import '../../hooks/use_ai_providers.dart';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mobx/mobx.dart' show Computed, ObservableMap, runInAction;
import 'package:reveric/third/flow/vyuh_node_flow/lib/src/editor/element_scope.dart';
import 'package:reveric/third/flow/vyuh_node_flow/lib/src/editor/drag_session.dart';
// layer_provider / unbounded_widgets 未在库 barrel 导出，直接引 src(与 canvas_ai_focus_layer.dart 同一先例)。
import 'package:reveric/third/flow/vyuh_node_flow/lib/src/editor/unbounded_widgets.dart';
import 'package:reveric/third/flow/vyuh_node_flow/lib/src/plugins/layer_provider.dart';
import '../../components/dotted_border_box.dart';
import '../../components/reveric_context_menu.dart';
import '../../database/app_database.dart' show AiProvider;
import '../../models/production/asset_content.dart';
import '../../database/novel_content_database.dart';
import '../../models/production/library_asset.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/video/request.dart';
import '../../models/audio/request.dart';
import '../../models/audio/channels.dart';
import '../../models/production/panorama.dart';
import '../../models/work_ref.dart';
import '../../providers/production_media.dart';
import '../../providers/production_panorama.dart';
import '../../services/production/canvas_service.dart';
import '../../services/storyboard/service.dart' show StoryboardException;
import '../../services/production/generate_orchestrator.dart';
import '../../services/production/tidy_layout.dart';
import '../../theme/theme.dart';
import '../app_background.dart';
import 'panorama/fullscreen.dart';
import '../../../third/flow/vyuh_node_flow.dart' as flow;
import '../canvas/canvas_palette.dart';
import '../canvas/floating_cluster.dart';
import '../canvas/glass.dart';
import '../canvas/zoom_control.dart';
import 'canvas_controls.dart' show ProductionAddDock, positionProductionTools;
import 'connection_flow.dart';
import 'connection_style.dart';
import '../../services/production/derived_placement.dart';
export '../../services/production/derived_placement.dart'
    show productionSceneBand, productionScenePositions;
import 'interaction.dart';
import 'platform_adapter.dart';
import 'grid/group_node.dart';
import 'grid/cell.dart';
import 'grid/outlet.dart';
import 'grid/group_titles.dart';
import 'grid/session.dart';
import 'board_source.dart';
import 'node_card.dart';
import 'node_title.dart';
import 'selection_layer.dart';
import 'selection_actions.dart';
import 'view/region.dart';
import 'support.dart';
import 'history_region.dart';
import 'task_status.dart' show ProductionTaskActions;

const double _minZoom = .15;
const double _maxZoom = productionCanvasMaxZoom;
const double _zoomStep = 1.25;

/// 视频节点左侧的输入口、所有可输出节点右侧的输出口。
const _portIn = 'in';
const _portOut = 'out';

/// flow 节点只带 DB 节点 id；渲染时按 id 取最新的库内容。
typedef _BoardController = flow.NodeFlowController<String, String>;

/// 让外部读到当前镜头和布局：新建节点放在视口中心，视频处理产物按画布上的实际布局落位。
class ProductionBoardCamera {
  Offset? Function()? _center;
  ProductionNodePlacement? Function(
    String sourceId, {
    required bool audio,
    Size? size,
  })?
  _placeDerived;

  /// 视口中心对应的画布坐标（与节点 x / y 同一坐标系）；画布还没布局时为 null。
  Offset? get center => _center?.call();

  /// 源节点下一个视频处理产物的落点和让位移动，见 [productionDerivedPlacement]；
  /// 画布没挂载或源节点不在画布上时为 null，由服务层自己找空位。
  ProductionNodePlacement? placeDerived(
    String sourceId, {
    required bool audio,
    Size? size,
  }) => _placeDerived?.call(sourceId, audio: audio, size: size);
}

class ProductionBoard extends StatelessWidget {
  const ProductionBoard({
    super.key,
    required ProductionCanvasService this.service,
    required this.canvasId,
    required this.selected,
    this.revealed,
    required this.segments,
    required this.segmentLabels,
    required this.sceneLabels,
    this.onAddSegment,
    required this.onSelect,
    this.onPaste,
    this.importProgress,
    this.onContextMenu,
    this.onStoryboardCellContextMenu,
    required this.onClear,
    this.beforeRemoveSelection,
    required this.onConnect,
    this.onDisconnect,
    this.onCreateGroupReference,
    required this.onOpenDirector,
    this.onPreviewText,
    required this.camera,
    this.bar,
    this.composer,
    this.composerTrailingInset = 0,
    this.composerBottomInset = 0,
    this.tools,
    this.topInset = 0,
    this.primaryAction,
    this.controls = const [],
    this.empty,
    this.taskActions,
    this.readOnly = false,
  }) : _bound = null;

  /// 已由工作区订阅的画布和素材快照。只读端不装配本机数据库、模型或编辑命令。
  ProductionBoard.snapshot({
    super.key,
    required CanvasRef target,
    required ProductionCanvasSnapshot snapshot,
    required Map<String, LibraryAsset> assets,
    required this.selected,
    this.revealed,
    required this.segments,
    required this.segmentLabels,
    required this.sceneLabels,
    required this.onSelect,
    required this.onClear,
    required this.camera,
    this.controls = const [],
    this.topInset = 0,
    this.composerBottomInset = 0,
    this.tools,
    this.bar,
    this.empty,
    this.onOpenDirector,
    this.onPreviewText,
  }) : _bound = (target: target, snapshot: snapshot, assets: assets),
       canvasId = target.canvasId,
       readOnly = true,
       service = null,
       onAddSegment = null,
       onPaste = null,
       importProgress = null,
       onContextMenu = null,
       onStoryboardCellContextMenu = null,
       beforeRemoveSelection = null,
       onConnect = null,
       onDisconnect = null,
       onCreateGroupReference = null,
       composer = null,
       composerTrailingInset = 0,
       primaryAction = null,
       taskActions = null;

  final ({
    CanvasRef target,
    ProductionCanvasSnapshot snapshot,
    Map<String, LibraryAsset> assets,
  })?
  _bound;
  final ProductionCanvasService? service;
  final String canvasId;
  final String? selected;

  /// 只平移到这个节点、不选中（第二栏点场次时）；[selected] 优先。
  final String? revealed;

  /// 本集片段（成片顺序），用来画场次色带。
  final List<ProductionClipRow> segments;

  /// 片段 id → 「段 x-y」。
  final Map<String, String> segmentLabels;

  /// 场次 id → 色带标题；按场次顺序，包含还没有片段的场次。
  final Map<String, String> sceneLabels;

  /// 场次色带底部的「分镜」：在这一场末尾新建片段。为 null 时不显示。
  final ValueChanged<String>? onAddSegment;
  final ValueChanged<CanvasNode> onSelect;
  final VoidCallback? onPaste;
  final ValueListenable<double?>? importProgress;

  /// 节点右键：节点已选中，[at] 是全局坐标。
  final void Function(CanvasNode node, Offset at)? onContextMenu;
  final void Function(CanvasNode node, Offset at)? onStoryboardCellContextMenu;

  /// 点画布空白处。
  final VoidCallback onClear;
  final Future<bool> Function()? beforeRemoveSelection;

  /// 连线松手、且有可用用途时调用；[at] 是落点的全局坐标。
  final void Function(CanvasNode source, CanvasNode target, Offset at)?
  onConnect;
  final void Function(String groupId, bool video, Offset at)?
  onCreateGroupReference;
  final Future<void> Function(String inputId, String targetNodeId)?
  onDisconnect;

  /// 导演台节点卡片上的「打开导演台」。
  final ValueChanged<CanvasNode>? onOpenDirector;

  /// 只读模式下双击文本节点时打开文本预览弹窗。
  final ValueChanged<CanvasNode>? onPreviewText;
  final ProductionBoardCamera camera;
  final Widget? empty;

  /// 贴在选中节点上沿的工具条。
  final Widget? bar;

  /// 贴在选中视频节点下沿的生成输入框。
  final Widget? composer;

  /// 画布右侧被浮层占住的宽度（展开的 AI 浮窗），输入框不进这块。
  final double composerTrailingInset;

  /// 画布底部浮动控件占用的高度；节点下方的输入区不压到它们上面。
  final double composerBottomInset;

  /// 夹在「适应视图」和缩放百分比之间的画布工具，跟随工具簇排列。
  final Widget? tools;

  /// 画布上沿被悬浮工具条占住的高度，贴节点的浮层不进这块。
  final double topInset;

  /// 画布底部居中的「＋」添加节点入口。
  final Widget? primaryAction;

  /// 画布四角的其他浮动控件（已用 [Positioned] 定位）。
  final List<Widget> controls;

  /// 节点卡片上失败提醒的动作。
  final ProductionTaskActions? taskActions;

  /// 只读查看模式（画布画廊或远程作品）：允许平移、缩放、选中与媒体预览，禁止拖拽、连线、编辑与删除。
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    if (_bound case final data?) {
      return HookConsumer(
        key: ValueKey(data.target),
        builder: (context, ref, _) {
          // 目录会整批替换。保留画布身份，节点按各自的资源版本刷新。
          final catalog = useRef(data.assets)..value = data.assets;
          final source = useMemoized(
            () => SnapshotProductionBoardSource(
              target: data.target,
              lookup: (id) => catalog.value[id],
            ),
            [data.target],
          );
          final assets = useMemoized(
            () => {
              for (final item in data.assets.values)
                item.id: (type: item.type, content: item.content),
            },
            [data.assets],
          );
          return _buildBoard(
            context,
            ref,
            source,
            AsyncSnapshot.withData(ConnectionState.active, data.snapshot),
            assets: assets,
          );
        },
      );
    }
    final local = service!;
    final target = local.canvasRef(canvasId);
    final queries = ProductionHistoryScope.queriesFor(context, local);
    return HookConsumer(
      key: ValueKey(target),
      builder: (context, ref, _) {
        final source = useMemoized(
          () => LocalProductionBoardSource(
            local,
            target: target,
            readOnly: readOnly,
          ),
          [local, target, readOnly],
        );
        final content = useStream(
          useMemoized(() => queries.watchSnapshot(target), [queries, target]),
          preserveState: false,
        );
        final providers = useGenerationProviders(local).data;
        final assets = useStream(
          useMemoized(() => local.workAssets.watchAll(), [local]),
        ).data;
        return _buildBoard(
          context,
          ref,
          source,
          content,
          providers: providers,
          assets: {
            if (assets != null)
              for (final item in assets)
                item.id: (type: item.type, content: item.content),
          },
        );
      },
    );
  }

  Widget _buildBoard(
    BuildContext context,
    WidgetRef ref,
    ProductionBoardSource source,
    AsyncSnapshot<ProductionCanvasSnapshot> content, {
    List<AiProvider>? providers,
    required Map<String, ({String type, AssetContent? content})> assets,
  }) {
    final platform = ProductionPlatformAdapter.maybeOf(context);
    final touch = platform?.touch == true;
    final history = ProductionHistoryScope.maybeOf(context)?.history;
    final service = this.service;
    final target = _bound?.target ?? service!.canvasRef(canvasId);
    late final commands = service!.commandsFor(canvasId, history: history);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final appBackgroundActive =
        !touch && ref.watch(appBackgroundActiveProvider);
    final fontFamily = Theme.of(context).textTheme.bodyMedium?.fontFamily;
    // NodeFlowTheme 按引用比较；每次 build 新建会让 editor 换主题，所有节点和连线跟着重建。
    final flowTheme = useMemoized(
      () => _flowTheme(
        canvasFlowTheme(
          colors,
          typo,
          appBackgroundActive,
          fontFamily: fontFamily,
        ),
        colors,
      ),
      [colors, typo, appBackgroundActive, fontFamily],
    );
    final bands = useMemoized(_BandLayer.new, [service, target]);
    final controller = useMemoized(
      () => _BoardController(
        config: flow.NodeFlowConfig(
          minZoom: _minZoom,
          maxZoom: _maxZoom,
          showAttribution: false,
          scrollToZoom: false,
          plugins: [
            // 与构思画布同款：节点主题全透明、视觉全靠 nodeBuilder，默认 LOD
            // 缩小后关掉节点内容会让卡片整片消失，只放开 showNodeContent。
            ...flow.NodeFlowConfig.defaultPlugins().where(
              (plugin) => plugin is! flow.LodPlugin,
            ),
            flow.LodPlugin(
              minVisibility: flow.DetailVisibility.minimal.copyWith(
                showNodeContent: true,
              ),
            ),
            bands,
            ProductionGroupTitles(),
            ProductionSelectionLayer(groupBounds: bands.selectedBounds),
            ProductionConnectionFlow(colors),
          ],
        ),
      ),
      [bands],
    );
    useEffect(() => controller.dispose, [controller]);
    final paste = useRef<VoidCallback?>(null)
      ..value = readOnly ? null : onPaste;
    final pasteLabel = context.t(LocaleKeys.commonPaste);
    useEffect(() {
      controller.shortcuts.registerAction(
        _PasteImageAction(pasteLabel, () => paste.value),
      );
      return null;
    }, [controller, pasteLabel]);
    final textTitle = useMemoized(ProductionNodeTitle.new);
    useEffect(() => textTitle.dispose, [textTitle]);
    // 平移也会换掉 viewport 值；标题只跟放大倍数走，倍数不变时不让每张卡片的标题重建。
    final headerScale = useMemoized(
      () => Computed(
        () => productionHeaderScale(controller.viewportObservable.value.zoom),
      ),
      [controller],
    );
    final compact = useMemoized(
      () => Computed(
        () => controller.viewportObservable.value.zoom < productionCompactZoom,
      ),
      [controller],
    );

    // 场次节点不进 flow：色带图层负责绘制与拖动，已删除场次的场次节点不显示。
    final allNodes = content.data?.nodes ?? const <CanvasNode>[];
    final nodes = [
      for (final n in allNodes)
        if (n.type != canvasNodeTypeScene) n,
    ];
    final sceneNodes = [
      for (final n in allNodes)
        if (sceneLabels.containsKey(n.sceneId)) n,
    ];
    final edges = content.data?.edges ?? const <ProductionConnection>[];
    final byId = {for (final n in nodes) n.id: n};
    final membersByParent = <String, List<CanvasNode>>{};
    for (final node in nodes) {
      final parentId = node.parentId;
      if (parentId != null) {
        (membersByParent[parentId] ??= []).add(node);
      }
    }
    // 拖线时同步判断落点：视频节点的生成方式随库更新，素材类型不会变、查一次即可。
    // 片段比例同一条 stream 带出，卡片尺寸跟着画面比例走。
    final clipInfo = content.data?.clips.map(
      (id, row) => MapEntry(id, (
        mode: VideoMode.values.byName(row.referenceMode),
        aspect: productionAspect(row.ratio),
        modelId: row.modelId,
        providerId: row.providerId,
        adoptedAssetId: row.adoptedAssetId,
      )),
    );
    final modes = clipInfo;
    final providersById = {
      for (final provider in providers ?? []) provider.id: provider,
    };
    // 素材卡片按入库宽高布局，与 Agent 落点、分组转换共用同一尺寸来源。
    Size sizeOf(CanvasNode node) {
      final clip = clipInfo == null ? null : clipInfo[node.clipId];
      final parent = byId[node.parentId];
      final layout = parent?.type == canvasNodeTypeGroup
          ? ProductionGroupLayout.fromStyle(parent!.style)
          : null;
      return productionNodeSize(
        node,
        groupCellSize: layout is StoryboardGroupLayout ? layout.cellSize : null,
        mediaType: assets[node.mediaAssetId]?.type,
        aspect: node.clipId != null
            ? clip?.aspect
            : productionMediaAspect(assets[node.mediaAssetId]?.content),
      );
    }

    // 点未选中节点的标题：先由画布完成选中（可能被未保存的编辑拦下），选中落定后再进入标题编辑。
    final titleRequest = useRef<({String id, DateTime at})?>(null);
    useEffect(() {
      final request = titleRequest.value;
      titleRequest.value = null;
      if (request == null ||
          request.id != selected ||
          DateTime.now().difference(request.at) > const Duration(seconds: 1)) {
        return null;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          textTitle.starters[request.id]?.call();
        }
      });
      return null;
    }, [selected]);
    controller.resolvePlugin<ProductionGroupTitles>()!
      ..headerScale = (() => headerScale.value)
      ..onTitleTap = readOnly
          ? null
          : ((id) => titleRequest.value = (id: id, at: DateTime.now()))
      ..labels = {
        for (final (index, group)
            in nodes.where((n) => n.type == canvasNodeTypeGroup).indexed)
          group.id:
              ProductionGroupLayout.fromStyle(group.style)
                  is StoryboardGroupLayout
              ? context.t(
                  LocaleKeys.productionGroupCount,
                  namedArgs: {
                    'title': group.title.isEmpty
                        ? context.t(LocaleKeys.productionGroupStoryboard)
                        : group.title,
                    'count': '${membersByParent[group.id]?.length ?? 0}',
                  },
                )
              : group.title.isEmpty
              ? '${context.t(LocaleKeys.productionGroupFree)} ${index + 1}'
              : group.title,
      };

    final sizeKey = nodes
        .map((n) {
          final size = sizeOf(n);
          return '${size.width}x${size.height}';
        })
        .join('|');
    final sceneKey = sceneNodes.map((n) => n.id).join('|');
    final scenePositions = useMemoized(
      () =>
          productionScenePositions([...nodes, ...sceneNodes], segments, sizeOf),
      [content.data, segments, sizeKey, sceneKey],
    );
    final latestScenePositions = useRef(scenePositions)..value = scenePositions;
    // 画布打开期间新加的场次：补上场次节点，色带随 stream 出现。
    final anchoredScenes = {for (final n in allNodes) ?n.sceneId};
    final missingScenes = [
      for (final id in sceneLabels.keys)
        if (!anchoredScenes.contains(id)) id,
    ].join('|');
    useEffect(() {
      if (!readOnly && content.hasData && missingScenes.isNotEmpty) {
        productionRun(context, commands.ensureSceneNodes);
      }
      return null;
    }, [content.hasData, missingScenes, readOnly, target, service]);
    // nodeBuilder / 事件回调里按 id 取最新快照，不随 stream 重建回调。
    final latest = useRef(byId)..value = byId;
    // 选中、拖动开始和 z 序变化都会让 flow 对每个节点重跑 nodeBuilder；
    // 输入没变就交回同一个 widget，只重建真正变了的卡片。
    final nodeWidgets = useMemoized(
      () => <String, ({Object inputs, Widget widget})>{},
      [controller],
    );
    nodeWidgets.removeWhere((id, _) => !byId.containsKey(id));
    final callbacks = (
      select: onSelect,
      clear: onClear,
      director: onOpenDirector,
    );
    final latestCallbacks = useRef(callbacks)..value = callbacks;
    final latestOnPreviewText = useRef(onPreviewText)..value = onPreviewText;
    final hasPreviewText = onPreviewText != null;
    final contextMenus = useRef((onContextMenu, onStoryboardCellContextMenu))
      ..value = (onContextMenu, onStoryboardCellContextMenu);
    final latestTaskActions = useRef(taskActions)..value = taskActions;
    final hasTaskActions = taskActions != null;
    // 上层每次 build 都会新建 taskActions；卡片只拿转发到最新值的稳定实例，缓存才能命中。
    final cardTaskActions = useMemoized(
      () => hasTaskActions
          ? ProductionTaskActions(
              openResults: (clipId) =>
                  latestTaskActions.value!.openResults(clipId),
              retrySave: (task) => latestTaskActions.value!.retrySave(task),
            )
          : null,
      [hasTaskActions],
    );
    final interaction = useMemoized(
      () => ProductionBoardInteraction(controller),
      [controller],
    );
    final sceneForClip = {
      for (final segment in segments) segment.id: ?segment.sceneId,
    };
    interaction.sceneForNode = {
      for (final node in nodes) node.id: ?sceneForClip[node.clipId],
    };
    interaction.storyboardParents = {
      for (final node in nodes)
        if (byId[node.parentId] case final parent?)
          if (parent.type == canvasNodeTypeGroup &&
              ProductionGroupLayout.fromStyle(parent.style)
                  is StoryboardGroupLayout)
            node.id: parent.id,
    };
    controller.resolvePlugin<ProductionGroupTitles>()!.titled = {
      for (final node in nodes)
        if (node.type != canvasNodeTypeGroup &&
            !interaction.storyboardParents.containsKey(node.id))
          node.id,
    };
    final edgeIds = {for (final e in edges) e.id};
    // 导演台导出结果：有 staging_output 入边的素材节点。
    final outputIds = {
      for (final e in edges)
        if (e.type == canvasEdgeTypeStagingOutput) e.targetNodeId,
    };
    // 视频处理产物：有 derived_output 入边的素材节点。
    final derivedIds = {
      for (final e in edges)
        if (e.type == canvasEdgeTypeDerivedOutput) e.targetNodeId,
    };
    final latestEdgeIds = useRef(edgeIds)..value = edgeIds;
    final latestEdges = useRef(edges)..value = edges;
    final assetTypes = assets.map((id, item) => MapEntry(id, item.type));
    final latestModes = useRef(modes)..value = modes;
    final latestProviders = useRef(providersById)..value = providersById;
    final latestAssetTypes = useRef(assetTypes)..value = assetTypes;
    final previewing = useRef(false);
    // 点节点选中时不移动镜头；只有从外部（列表、第二栏）选中才定位。
    final tapped = useRef<String?>(null);
    final fitted = useRef(false);

    // 分组外框和成员都映射到外框 id，整组一起移动。
    Map<String, String> groupOf() => {
      for (final node in latest.value.values)
        if (node.type == canvasNodeTypeGroup)
          node.id: node.id
        else if (latest.value[node.parentId]?.type == canvasNodeTypeGroup)
          node.id: node.parentId!,
    };

    // 落点与整理用的布局：flow 里此刻的节点，加上各场的场次节点。有片段的场次节点
    // 跟着片段走（片段最左、最上的位置），空场次取色带当前的位置；场次节点随所在场次一起移动。
    ({Map<String, Rect> rects, Map<String, String> sceneOf}) layout() {
      final rects = {
        for (final node in controller.nodes.values)
          node.id: node.position.value & node.size.value,
      };
      final sceneOf = {...interaction.sceneForNode};
      for (final MapEntry(key: sceneId, value: anchor)
          in bands.anchors.entries) {
        final members = [
          for (final entry in interaction.sceneForNode.entries)
            if (entry.value == sceneId) ?rects[entry.key],
        ];
        rects[anchor.id] = members.isEmpty
            ? productionSceneAnchorRect(bands.anchorAt(sceneId), empty: true)
            : productionSceneAnchorRect(
                Offset(
                  members.map((r) => r.left).reduce(math.min),
                  members.map((r) => r.top).reduce(math.min),
                ),
                empty: false,
              );
        sceneOf[anchor.id] = sceneId;
      }
      return (rects: rects, sceneOf: sceneOf);
    }

    camera._center = () {
      final bounds = controller.visibleGraphBounds;
      return bounds.isEmpty ? null : bounds.center;
    };
    // 用 flow 里此刻的位置和渲染尺寸（含拖动中、场次重排后的位置），不读库里的坐标。
    camera._placeDerived = (sourceId, {required audio, Size? size}) {
      final source = controller.getNode(sourceId);
      if (source == null) {
        return null;
      }
      final (:rects, :sceneOf) = layout();
      return productionDerivedPlacement(
        sourceId: sourceId,
        size: size ?? (audio ? productionAudioNodeSize : source.size.value),
        nodes: rects,
        groupOf: groupOf(),
        sceneOf: sceneOf,
        siblings: [
          for (final edge in latestEdges.value)
            if (edge.type == canvasEdgeTypeDerivedOutput &&
                edge.sourceNodeId == sourceId)
              edge.targetNodeId,
        ],
      );
    };

    // 库内容按 id 增量对齐到 flow：增删节点和连线、替换连线端点、挪位置，不整图重载，
    // 视口和选中态原地不动；节点内容变化由 nodeBuilder 读最新快照。
    useEffect(() {
      if (!content.hasData) {
        return null;
      }
      for (final id in controller.nodes.keys.toList()) {
        if (!byId.containsKey(id)) {
          controller.removeNode(id);
        }
      }
      for (final node in nodes) {
        final position = scenePositions[node.id] ?? Offset(node.x, node.y);
        final existing = controller.getNode(node.id);
        final size = sizeOf(node);
        // 尺寸变了要整节点重建：端口 offset 在建节点时按高度算好。
        if (existing == null ||
            existing.size.value != size ||
            existing.locked !=
                (readOnly ||
                    interaction.storyboardParents.containsKey(node.id))) {
          controller.addNode(
            _flowNode(
                node,
                colors,
                size: size,
                locked:
                    readOnly ||
                    interaction.storyboardParents.containsKey(node.id),
                derived:
                    outputIds.contains(node.id) || derivedIds.contains(node.id),
                headerScale: () => headerScale.value,
              )
              ..position.value = position
              ..selected.value = existing?.selected.value ?? false
              ..zIndex.value = existing?.zIndex.value ?? 0,
          );
        } else if (existing.position.value != position &&
            !existing.dragging.value) {
          controller.setNodePosition(node.id, position);
        }
      }
      for (final row in nodes.where((n) => n.type == canvasNodeTypeGroup)) {
        final group = controller.getNode(row.id) as ProductionFlowGroup;
        final groupMembers = membersByParent[row.id] ?? const <CanvasNode>[];
        group.layout = ProductionGroupLayout.fromStyle(row.style);
        group.slots = {
          for (final member in groupMembers) member.sortOrder: member.id,
        };
        final members = {for (final member in groupMembers) member.id};
        for (final id in group.nodeIds.difference(members)) {
          group.removeNode(id);
        }
        for (final id in members.difference(group.nodeIds)) {
          group.addNode(id);
        }
      }
      for (final connection in controller.connections.toList()) {
        if (!edgeIds.contains(connection.id)) {
          controller.removeConnection(connection.id);
        }
      }
      for (final edge in edges) {
        final existing = controller.getConnection(edge.id);
        if (existing != null &&
            (existing.sourceNodeId != edge.sourceNodeId ||
                existing.targetNodeId != edge.targetNodeId)) {
          // 输入 ID 在更换参考时保持不变；移除旧连线同时清理路径缓存和节点索引。
          controller.removeConnection(edge.id);
        }
        if (controller.getConnection(edge.id) == null &&
            byId.containsKey(edge.sourceNodeId) &&
            byId.containsKey(edge.targetNodeId)) {
          controller.addConnection(
            flow.Connection<String>(
              id: edge.id,
              sourceNodeId: edge.sourceNodeId,
              sourcePortId: _portOut,
              targetNodeId: edge.targetNodeId,
              targetPortId: _portIn,
              // 导演台导出和视频处理产物是实线，生成输入是虚线。
              dashPattern:
                  edge.type == canvasEdgeTypeStagingOutput ||
                      edge.type == canvasEdgeTypeDerivedOutput
                  ? null
                  : const [4, 5],
              startPoint: flow.ConnectionEndPoint.none,
              endPoint: flow.ConnectionEndPoint.none,
            ),
          );
        }
      }
      return null;
    }, [content.data, scenePositions, sizeKey]);

    // 用途文案在 build 里取：effect 首次执行时不能读 InheritedWidget。
    // 标签以最新输入和目标视频模式为准，不缓存进不可变的 Connection.data。
    final connectionLabels = {
      for (final edge in edges)
        if (edge.role case final role?)
          edge.id: role == 'prompt'
              ? context.t(LocaleKeys.productionText)
              : productionRole(
                  context,
                  VideoInputRole.values.byName(role),
                  mode: clipInfo?[byId[edge.targetNodeId]?.clipId]?.mode,
                  middleFrameIndex: edge.middleFrameIndex,
                ),
    };
    useEffect(
      () {
        controller.resolvePlugin<ProductionConnectionFlow>()!.configure(
          colors: colors,
          connectionLabels: connectionLabels,
          animate: !reduceMotion,
        );
        return null;
      },
      [
        controller,
        colors,
        reduceMotion,
        connectionLabels.entries.map((e) => '${e.key}:${e.value}').join('|'),
      ],
    );

    useEffect(() {
      if (content.hasData) {
        interaction.syncFocus(selected);
      }
      return null;
    });

    // 带边距看全所有节点和色带。
    void fitAll() {
      final screen = controller.screenSize;
      Rect? all;
      for (final node in controller.nodes.values) {
        final r = node.position.value & node.size.value;
        all = all == null ? r : all.expandToInclude(r);
      }
      for (final band in bands.rects()) {
        all = all == null ? band.rect : all.expandToInclude(band.rect);
      }
      if (all != null && !screen.isEmpty) {
        final portrait = touch && screen.height > screen.width;
        _setView(
          controller,
          all.inflate(40),
          topInset: portrait ? topInset : 0,
          bottomInset: portrait ? composerBottomInset : 0,
        );
      }
    }

    // 按 flow 里此刻的位置排；多选时只整理选区。先挪 flow 再走拖动同一条保存路径，失败时回退。
    void tidy() {
      final scope = controller.selectedNodeIds.toSet();
      final (:rects, :sceneOf) = layout();
      final positions = productionTidyLayout(
        nodes: rects,
        sceneOf: sceneOf,
        groupOf: groupOf(),
        edges: [
          for (final edge in latestEdges.value)
            (edge.sourceNodeId, edge.targetNodeId),
        ],
        sceneOrder: [...bands.sceneLabels.keys],
        scope: scope,
      );
      if (positions.isEmpty) {
        return;
      }
      for (final entry in positions.entries) {
        if (controller.getNode(entry.key) != null) {
          controller.setNodePosition(entry.key, entry.value);
        }
      }
      bands.place(positions);
      bands.onMove?.call(positions);
      fitAll();
    }

    // 外部选中或第二栏点场次：把节点连同上方工具条、下方输入框一起放进视口。
    useEffect(
      () {
        final target = selected ?? revealed;
        if (!content.hasData) {
          return null;
        }
        if (target != null && target == tapped.value) {
          tapped.value = null;
          return null;
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted || controller.screenSize.isEmpty) {
            return;
          }
          if (target == null) {
            if (!fitted.value) {
              fitted.value = true;
              fitAll();
            }
            return;
          }
          final node = controller.getNode(target);
          if (node == null) {
            return;
          }
          fitted.value = true;
          final rect = node.position.value & node.size.value;
          final zoom = controller.viewport.zoom;
          // 已经完整在视口里（比如刚在视口中心新建的节点）就不动镜头。
          final safe = controller.visibleGraphBounds.deflate(
            RevericSpacing.x6l / zoom,
          );
          if (safe.contains(rect.topLeft) && safe.contains(rect.bottomRight)) {
            return;
          }
          final compactFocus = touch && controller.screenSize.width < 600;
          final portrait =
              touch &&
              controller.screenSize.height > controller.screenSize.width;
          _setView(
            controller,
            compactFocus
                ? Rect.fromLTRB(
                    rect.left - 48,
                    rect.top - 110,
                    rect.right + 48,
                    rect.bottom + 80,
                  )
                : Rect.fromLTRB(
                    rect.left - 200,
                    rect.top - 120,
                    rect.right + 200,
                    rect.bottom + 300,
                  ),
            topInset: portrait ? topInset : 0,
            bottomInset: portrait ? composerBottomInset : 0,
          );
        });
        return null;
      },
      [
        selected,
        revealed,
        content.hasData,
        byId.containsKey(selected ?? revealed),
      ],
    );

    final events = useMemoized(
      () => flow.NodeFlowEvents<String, String>(
        onSelectionChange: (_) => interaction.selectionChanged(),
        node: flow.NodeEvents<String>(
          onDoubleTap: (node) {
            final row = latest.value[node.id];
            if (row == null) {
              return;
            }
            if (touch && row.type == canvasNodeTypeText && hasPreviewText) {
              latestOnPreviewText.value?.call(row);
              return;
            }
            final clip = latestModes.value?[row.clipId];
            final assetId = row.isGenerationNode
                ? clip?.adoptedAssetId
                : row.mediaAssetId;
            final type = row.isGenerationNode
                ? row.type
                : latestAssetTypes.value[assetId];
            if (assetId == null ||
                (type != 'image' && type != 'video') ||
                previewing.value) {
              return;
            }
            previewing.value = true;
            final panorama = type == 'image'
                ? PanoramaView.fromStyle(row.style)
                : null;
            productionRun(context, () async {
              try {
                if (panorama != null && service != null) {
                  final source = await ref
                      .read(productionPanoramaServiceProvider(service))
                      .source(localWorkRef(service.novelId), row.id);
                  if (source.target.canvas.canvasId != row.canvasId ||
                      source.target.resource.asset.assetId != assetId) {
                    throw const StoryboardException('request_conflict');
                  }
                  if (context.mounted) {
                    await showProductionPanoramaFullscreen(context, (
                      service: service,
                      target: source.target,
                      readOnly: readOnly,
                    ), panorama);
                  }
                  return;
                }
                await productionPlatform(context).previewAsset(
                  context,
                  asset: (source: target.work.source, assetId: assetId),
                  work: target.work,
                  onAddFrameToChat: service == null
                      ? null
                      : ProductionFrameChatScope.forNode(
                          context,
                          service,
                          row.id,
                        ),
                );
              } finally {
                previewing.value = false;
              }
            });
          },
          onTap: (node) {
            final row = latest.value[node.id];
            if (row != null &&
                controller.selectedNodeIds.length == 1 &&
                controller.selectedNodeIds.contains(node.id)) {
              interaction.pendingFocus = node.id;
              tapped.value = node.id;
              latestCallbacks.value.select(row);
            }
          },
          // 按下任意键时 flow 已按点选处理过；只有多选里右键时才收成单选。
          onContextMenu: (node, position) {
            if (readOnly) {
              return;
            }
            final row = latest.value[node.id];
            if (row == null) {
              return;
            }
            final (open, openCell) = contextMenus.value;
            if (interaction.storyboardParents.containsKey(row.id)) {
              openCell?.call(row, position.offset);
              return;
            }
            if (open == null) {
              return;
            }
            if (controller.selectedNodeIds.length != 1 ||
                !controller.selectedNodeIds.contains(node.id)) {
              controller.selectNode(node.id);
              interaction.pendingFocus = node.id;
              tapped.value = node.id;
              latestCallbacks.value.select(row);
            }
            open(row, position.offset);
          },
          onDragStart: readOnly ? null : (_) => interaction.startDrag(),
          onDrag: readOnly ? null : (_) => interaction.restoreFixedMembers(),
          onDragStop: readOnly
              ? null
              : (_) {
                  final positions = interaction.finishDrag();
                  if (positions.isNotEmpty) {
                    bands.onMove?.call(positions);
                  }
                },
          onDragCancel: readOnly ? null : (_) => interaction.cancelDrag(),
          // 禁止 flow 直接删除投影；键盘与按钮由 ProductionSelectionActions 持久化删除。
          onBeforeDelete: (_) async => false,
        ),
        connection: flow.ConnectionEvents<String, String>(
          onBeforeDelete: (connection) async {
            if (readOnly) {
              return false;
            }
            final inputId = latestEdges.value
                .where((edge) => edge.id == connection.id)
                .firstOrNull
                ?.inputId;
            if (inputId != null && onDisconnect != null) {
              await onDisconnect!(inputId, connection.targetNodeId);
            }
            // 持久化后的输入快照负责移除投影连线。
            return false;
          },
          onBeforeComplete: (context) {
            if (readOnly) {
              return const flow.ConnectionValidationResult.deny();
            }
            final source = latest.value[context.sourceNode.id];
            final target = latest.value[context.targetNode.id];
            final targetInfo = latestModes.value?[target?.clipId];
            final mode = targetInfo?.mode;
            final provider = latestProviders.value[targetInfo?.providerId];
            // 视频节点的输出按视频素材算。
            final kind = source?.mediaAssetId == null
                ? source?.type
                : latestAssetTypes.value[source!.mediaAssetId];
            final existingKinds = <String>[
              for (final edge in controller.connections)
                if (edge.targetNodeId == target?.id &&
                    edge.sourceNodeId != source?.id)
                  if (latest.value[edge.sourceNodeId] case final existing?
                      when existing.type != canvasNodeTypeText)
                    existing.isGenerationNode
                        ? existing.type
                        : latestAssetTypes.value[existing.mediaAssetId] ?? '',
            ];
            final audioAllowed =
                target?.type == canvasNodeTypeAudio &&
                kind != null &&
                audioModelOptions(
                      provider?.type ?? '',
                      targetInfo?.modelId,
                      providerId: targetInfo?.providerId,
                    ) !=
                    null &&
                AudioCapabilities(
                  targetInfo?.modelId ?? '',
                  providerType: provider?.type,
                  providerId: targetInfo?.providerId,
                ).accepts([...existingKinds, kind]);
            final allowed =
                !context.isSelfConnection &&
                source?.type != canvasNodeTypeStaging &&
                source?.type != canvasNodeTypeGroup &&
                context.targetPort.id == _portIn &&
                target?.isGenerationNode == true &&
                mode != null &&
                (source?.type == canvasNodeTypeText ||
                    audioAllowed ||
                    (target?.type == canvasNodeTypeImage
                            ? const [VideoInputRole.reference_image]
                            : target?.type == canvasNodeTypeAudio
                            ? const <VideoInputRole>[]
                            : productionRoles(
                                mode,
                                supportsExtensionReferences:
                                    mode == VideoMode.video_extend &&
                                    provider != null &&
                                    resolveVideoModel(
                                              provider,
                                              targetInfo?.modelId,
                                            )
                                            ?.capabilities
                                            .supportsExtensionReferences ==
                                        true,
                              ))
                        .any((r) => r.kind.name == kind));
            return allowed
                ? const flow.ConnectionValidationResult.allow()
                : const flow.ConnectionValidationResult.deny();
          },
          // 库在落点处先建一条乐观连线；撤掉它，交给外部选用途后写库、经 stream 回流。
          onCreated: (connection) {
            // 从库里同步进来的连线 addConnection 也会触发这里。
            if (readOnly || latestEdgeIds.value.contains(connection.id)) {
              return;
            }
            final pointer = controller.pointerPosition?.offset;
            controller.removeConnection(connection.id);
            final source = latest.value[connection.sourceNodeId];
            final target = latest.value[connection.targetNodeId];
            final box =
                controller.canvasKey.currentContext?.findRenderObject()
                    as RenderBox?;
            if (source != null &&
                target != null &&
                pointer != null &&
                box != null) {
              onConnect!(source, target, box.localToGlobal(pointer));
            }
          },
        ),
        viewport: flow.ViewportEvents(
          onCanvasTap: (_) {
            if (interaction.focused != null) {
              interaction.pendingFocus = interaction.focused;
              latestCallbacks.value.clear();
            }
          },
        ),
      ),
      [controller, service, readOnly],
    );

    bands
      ..segments = segments
      ..sceneLabels = sceneLabels
      ..nodeForClip = {
        for (final n in nodes)
          if (n.clipId != null) n.clipId!: n.id,
      }
      ..onAdd = onAddSegment
      ..sync({
        for (final n in sceneNodes)
          n.sceneId!: (
            id: n.id,
            at: scenePositions[n.id] ?? Offset(n.x, n.y),
            stored: Offset(n.x, n.y),
          ),
      });
    Future<void> move(Map<String, Offset> moved) =>
        productionRun(context, () async {
          // 场次节点是场次位置的真源：片段整场移动时，场次节点一起移到片段最左、最上的位置，
          // 并进入同一条撤销记录。
          final positions = {...moved};
          for (final MapEntry(key: sceneId, value: anchor)
              in bands.anchors.entries) {
            final members = [
              for (final entry in interaction.sceneForNode.entries)
                if (entry.value == sceneId) ?positions[entry.key],
            ];
            if (members.isNotEmpty && !positions.containsKey(anchor.id)) {
              positions[anchor.id] = Offset(
                members.map((at) => at.dx).reduce(math.min),
                members.map((at) => at.dy).reduce(math.min),
              );
            }
          }
          try {
            await commands.applyLayout(
              positions,
              groupFrames: {
                for (final group
                    in controller.nodes.values.whereType<ProductionFlowGroup>())
                  if (group.layout is FreeGroupLayout &&
                      (positions.containsKey(group.id) ||
                          group.nodeIds.any(positions.containsKey)))
                    group.id: group.constrain(
                      group.position.value & group.size.value,
                    ),
              },
            );
          } catch (_) {
            for (final id in positions.keys) {
              final row = latest.value[id];
              if (row != null) {
                controller.setNodePosition(
                  id,
                  latestScenePositions.value[id] ?? Offset(row.x, row.y),
                );
              }
            }
            bands.forget(positions.keys);
            rethrow;
          }
        });

    bands.onMove = readOnly ? null : move;
    if (content.hasError) {
      return Center(child: Text(context.t(LocaleKeys.productionFailed)));
    }
    if (!content.hasData) {
      return const Center(child: CircularProgressIndicator());
    }

    void zoomOut() =>
        controller.zoomBy(controller.viewport.zoom * (1 / _zoomStep - 1));
    void zoomIn() =>
        controller.zoomBy(controller.viewport.zoom * (_zoomStep - 1));
    // zoomBy 以视口中心为锚，zoomTo 会绕左上角缩放。
    void zoomTo(double target) =>
        controller.zoomBy(target - controller.viewport.zoom);
    final bottomSafe = touch ? MediaQuery.paddingOf(context).bottom : 0.0;
    final bottomMargin = bottomSafe + RevericSpacing.x2l;
    final zoomControl = CanvasZoomControl(
      zoom: () => controller.viewportObservable.value.zoom,
      onZoomOut: zoomOut,
      onZoomIn: zoomIn,
      onFit: fitAll,
      onZoomTo: zoomTo,
      onOpenMenu: touch
          ? () => showProductionMenu(
              context: context,
              position: Offset.zero,
              entries: [
                RevericMenuItem(
                  label: context.t(LocaleKeys.canvasZoomOut),
                  onTap: zoomOut,
                ),
                RevericMenuItem(
                  label: context.t(LocaleKeys.canvasZoomIn),
                  onTap: zoomIn,
                ),
                RevericMenuItem(
                  label: context.t(LocaleKeys.canvasFitToView),
                  onTap: fitAll,
                ),
                for (final target in [.5, 1.0])
                  RevericMenuItem(
                    label: context.t(
                      LocaleKeys.canvasZoomTo,
                      namedArgs: {'percent': '${(target * 100).round()}%'},
                    ),
                    onTap: () => zoomTo(target),
                  ),
              ],
            )
          : null,
    );
    Widget floatingCluster({required Axis axis, required bool scrollable}) =>
        CanvasFloatingCluster(
          axis: axis,
          scrollable: scrollable,
          children: [
            CanvasFloatingButton(
              icon: RevericIcons.frame_corners,
              tooltip: context.t(LocaleKeys.canvasFitToView),
              onTap: fitAll,
            ),
            if (!readOnly)
              CanvasFloatingButton(
                icon: RevericIcons.account_tree,
                tooltip: context.t(LocaleKeys.productionTidyCanvas),
                onTap: tidy,
              ),
            ?tools,
            zoomControl,
          ],
        );
    const railInset = RevericSpacing.lg + CanvasFloatingCluster.verticalWidth;
    Widget boardFor(
      bool verticalTools,
      double? toolsRight,
    ) => ProductionGridWorkspace(
      nodeId: selected,
      child: ProductionViewWorkspace(
        nodeId: selected,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: appChromeBackgroundColor(
              colors,
              appBackgroundActive,
              colors.canvas,
            ),
          ),
          child: ClipRect(
            child: Stack(
              children: [
                Positioned.fill(
                  child: flow.NodeFlowEditor<String, String>(
                    controller: controller,
                    connectionAnimationFrameRate: 30,
                    theme: flowTheme,
                    behavior: readOnly
                        ? flow.NodeFlowBehavior.inspect
                        : flow.NodeFlowBehavior.design,
                    marqueeSelectionOnDrag: !readOnly && !touch,
                    selectionBounds: () => controller
                        .getPlugin<ProductionSelectionLayer>()!
                        .bounds,
                    events: events,
                    nodeBuilder: (context, node) {
                      final row = latest.value[node.id];
                      Widget withTouchMenu(Widget child) => !touch || readOnly
                          ? child
                          : GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onLongPressStart: (details) =>
                                  events.node?.onContextMenu?.call(
                                    node,
                                    flow.ScreenPosition(details.globalPosition),
                                  ),
                              child: child,
                            );
                      if (row != null && node is ProductionFlowGroup) {
                        return withTouchMenu(
                          ProductionGroupNode(
                            group: node,
                            readOnly: readOnly,
                            onFill: (slot) => productionRun(context, () async {
                              final asset = await pickProductionAsset(
                                context,
                                service!,
                                types: {'image'},
                                confirmLabel: context.t(LocaleKeys.commonAdd),
                              );
                              if (asset != null) {
                                await commands.fillSlot(row.id, slot, asset.id);
                              }
                            }),
                            onResize: (frame) => commands.applyLayout(
                              const {},
                              groupFrames: {row.id: frame},
                            ),
                          ),
                        );
                      }
                      final parent = controller.getNode(row?.parentId ?? '');
                      final layout = parent is ProductionFlowGroup
                          ? parent.layout
                          : null;
                      if (row == null) {
                        return const SizedBox.shrink();
                      }
                      final storyboardNumber =
                          layout is StoryboardGroupLayout && layout.numbered
                          ? row.sortOrder + 1
                          : null;
                      final storyboardCell = interaction.storyboardParents
                          .containsKey(row.id);
                      final segmentLabel = segmentLabels[row.clipId];
                      final fromDirector = outputIds.contains(row.id);
                      final derived = derivedIds.contains(row.id);
                      final clip = content.data?.clips[row.clipId];
                      final asset = source.assetFor(
                        row.mediaAssetId ?? clip?.adoptedAssetId,
                      );
                      final inputs = (
                        row,
                        clip,
                        asset?.resource,
                        node,
                        source,
                        parent,
                        layout,
                        storyboardNumber,
                        storyboardCell,
                        segmentLabel,
                        fromDirector,
                        derived,
                        cardTaskActions,
                        hasPreviewText,
                        touch,
                      );
                      final cached = nodeWidgets[row.id];
                      if (cached != null && cached.inputs == inputs) {
                        return cached.widget;
                      }
                      final widget = Observer(
                        builder: (_) {
                          final card = ProductionNodeCard(
                            source: source,
                            clip: clip,
                            node: row,
                            storyboardNumber: storyboardNumber,
                            storyboardCell: storyboardCell,
                            headerScale: () => headerScale.value,
                            compact: () => compact.value,
                            selected: node.selected.value,
                            segmentLabel: segmentLabel,
                            fromDirector: fromDirector,
                            derived: derived,
                            onOpenDirector: onOpenDirector == null
                                ? null
                                : () =>
                                      latestCallbacks.value.director?.call(row),
                            onPreviewText: hasPreviewText
                                ? () => latestOnPreviewText.value?.call(row)
                                : null,
                            taskActions: cardTaskActions,
                            textTitle: readOnly ? null : textTitle,
                          );
                          return !readOnly &&
                                  parent is ProductionFlowGroup &&
                                  layout is StoryboardGroupLayout
                              ? ProductionStoryboardCell(
                                  group: parent,
                                  controller: controller,
                                  commands: commands,
                                  memberId: row.id,
                                  child: card,
                                )
                              : card;
                        },
                      );
                      final interactive = withTouchMenu(widget);
                      nodeWidgets[row.id] = (
                        inputs: inputs,
                        widget: interactive,
                      );
                      return interactive;
                    },
                  ),
                ),
                if (nodes.isEmpty && sceneNodes.isEmpty)
                  Positioned.fill(
                    child: Padding(
                      padding: EdgeInsets.only(
                        left: verticalTools ? railInset : 0,
                        top: topInset,
                        bottom: composerBottomInset,
                      ),
                      child:
                          empty ??
                          Center(
                            child: IgnorePointer(
                              child: Text(
                                context.t(LocaleKeys.productionEmpty),
                                style: typo.ui.copyWith(
                                  color: colors.textMuted,
                                ),
                              ),
                            ),
                          ),
                    ),
                  ),
                if (!readOnly)
                  Positioned.fill(
                    child: ProductionGroupOutlet(
                      controller: controller,
                      onCreate: onCreateGroupReference,
                      onConnect: (groupId, targetId, at) {
                        final source = latest.value[groupId];
                        final target = latest.value[targetId];
                        if (source != null && target != null) {
                          onConnect!(source, target, at);
                        }
                      },
                    ),
                  ),
                // 浮层必须在编辑器之外：编辑器根 Listener 会把其内部点击当成点画布空白。
                if (selected != null && byId[selected] != null)
                  _Anchored(
                    controller: controller,
                    nodeId: selected!,
                    topInset: topInset,
                    trailingInset: composerTrailingInset,
                    bottomInset: composerBottomInset,
                    headerExtent: productionNodeHeaderExtent,
                    // 文本节点的标题随正文一起编辑、一起保存；其余节点只改标题。
                    title: readOnly
                        ? const SizedBox.shrink()
                        : switch (byId[selected]!.type) {
                            canvasNodeTypeGroup => const SizedBox.shrink(),
                            canvasNodeTypeText => ProductionNodeTitleField(
                              key: ValueKey('title/$selected'),
                              title: textTitle,
                              nodeId: selected!,
                            ),
                            _ =>
                              interaction.storyboardParents.containsKey(
                                    selected,
                                  )
                                  ? const SizedBox.shrink()
                                  : ProductionNodeTitleField(
                                      key: ValueKey('title/$selected'),
                                      title: textTitle,
                                      nodeId: selected!,
                                      load: () => service!.nodeTitle(selected!),
                                      commit: (text) =>
                                          commands.renameNode(selected!, text),
                                    ),
                          },
                    bar:
                        bar == null ||
                            (!readOnly &&
                                interaction.storyboardParents.containsKey(
                                  selected,
                                ))
                        ? null
                        // 移动工具条按可用宽度滚动，避免整体缩小触控区域。
                        : CanvasEnter(
                            key: ValueKey('bar/$selected'),
                            slideFrom: const Offset(0, .12),
                            child: ProductionViewNode(
                              node: byId[selected]!,
                              child: touch
                                  ? ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: RevericSizes
                                            .mobileWideSideSheetWidth,
                                      ),
                                      child: Padding(
                                        padding: EdgeInsets.only(
                                          left: verticalTools ? railInset : 0,
                                        ),
                                        child: bar!,
                                      ),
                                    )
                                  : FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: bar!,
                                    ),
                            ),
                          ),
                    composer: composer == null
                        ? const SizedBox.shrink()
                        : CanvasEnter(
                            key: ValueKey('composer/$selected'),
                            slideFrom: const Offset(0, -.04),
                            child: ProductionViewComposer(
                              service: service!,
                              node: byId[selected]!,
                              child: composer,
                            ),
                          ),
                  ),
                if (!readOnly)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: primaryAction == null
                        ? bottomMargin + RevericSpacing.sm
                        : composerBottomInset + RevericSpacing.sm,
                    child: Center(
                      child: ProductionSelectionActions(
                        queries: ProductionHistoryScope.queriesFor(
                          context,
                          service!,
                        ),
                        commands: commands,
                        controller: controller,
                        beforeDelete: beforeRemoveSelection,
                        onDeleted: onClear,
                      ),
                    ),
                  ),
                ...controls,
                positionProductionTools(
                  vertical: verticalTools,
                  topInset: topInset,
                  bottom: verticalTools && primaryAction != null
                      ? composerBottomInset
                      : bottomMargin,
                  right: toolsRight,
                  child: floatingCluster(
                    axis: verticalTools ? Axis.vertical : Axis.horizontal,
                    scrollable: touch,
                  ),
                ),
                if (primaryAction case final action?)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: bottomMargin,
                    child: Center(child: action),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    final board = touch
        ? LayoutBuilder(
            builder: (_, box) => boardFor(
              box.maxWidth < 600,
              // 横排工具簇只占左半区，为居中的添加按钮保留半径和间距。
              primaryAction == null
                  ? null
                  : (box.maxWidth + ProductionAddDock.extent) / 2 +
                        RevericSpacing.sm,
            ),
          )
        : boardFor(false, null);
    if (readOnly) {
      return board;
    }
    if (platform?.nativeCanvasInput == true) {
      return platform!.wrapCanvasInput(
        service: service!,
        canvasId: canvasId,
        controller: controller,
        progress: importProgress,
        child: board,
      );
    }
    final progress = importProgress;
    return progress == null
        ? board
        : Stack(
            fit: StackFit.passthrough,
            children: [
              board,
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: ValueListenableBuilder<double?>(
                    valueListenable: progress,
                    builder: (context, value, _) => value == null
                        ? const SizedBox.shrink()
                        : LinearProgressIndicator(
                            value: value == 0 ? null : value,
                            semanticsLabel: context.t(
                              LocaleKeys.libraryImportingTxt,
                            ),
                          ),
                  ),
                ),
              ),
            ],
          );
  }
}

class _PasteImageAction extends flow.NodeFlowAction<String> {
  const _PasteImageAction(String label, this.callback)
    : super(id: 'paste', label: label, category: 'Edit');

  final VoidCallback? Function() callback;

  @override
  bool canExecute(flow.NodeFlowController<String, dynamic> controller) =>
      callback() != null;

  @override
  bool execute(
    flow.NodeFlowController<String, dynamic> controller,
    BuildContext? context,
  ) {
    final paste = callback();
    paste?.call();
    return paste != null;
  }
}

/// 制作画布在共用画布主题上换成细密点阵和柔和连线：这里的节点是成片画面，
/// 底纹和连线都要退到画面后面。
flow.NodeFlowTheme _flowTheme(flow.NodeFlowTheme base, RevericColors colors) {
  return base.copyWith(
    gridTheme: base.gridTheme.copyWith(
      color: canvasFineDotColor(colors),
      size: 16,
      thickness: .75,
    ),
    connectionTheme: base.connectionTheme.copyWith(
      style: const ProductionConnectionStyle(),
      color: canvasSoftEdgeColor(colors),
      strokeWidth: 1.6,
      selectedStrokeWidth: 2,
    ),
    temporaryConnectionTheme: base.temporaryConnectionTheme.copyWith(
      style: const ProductionConnectionStyle(),
    ),
  );
}

/// 把镜头对准 [focus]（画布坐标），最多放大到 100%。
void _setView(
  _BoardController controller,
  Rect focus, {
  double topInset = 0,
  double bottomInset = 0,
}) {
  final screen = controller.screenSize;
  final usableHeight = math.max(120.0, screen.height - topInset - bottomInset);
  final zoom = math
      .min(
        math.min(screen.width / focus.width, usableHeight / focus.height),
        1.0,
      )
      .clamp(_minZoom, _maxZoom);
  final centerY = topInset + usableHeight / 2;
  controller.setViewport(
    flow.GraphViewport(
      x: screen.width / 2 - focus.center.dx * zoom,
      y: centerY - focus.center.dy * zoom,
      zoom: zoom,
    ),
  );
}

/// [derived] 见 [productionNodePorts]。
flow.Node<String> _flowNode(
  CanvasNode node,
  RevericColors colors, {
  required Size size,
  required bool derived,
  bool locked = false,
  double Function()? headerScale,
}) {
  final ports = productionNodePorts(node, derived: derived);
  // 常态端口透明，悬停 / 选中时由卡片画出提示点；拖线时可落的端口和端口自身悬停仍用强调色。
  final hidden = colors.surface.withValues(alpha: 0);
  final interactive = !locked && node.type != canvasNodeTypeGroup;
  final theme = flow.NodeFlowTheme.light.portTheme.copyWith(
    size: const Size.square(productionPortSize),
    shape: flow.MarkerShapes.circle,
    color: hidden,
    connectedColor: hidden,
    highlightColor: interactive ? colors.accent : hidden,
    borderColor: hidden,
    highlightBorderColor: interactive ? colors.accent : hidden,
    borderWidth: 1.5,
  );
  // 矩形节点必须显式给 offset，否则连接点会落在节点角上。
  final middle = Offset(0, size.height / 2);
  final nodePorts = <flow.Port>[
    if (ports.input)
      flow.Port(
        id: _portIn,
        name: '',
        type: flow.PortType.input,
        position: flow.PortPosition.left,
        offset: middle,
        multiConnections: true,
        isConnectable: interactive,
        size: const Size.square(productionPortSize),
        theme: theme,
      ),
    if (ports.output)
      flow.Port(
        id: _portOut,
        name: '',
        type: flow.PortType.output,
        position: flow.PortPosition.right,
        offset: middle,
        multiConnections: true,
        isConnectable: interactive,
        size: const Size.square(productionPortSize),
        theme: theme,
      ),
  ];
  if (node.type == canvasNodeTypeGroup) {
    return ProductionFlowGroup(
      id: node.id,
      position: Offset(node.x, node.y),
      size: size,
      ports: nodePorts,
    );
  }
  if (!locked && headerScale != null) {
    return _TitledNode(
      id: node.id,
      type: node.type,
      position: Offset(node.x, node.y),
      size: size,
      ports: nodePorts,
      headerScale: headerScale,
    );
  }
  return flow.Node<String>(
    id: node.id,
    type: node.type,
    position: Offset(node.x, node.y),
    size: size,
    data: node.id,
    locked: locked,
    ports: nodePorts,
  );
}

/// 卡片外上方画着标题的节点。标题也要进 flow 的空间命中范围：否则在标题上按下会被
/// 画布当成点空白开始框选，拖标题时选区被清掉，只有这张卡片在动、同场其他片段留在原地。
class _TitledNode extends flow.Node<String> {
  _TitledNode({
    required super.id,
    required super.type,
    required super.position,
    required super.size,
    required super.ports,
    required this.headerScale,
  }) : super(data: id);

  /// 标题随画布缩放反向放大，见 [productionHeaderScale]。
  final double Function() headerScale;

  Rect _withHeader(double scale) {
    final card = super.getBounds();
    return Rect.fromLTRB(
      card.left,
      card.top - productionCardHeaderExtent * scale,
      card.right,
      card.bottom,
    );
  }

  // 空间索引只在节点变动时取一次范围，按标题最大放大倍数算；具体命中按当前倍数判断。
  @override
  Rect getBounds() => _withHeader(productionHeaderScale(0.01));

  @override
  bool containsPoint(Offset point) =>
      _withHeader(headerScale()).contains(point);
}

/// 场次色带：一场的片段节点外框，左上角写场次，底部是「分镜」入口。画在网格之上、连线之下，
/// 随节点拖动实时跟随。空场次没有片段节点，色带由场次节点定位，拖动时只挪色带。
class _BandLayer extends flow.NodeFlowPlugin implements LayerProvider {
  _BandLayer();

  /// 由 board 每次 rebuild 同步。
  List<ProductionClipRow> segments = const [];
  Map<String, String> sceneLabels = const {};

  /// 片段 id → 节点 id。
  Map<String, String> nodeForClip = const {};

  /// 场次 id → 场次节点：[at] 是排位后的位置，[stored] 是库里的坐标。由 [sync] 更新。
  Map<String, ({String id, Offset at, Offset stored})> anchors = const {};
  ValueChanged<String>? onAdd;
  Future<void> Function(Map<String, Offset>)? onMove;
  bool _dragging = false;

  /// 空场次拖动中、或已提交但库里还没写回的位置，按场次节点 id 存。
  final _moved = ObservableMap<String, Offset>();
  String? _draggingAnchor;

  void sync(Map<String, ({String id, Offset at, Offset stored})> next) {
    anchors = next;
    final stale = [
      for (final MapEntry(key: id, value: at) in _moved.entries)
        if (id != _draggingAnchor &&
            !next.values.any((a) => a.id == id && a.stored != at))
          id,
    ];
    if (stale.isNotEmpty) {
      // 库里已写回（或场次已不在画布上）：交回排位结果。
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => runInAction(() => stale.forEach(_moved.remove)),
      );
    }
  }

  /// 空场次色带此刻的位置。
  Offset anchorAt(String sceneId) {
    final anchor = anchors[sceneId]!;
    return _moved[anchor.id] ?? anchor.at;
  }

  /// 整理画布后先把空场次挪到新位置，不等库写回。
  void place(Map<String, Offset> positions) => runInAction(() {
    for (final anchor in anchors.values) {
      if (positions[anchor.id] case final at?) {
        _moved[anchor.id] = at;
      }
    }
  });

  /// 保存失败时放弃这些场次节点的本地位置。
  void forget(Iterable<String> ids) =>
      runInAction(() => ids.forEach(_moved.remove));

  void startDrag(String sceneId) {
    final controller = _controller!;
    if (HardwareKeyboard.instance.isLogicalKeyPressed(
      LogicalKeyboardKey.space,
    )) {
      return;
    }
    final members = [
      for (final segment in segments.where((s) => s.sceneId == sceneId))
        if (nodeForClip[segment.id] case final id?)
          if (controller.getNode(id) != null) id,
    ];
    if (members.isEmpty) {
      final anchor = anchors[sceneId];
      if (anchor != null) {
        _draggingAnchor = anchor.id;
        runInAction(() => _moved[anchor.id] = anchorAt(sceneId));
      }
      return;
    }
    controller.interaction.finishSelection();
    controller.interaction.update(canvasLocked: true);
    // 已处于多选中的场次跟随外层整组；否则直接拖动这一场。
    if (!members.any(controller.selectedNodeIds.contains)) {
      controller.selectNodes(members);
    }
    _dragging = true;
    controller.startNodeDrag(
      members.firstWhere(controller.selectedNodeIds.contains),
    );
  }

  void drag(Offset delta) {
    if (_draggingAnchor case final id?) {
      runInAction(() => _moved[id] = _moved[id]! + delta);
      return;
    }
    if (_dragging) {
      _controller!.moveNodeDrag(delta);
    }
  }

  void endDrag({bool cancel = false}) {
    if (_draggingAnchor case final id?) {
      _draggingAnchor = null;
      if (cancel) {
        forget([id]);
      } else {
        onMove?.call({id: _moved[id]!});
      }
      return;
    }
    final controller = _controller;
    if (controller == null || !_dragging) {
      return;
    }
    _dragging = false;
    if (cancel) {
      controller.cancelNodeDrag(
        Map<String, Offset>.from(controller.interaction.dragStartPositions),
      );
      controller.interaction.clearDragStartPositions();
    } else {
      controller.endNodeDrag();
    }
  }

  _BoardController? _controller;

  @override
  String get id => 'production_band_layer';

  @override
  void attach(flow.NodeFlowController controller) {
    _controller = controller as _BoardController;
  }

  @override
  void detach() {
    _controller = null;
  }

  @override
  void onEvent(flow.GraphEvent event) {}

  @override
  LayerPosition get layerPosition => NodeFlowLayer.grid.after;

  /// 每场色带的画布坐标；读节点位置，放在 Observer 里会随拖动刷新。
  List<({String sceneId, Rect rect})> rects() {
    final controller = _controller;
    if (controller == null) {
      return const [];
    }
    final result = <({String sceneId, Rect rect})>[];
    final scenes = <String>{
      for (final s in segments)
        if (s.sceneId != null) s.sceneId!,
      ...anchors.keys,
    };
    for (final sceneId in scenes) {
      Rect? rect;
      for (final s in segments.where((s) => s.sceneId == sceneId)) {
        final id = nodeForClip[s.id];
        final node = id == null ? null : controller.getNode(id);
        if (node != null) {
          final r = node.position.value & node.size.value;
          rect = rect == null ? r : rect.expandToInclude(r);
        }
      }
      if (rect == null && anchors.containsKey(sceneId)) {
        rect = productionSceneAnchorRect(anchorAt(sceneId), empty: true);
      }
      if (rect != null) {
        result.add((sceneId: sceneId, rect: productionSceneBand(rect)));
      }
    }
    return result;
  }

  Iterable<Rect> selectedBounds() {
    final controller = _controller;
    if (controller == null) {
      return const [];
    }
    final scenes = {
      for (final segment in segments)
        if (controller.selectedNodeIds.contains(nodeForClip[segment.id]))
          ?segment.sceneId,
    };
    return rects()
        .where((band) => scenes.contains(band.sceneId))
        .map((band) => band.rect);
  }

  @override
  Widget? buildLayer(BuildContext context) {
    if (_controller == null ||
        (anchors.isEmpty &&
            !segments.any((segment) => segment.sceneId != null))) {
      return null;
    }
    final add = onAdd;
    return UnboundedPositioned.fill(
      child: Observer(
        builder: (_) => UnboundedStack(
          clipBehavior: Clip.none,
          children: [
            for (final band in rects())
              UnboundedPositioned(
                key: ValueKey(band.sceneId),
                left: band.rect.left,
                top: band.rect.top,
                width: band.rect.width,
                height: band.rect.height,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: onMove == null
                          ? IgnorePointer(
                              child: _Band(
                                label: sceneLabels[band.sceneId] ?? '',
                              ),
                            )
                          : ElementScope(
                              createSession: () => _controller!.createSession(
                                DragSessionType.nodeDrag,
                              ),
                              cursor: SystemMouseCursors.grab,
                              onDragStart: (_) => startDrag(band.sceneId),
                              onDragUpdate: (details) => drag(details.delta),
                              onDragEnd: (_) => endDrag(),
                              onDragCancel: () => endDrag(cancel: true),
                              child: Tooltip(
                                message: context.t(
                                  LocaleKeys.productionMoveScene,
                                ),
                                child: _Band(
                                  label: sceneLabels[band.sceneId] ?? '',
                                ),
                              ),
                            ),
                    ),
                    if (add != null)
                      Positioned(
                        left: _bandInset,
                        right: _bandInset,
                        bottom: RevericSpacing.lg,
                        height: productionSceneAddHeight,
                        child: _BandAdd(onTap: () => add(band.sceneId)),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 色带左右比卡片多出的宽度，与 [productionSceneBand] 一致。
const double _bandInset = 28;

/// 场次色带外观。
class _Band extends StatelessWidget {
  const _Band({required this.label});
  final String label;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    // 色带比节点卡低一层：同一套半透明底，但更淡；圆角比卡片大一圈，包住卡片不显得生硬。
    return DecoratedBox(
      decoration: BoxDecoration(
        color: canvasGlassFill(colors).withValues(alpha: .4),
        borderRadius: BorderRadius.circular(
          RevericRadius.canvasNode + RevericSpacing.sm,
        ),
        border: Border.all(color: canvasGlassBorder(colors)),
      ),
      child: Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            RevericSpacing.xl,
            RevericSpacing.md,
            RevericSpacing.xl,
            0,
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            // 场次标题比卡片外的段标题重一级。
            style: typo.uiSemibold.copyWith(color: colors.textSecondary),
          ),
        ),
      ),
    );
  }
}

/// 色带底部的虚线入口：在这一场末尾新建片段。平时退在色带里，悬停时加深。
class _BandAdd extends StatefulWidget {
  const _BandAdd({required this.onTap});
  final VoidCallback onTap;
  @override
  State<_BandAdd> createState() => _BandAddState();
}

class _BandAddState extends State<_BandAdd> {
  bool _hovered = false;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final foreground = _hovered ? colors.textSecondary : colors.textMuted;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: DottedBorderBox(
          color: canvasGlassBorder(colors, strong: _hovered),
          borderRadius: RevericRadius.canvasNode,
          child: AnimatedContainer(
            duration: CanvasMotion.hover,
            curve: CanvasMotion.curve,
            decoration: BoxDecoration(
              color: _hovered
                  ? canvasGlassFill(colors)
                  : canvasGlassFill(colors).withValues(alpha: 0),
              borderRadius: BorderRadius.circular(RevericRadius.canvasNode),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                RevericIcon(RevericIcons.add, size: 14, color: foreground),
                const SizedBox(width: RevericSpacing.xs),
                Text(
                  context.t(LocaleKeys.productionAddSegment),
                  style: typo.ui.copyWith(color: foreground),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _AnchorSlot { bar, composer, title }

/// 按视口把工具条贴在节点上沿、输入框贴在下沿，并夹在视口内。
/// 两者一起排版：输入框被视口底边顶上去时，工具条随之上移停在输入框上方，两者不重叠。
class _Anchored extends StatelessWidget {
  const _Anchored({
    required this.controller,
    required this.nodeId,
    required this.composer,
    required this.title,
    this.bar,
    this.topInset = 0,
    this.trailingInset = 0,
    this.bottomInset = 0,
    this.headerExtent = 0,
  });
  final _BoardController controller;
  final String nodeId;
  final Widget? bar;
  final Widget composer;

  /// 叠在节点标题原位的可输入标题（文本节点编辑时）；不可见时不占命中。
  final Widget title;
  final double topInset;
  final double trailingInset;
  final double bottomInset;

  /// 节点上沿之外的标题高度（画布坐标），工具条要让过它。
  final double headerExtent;
  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: Observer(
        builder: (context) {
          final node = controller.getNode(nodeId);
          if (node == null ||
              controller.selectedNodeIds.length != 1 ||
              !controller.selectedNodeIds.contains(nodeId)) {
            return const SizedBox.shrink();
          }
          final viewport = controller.viewportObservable.value;
          final topLeft = viewport
              .toScreen(flow.GraphPosition(node.position.value))
              .offset;
          // 标题按缩放反向放大过，工具条要让过放大后的高度。
          final scale = viewport.zoom * productionHeaderScale(viewport.zoom);
          final header = headerExtent * scale;
          return CustomMultiChildLayout(
            delegate: _AnchorLayout(
              Rect.fromLTRB(
                topLeft.dx,
                topLeft.dy,
                topLeft.dx + node.size.value.width * viewport.zoom,
                topLeft.dy + node.size.value.height * viewport.zoom,
              ),
              header,
              topInset,
              trailingInset,
              bottomInset,
              viewport.zoom,
            ),
            children: [
              LayoutId(
                id: _AnchorSlot.title,
                // 与卡片标题同一套缩放：按未缩放尺寸排版，再整体放大到屏幕尺寸。
                child: Transform.scale(
                  scale: scale,
                  alignment: Alignment.topLeft,
                  child: title,
                ),
              ),
              if (bar != null) LayoutId(id: _AnchorSlot.bar, child: bar!),
              LayoutId(
                id: _AnchorSlot.composer,
                // 拖动节点时先收起下方输入区，Offstage 保留其中的编辑状态。
                child: Offstage(offstage: node.dragging.value, child: composer),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _AnchorLayout extends MultiChildLayoutDelegate {
  _AnchorLayout(
    this.rect,
    this.header,
    this.topInset,
    this.trailingInset,
    this.bottomInset,
    this.zoom,
  );
  final double zoom;
  final Rect rect;
  final double header;
  final double topInset;
  final double trailingInset;
  final double bottomInset;
  static const double _margin = RevericSpacing.lg;

  /// 让出右侧浮层后也不再压窄，宁可和浮层叠一点。
  static const double _minWidth = 320;

  @override
  void performLayout(Size size) {
    // 标题落在卡片标题原位（含选中时的上浮），尺寸是缩放前的画布尺寸。
    final scale = header / productionNodeHeaderExtent;
    final inset = RevericSpacing.xxs * zoom;
    layoutChild(
      _AnchorSlot.title,
      BoxConstraints.tight(
        Size(
          math.max(0, (rect.width - inset) / scale),
          productionNodeHeaderExtent,
        ),
      ),
    );
    positionChild(
      _AnchorSlot.title,
      Offset(
        rect.left + inset,
        rect.top - header - productionNodeHeaderExtent * zoom * .16,
      ),
    );
    final top = topInset + _margin;
    final maxHeight = math.max(
      0.0,
      size.height - _margin * 2 - topInset - bottomInset,
    );
    Size? bar;
    if (hasChild(_AnchorSlot.bar)) {
      bar = layoutChild(
        _AnchorSlot.bar,
        BoxConstraints.loose(
          Size(math.max(0, size.width - _margin * 2), maxHeight),
        ),
      );
    }
    // 输入框最高只到视口顶部留出工具条之后的位置；工具条再按输入框上沿让位。
    final floor = bar == null ? top : top + bar.height + RevericSpacing.sm;
    final width = math.max(
      0.0,
      math.max(
        math.min(_minWidth, size.width - _margin * 2),
        size.width - _margin * 2 - trailingInset,
      ),
    );
    final composer = layoutChild(
      _AnchorSlot.composer,
      BoxConstraints.loose(
        Size(width, math.max(0, size.height - floor - _margin - bottomInset)),
      ),
    );
    final y = math.max(
      floor,
      math.min(
        rect.bottom + RevericSpacing.xl,
        size.height - composer.height - _margin - bottomInset,
      ),
    );
    positionChild(
      _AnchorSlot.composer,
      Offset(_x(size, composer.width, trailingInset), y),
    );
    if (bar != null) {
      // 平时贴在节点上方；输入框被视口底边顶上来时，工具条停在输入框上方，压在节点上。
      final barY = math.max(
        top,
        math.min(
          rect.top - header - bar.height - RevericSpacing.md,
          y - RevericSpacing.sm - bar.height,
        ),
      );
      positionChild(_AnchorSlot.bar, Offset(_x(size, bar.width, 0), barY));
    }
  }

  double _x(Size size, double width, double trailing) =>
      (rect.center.dx - width / 2)
          .clamp(
            _margin,
            math.max(_margin, size.width - width - _margin - trailing),
          )
          .toDouble();

  @override
  bool shouldRelayout(_AnchorLayout old) =>
      old.rect != rect ||
      old.header != header ||
      old.zoom != zoom ||
      old.topInset != topInset ||
      old.trailingInset != trailingInset ||
      old.bottomInset != bottomInset;
}
