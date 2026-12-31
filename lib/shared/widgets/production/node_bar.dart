// 职责: 选中画布节点时浮在节点上方的工具条：制作状态与样片转成片、结果弹层、预览与导出、作为参考、视频处理与截帧、导演台、跳转，以及「…」里的加入资产库、Seedance 合规校验、复制与删除。
// 关联文件:
//   lib/desktop/features/production/region.dart
//   lib/shared/widgets/production/board.dart
//   lib/desktop/features/storyboard/inline_editor.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import '../../services/production/generation_tasks.dart';
import 'history_region.dart';
import '../../providers/production_canvas.dart';
import 'platform_adapter.dart';
import 'dart:io';
import 'text_view.dart';
import 'transcription_action.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../database/app_database.dart' show AssetMediaSummary;
import '../../components/reveric_button.dart';
import '../../components/reveric_context_menu.dart';
import '../../components/reveric_icon_button.dart';
import '../../database/novel_content_database.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/video/request.dart' show VideoInputRole;
import '../../models/optional.dart';
import '../../models/work_ref.dart';
import '../../providers/production_media.dart';
import '../../providers/video_tasks.dart';
import '../../services/production/canvas_service.dart';
import '../../services/production/video_tool_orchestrator.dart';
import '../../services/production/asset_queries.dart';
import '../../theme/theme.dart';
import 'library_menu_item.dart';
import '../canvas/glass.dart';
import 'certification.dart';
import 'history.dart';
import 'draft_completion.dart';
import 'grid/group_bar.dart';
import 'grid/session.dart';
import 'grid/split_bar.dart';
import 'view/actions.dart';
import 'view/region.dart';
import 'view/panorama_actions.dart';
import 'inline_media.dart';
import 'trim_dialog.dart';
import 'depth_dialog.dart';
import 'subject_dialog.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../../services/tracking/orchestrator.dart';
import 'editing_node.dart'
    show previewProductionEditing, exportProductionEditing;
import '../editing/canvas_shell.dart' show CanvasEditingScope;
import 'image_history.dart';
import 'audio_history.dart';
import 'node_card.dart' show ProductionSegmentTag;
import 'popover.dart';
import 'upload.dart';
import 'subject_picker.dart';
import 'voices.dart';
import 'support.dart';

class ProductionNodeBar extends HookConsumerWidget {
  const ProductionNodeBar({
    super.key,
    required this.service,
    required this.path,
    required this.node,
    required this.clip,
    required this.segmentLabels,
    required this.onPreview,
    required this.onSource,
    required this.onToSegments,
    required this.onCopy,
    required this.onDelete,
    required this.onOpenDirector,
    required this.onSelectNode,
    required this.onExport,
    this.placeDerived,
    this.openResults = false,
    this.menuRequest,
    this.onAttachToChat,
    this.onOpenComposer,
  });
  final ProductionCanvasService service;
  final String path;
  final CanvasNode node;

  /// 视频节点对应的片段 / 视频；素材节点为 null。
  final ProductionClipRow? clip;

  /// 片段 id → 「段 x-y」，给「作为参考」列表里的下游节点打标签。
  final Map<String, String> segmentLabels;

  /// 预览采用的视频或素材本身；没有可预览的内容时为 null。
  final VoidCallback? onPreview;
  final VoidCallback? onOpenComposer;
  final VoidCallback? onSource;
  final VoidCallback? onToSegments;
  final VoidCallback? onCopy;
  final VoidCallback onDelete;
  final ValueChanged<CanvasNode>? onAttachToChat;

  /// 打开某个导演台节点对应的调度。
  final ValueChanged<CanvasNode> onOpenDirector;
  final ValueChanged<CanvasNode> onSelectNode;

  /// 导演台节点导出静帧（true）或预演（false），完成后结果节点出现在右侧。
  final Future<void> Function(bool still) onExport;

  /// 视频处理产物的落点和让位移动，由画布按实际布局计算；null 时服务层自己找空位。
  final ProductionNodePlacement? Function(
    String sourceId, {
    required bool audio,
    Size? size,
  })?
  placeDerived;

  /// 挂载时直接展开「结果」（失败提醒上的「查看原因」）。
  final bool openResults;

  /// 节点右键：在 [at]（全局坐标）打开「…」菜单；n 变化即一次新请求。
  final ({Offset at, int n})? menuRequest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final platform = ProductionPlatformAdapter.maybeOf(context);
    final touch = platform?.touch == true;
    final node = ProductionViewNode.maybeOf(context) ?? this.node;
    final attachToChat = onAttachToChat == null
        ? null
        : () => onAttachToChat!(node);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final video = node.isGenerationNode;
    final segment = clip?.sceneId != null;
    final director = node.type == canvasNodeTypeStaging;
    // 导演台节点看出边（它的导出结果），素材节点看入边（导出它的导演台）。
    final queries = ProductionHistoryScope.queriesFor(context, service);
    final target = service.canvasRef(node.canvasId);
    final snapshot = useStream(
      useMemoized(() => queries.watchSnapshot(target), [queries, target]),
      preserveState: false,
    ).data;
    final byId = {
      for (final other in snapshot?.nodes ?? const <CanvasNode>[])
        other.id: other,
    };
    final linked = <CanvasNode>[
      for (final edge in snapshot?.edges ?? const <ProductionConnection>[])
        if (edge.type == canvasEdgeTypeStagingOutput &&
            (director ? edge.sourceNodeId : edge.targetNodeId) == node.id)
          ?byId[director ? edge.targetNodeId : edge.sourceNodeId],
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    // 调度还没保存过就没有可导出的内容。
    final saved =
        useStream(
          useMemoized(
            () => node.stagingId == null
                ? Stream.value(false)
                : queries
                      .watchStaging(target, node.stagingId!)
                      .map((row) => row?.document != null),
            [queries, target, node.stagingId],
          ),
          preserveState: false,
        ).data ??
        false;
    final exporting = useState<bool?>(null);
    Future<void> export(bool still) async {
      exporting.value = still;
      try {
        await onExport(still);
      } finally {
        if (context.mounted) {
          exporting.value = null;
        }
      }
    }

    final taskCount = useStream(
      useMemoized(
        () => node.clipId == null
            ? Stream.value(0)
            : service.generationTasks.count(node.clipId!),
        [service, node.clipId],
      ),
      preserveState: false,
    ).data;
    // 以这个节点的采用结果作为输入的下游节点。
    final uses = <(ProductionConnection, CanvasNode)>[
      for (final edge in snapshot?.edges ?? const <ProductionConnection>[])
        if (edge.type == canvasEdgeTypeInput && edge.sourceNodeId == node.id)
          if (byId[edge.targetNodeId] case final target?) (edge, target),
    ];

    // 独立素材节点直接引用资产，生成节点使用已采用的结果。
    final libraryAssetId =
        node.mediaAssetId ??
        (node.isGenerationNode ? clip?.adoptedAssetId : null);
    final libraryAsset = useProductionAsset(service, libraryAssetId);
    final sourceVideo = libraryAsset?.type == 'video' ? libraryAsset : null;
    final mediaVideoId = node.type == canvasNodeTypeMedia
        ? sourceVideo?.id
        : null;
    final exportAssetId = video ? clip?.adoptedAssetId : mediaVideoId;
    final VoidCallback? exportAsset = exportAssetId == null
        ? null
        : () => productionRun(
            context,
            () => exportProductionAsset(context, service, exportAssetId),
          );
    final VoidCallback? copyImage =
        platform?.nativeCanvasInput == true &&
            libraryAsset?.type == 'image' &&
            libraryAsset?.path != null
        ? () => productionRun(context, () async {
            await platform!.copyImage(
              File(service.library.resolve(libraryAsset!)),
              name: libraryAsset.name,
            );
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(context.t(LocaleKeys.commonCopied))),
              );
            }
          })
        : null;
    final appDatabase = service.library.database;
    final certifyProviders = useCertificationProviders(appDatabase);
    final certifications = useCertifications(
      appDatabase,
      libraryAsset?.type == 'image' ? libraryAsset!.id : null,
    );
    final downstreamProviders = useDownstreamVideoProviders(service, node);
    // 「…」菜单；节点右键也打开同一份。
    void openMenu(Offset position) => showProductionMenu(
      context: context,
      position: position,
      entries: [
        if (attachToChat != null)
          RevericMenuItem(
            icon: RevericIcons.chat_bubble_outline,
            label: context.t(LocaleKeys.productionAddToChat),
            onTap: attachToChat,
          ),
        if (copyImage != null)
          RevericMenuItem(
            icon: RevericIcons.copy,
            label: context.t(LocaleKeys.commonCopy),
            onTap: copyImage,
          ),
        if (mediaVideoId != null)
          RevericMenuItem(
            icon: RevericIcons.download_simple,
            label: context.t(LocaleKeys.commonExport),
            onTap: exportAsset,
          ),
        if (libraryAsset != null && !libraryAsset.isProtectedBuiltin)
          assetLibraryMenuItem(
            context,
            inLibrary: libraryAsset.inLibrary,
            onToggle: () => productionRun(
              context,
              () => service.assetCommands.update(
                localAssetRef(libraryAsset.id),
                ownerId: libraryAsset.novelId,
                inLibrary: Optional.present(!libraryAsset.inLibrary),
              ),
            ),
          ),
        if (libraryAsset?.type == 'image' && libraryAsset!.path != null)
          ...productionCertifyMenuItems(
            context,
            service: service,
            certification: ref.read(providerAssetServiceProvider),
            asset: libraryAsset,
            providers: certifyProviders ?? const [],
            records: certifications ?? const [],
            downstream: downstreamProviders ?? const {},
          ),
        if (onCopy != null)
          RevericMenuItem(
            icon: RevericIcons.copy,
            label: context.t(LocaleKeys.commonDuplicate),
            onTap: onCopy,
          ),
        RevericMenuItem(
          icon: RevericIcons.delete_outline,
          label: context.t(LocaleKeys.commonDelete),
          iconColor: colors.error,
          labelColor: colors.error,
          onTap: onDelete,
        ),
      ],
    );
    // 右键请求：等片段、资产和认证状态都读到再弹，免得菜单少项；同一请求只弹一次。
    final menuReady =
        (!node.isGenerationNode || clip != null) &&
        (libraryAssetId == null || libraryAsset != null) &&
        certifyProviders != null &&
        certifications != null &&
        downstreamProviders != null;
    final openedMenu = useRef<int?>(null);
    useEffect(() {
      final request = menuRequest;
      if (request == null || !menuReady || openedMenu.value == request.n) {
        return null;
      }
      openedMenu.value = request.n;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          openMenu(request.at);
        }
      });
      return null;
    }, [menuRequest?.n, menuReady]);
    final mediaResource = useMemoized(() {
      if (libraryAsset == null ||
          (libraryAsset.type != 'audio' && libraryAsset.type != 'video')) {
        return null;
      }
      return libraryAssetFromRow(libraryAsset, target.work.source).resource;
    }, [libraryAsset, target.work.source]);
    final VideoToolSource? videoSource =
        sourceVideo?.path == null || mediaResource == null
        ? null
        : (
            canvas: target,
            nodeId: node.id,
            clipId: node.clipId,
            resource: mediaResource,
          );
    // 探测不出来时不预先禁用，交给处理时报错。
    final hasAudio =
        useFuture(
          useMemoized(
            () => videoSource == null
                ? null
                : service.videoToolQueries.probe(videoSource),
            [service, videoSource],
          ),
          preserveState: false,
        ).data?.hasAudio ??
        true;
    final processing = useState(false);
    void process(
      Future<CanvasNode> Function(ProductionNodePlacement? Function()? place)
      action, {
      bool audio = false,
    }) => productionRun(context, () async {
      processing.value = true;
      final place = placeDerived;
      try {
        await action(place == null ? null : () => place(node.id, audio: audio));
      } finally {
        if (context.mounted) {
          processing.value = false;
        }
      }
    });
    void deriveVideo(
      Future<CanvasNode> Function(String, {ProductionNodePlacement? placement})
      derive,
    ) => process((place) async {
      final created = await derive(node.id, placement: place?.call());
      if (context.mounted) {
        onSelectNode(created);
      }
      return created;
    });
    void processVideo(VideoOperation operation) => process(
      (place) => service.videoToolCommands.process(
        videoSource!,
        operation,
        place: place,
      ),
      audio: operation is SeparateVideoAudio,
    );
    Future<void> trim() async {
      final range = await showProductionTrimDialog(
        context,
        source: videoSource!,
      );
      if (range != null && context.mounted) {
        processVideo(TrimVideo(range.start, range.end));
      }
    }

    // 下拉按钮：点开在按钮下方弹出菜单。
    Widget menuButton(
      String icon,
      String label,
      List<RevericMenuItem> Function() entries,
    ) => Builder(
      builder: (context) => _BarButton(
        icon: icon,
        label: label,
        dropdown: true,
        onTap: processing.value
            ? null
            : () {
                final box = context.findRenderObject()! as RenderBox;
                showProductionMenu(
                  context: context,
                  position: box.localToGlobal(
                    Offset(0, box.size.height + RevericSpacing.xs),
                  ),
                  entries: entries(),
                );
              },
      ),
    );

    final image = node.type == canvasNodeTypeImage;
    final openEditing = CanvasEditingScope.maybeOf(context)?.open;
    void upload() => productionRun(
      context,
      () => uploadProductionResult(context, service, node),
    );
    void pickAdopted() => productionRun(context, () async {
      final asset = await pickProductionAsset(
        context,
        service,
        types: {node.type},
        confirmLabel: context.t(LocaleKeys.productionAdopt),
      );
      if (asset != null) {
        await service.adopt(node.id, asset.id);
      }
    });
    Widget separator() => Container(
      width: 1,
      height: 18,
      margin: const EdgeInsets.symmetric(horizontal: RevericSpacing.xxs),
      color: colors.borderSubtle,
    );
    Widget button(String icon, String label, VoidCallback? onPressed) =>
        RevericButton.text(
          icon: icon,
          label: label,
          size: RevericButtonSize.compact,
          onPressed: onPressed,
        );
    Widget gridBar(Widget bar) => touch
        ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: bar)
        : bar;
    final split = ProductionGridSession.maybeOf(context);
    if (split?.active == true && split!.nodeId == node.id) {
      return gridBar(
        ProductionSplitBar(
          service: service,
          node: node,
          onCreated: onSelectNode,
          place: (size) => placeDerived!(node.id, audio: false, size: size)!,
        ),
      );
    }
    if (node.type == canvasNodeTypeGroup) {
      return gridBar(
        ProductionGroupBar(
          service: service,
          node: node,
          onCreated: onSelectNode,
          onAttachToChat: attachToChat,
          place: placeDerived == null
              ? null
              : (size) => placeDerived!(node.id, audio: false, size: size)!,
        ),
      );
    }
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onOpenComposer != null)
          RevericButton.text(
            key: const ValueKey('production-open-composer'),
            icon: RevericIcons.pencil_simple,
            label: context.t(LocaleKeys.storyboardPrompt),
            onPressed: onOpenComposer,
          ),
        if (node.style?['panorama'] != null && libraryAsset != null)
          ProductionPanoramaActions(
            service: service,
            node: node,
            asset: libraryAsset,
          )
        else
          for (final (index, group) in [
            // 当前内容：状态、结果和查看。
            [
              if (touch && segment) sourceButton(context, onSource),
              if (segment) adoptionLabel(context, clip!),
              if (video && clip?.kind == 'video')
                ProductionDraftBadge(service: service, clip: clip!),
              if (video) ...[
                ProductionPopover(
                  initiallyOpen: openResults,
                  trigger: (context, open, toggle) => historyButton(
                    context,
                    taskCount ?? 0,
                    toggle,
                    open: open,
                  ),
                  panel: (_, close) => image
                      ? ProductionImageHistory(
                          service: service,
                          node: node,
                          path: path,
                          onUpload: () {
                            close();
                            upload();
                          },
                          onPick: () {
                            close();
                            pickAdopted();
                          },
                          onAdopted: close,
                        )
                      : node.type == canvasNodeTypeAudio
                      ? ProductionAudioHistory(
                          service: service,
                          node: node,
                          path: path,
                          onUpload: () {
                            close();
                            upload();
                          },
                          onPick: () {
                            close();
                            pickAdopted();
                          },
                          onAdopted: close,
                        )
                      : ProductionHistory(
                          service: service,
                          node: node,
                          onUpload: () {
                            close();
                            upload();
                          },
                          onPick: () {
                            close();
                            pickAdopted();
                          },
                          onAdopted: close,
                        ),
                ),
                if (image || node.type == canvasNodeTypeVideo)
                  previewButton(context, node, onPreview),
                if (clip?.characterId != null)
                  _BarButton(
                    icon: RevericIcons.music_notes,
                    label: context.t(LocaleKeys.productionVoices),
                    onTap: () => showProductionVoices(
                      context,
                      service,
                      clip!.characterId!,
                    ),
                  ),
                if (clip?.hasSubject == true)
                  _BarButton(
                    icon: RevericIcons.text_snippet_outlined,
                    label: context.t(LocaleKeys.productionSubjectProfile),
                    onTap: () => productionRun(context, () async {
                      final selected = await showProductionSubjectProfile(
                        context,
                        service,
                        clip!,
                      );
                      if (selected != null) {
                        await service.adopt(node.id, selected);
                      }
                    }),
                  ),
              ],
              if (director)
                previewButton(context, node, () => onOpenDirector(node))
              else if (node.type == canvasNodeTypeText)
                previewButton(
                  context,
                  node,
                  () => productionRun(
                    context,
                    () => showProductionTextView(context, service, node),
                  ),
                )
              else if (node.type == canvasNodeTypeEditing) ...[
                previewButton(
                  context,
                  node,
                  openEditing == null || node.editingId == null
                      ? null
                      : () =>
                            productionRun(context, () => openEditing(node.id)),
                ),
                button(
                  RevericIcons.play_arrow,
                  context.t(LocaleKeys.productionPreviewAdopted),
                  node.editingId == null
                      ? null
                      : () => productionRun(
                          context,
                          () =>
                              previewProductionEditing(context, service, node),
                        ),
                ),
                button(
                  RevericIcons.download_simple,
                  context.t(LocaleKeys.editingExportNode),
                  node.editingId == null
                      ? null
                      : () => productionRun(
                          context,
                          () => exportProductionEditing(context, service, node),
                        ),
                ),
              ] else if (!video && libraryAsset?.type != 'audio')
                previewButton(
                  context,
                  node,
                  onPreview,
                  mediaType: libraryAsset?.type,
                ),
            ],
            if (copyImage != null)
              [
                button(
                  RevericIcons.copy,
                  context.t(LocaleKeys.commonCopy),
                  copyImage,
                ),
              ],
            // 基于当前内容再创作。
            [
              if (image || libraryAsset?.type == 'image')
                ProductionViewActions(
                  onCreated: onSelectNode,
                  service: service,
                  node: node,
                  assetId: libraryAsset?.id,
                ),
              if (mediaResource != null)
                ProductionTranscriptionAction(
                  key: ValueKey((target, node.id, mediaResource)),
                  target: target,
                  nodeId: node.id,
                  resource: mediaResource,
                  hasAudio: sourceVideo == null || hasAudio,
                ),
              if (videoSource != null) ...[
                _BarButton(
                  icon: RevericIcons.edit_outlined,
                  label: context.t(LocaleKeys.commonEdit),
                  onTap: processing.value
                      ? null
                      : () => deriveVideo(service.addVideoEdit),
                ),
                menuButton(
                  RevericIcons.tune,
                  context.t(LocaleKeys.productionVideoTools),
                  () => [
                    RevericMenuItem(
                      icon: RevericIcons.arrow_forward,
                      label: context.t(LocaleKeys.productionVideoExtend),
                      enabled: !processing.value,
                      onTap: () => deriveVideo(service.addVideoExtension),
                    ),
                    RevericMenuItem(
                      icon: RevericIcons.speaker_slash,
                      label: context.t(LocaleKeys.productionMute),
                      tooltip: hasAudio
                          ? null
                          : context.t(LocaleKeys.productionVideoNoAudio),
                      enabled: hasAudio,
                      onTap: () => processVideo(const MuteVideo()),
                    ),
                    RevericMenuItem(
                      icon: RevericIcons.scissors_outlined,
                      label: context.t(LocaleKeys.productionTrim),
                      onTap: trim,
                    ),
                    if (TrackingOrchestrator.supported &&
                        target.work.source == localSource)
                      RevericMenuItem(
                        icon: RevericIcons.user_focus,
                        label: context.t(LocaleKeys.productionSubjectTitle),
                        onTap: () => productionRun(context, () async {
                          final selection = await showSubjectDialog(
                            context,
                            input: service.library.resolve(sourceVideo!),
                            ffmpeg: FfmpegRunner(),
                          );
                          if (selection == null || !context.mounted) {
                            return;
                          }
                          final created = await showSubjectProgress<CanvasNode>(
                            context,
                            selection,
                            (operation, token) =>
                                service.videoToolCommands.process(
                                  videoSource,
                                  operation,
                                  cancellation: token,
                                  place: () => context.mounted
                                      ? placeDerived?.call(
                                          node.id,
                                          audio: false,
                                        )
                                      : null,
                                ),
                          );
                          if (created != null && context.mounted) {
                            onSelectNode(created);
                          }
                        }),
                      ),
                    if (Platform.isMacOS || Platform.isWindows)
                      RevericMenuItem(
                        icon: RevericIcons.layers_outlined,
                        label: context.t(LocaleKeys.productionDepthCapture),
                        onTap: () => showDepthDialog(
                          context,
                          novelId: service.novelId,
                          nodeId: node.id,
                        ),
                      ),
                  ],
                ),
                Tooltip(
                  message: hasAudio
                      ? ''
                      : context.t(LocaleKeys.productionVideoNoAudio),
                  child: _BarButton(
                    icon: RevericIcons.waveform,
                    label: context.t(LocaleKeys.productionSeparateAudio),
                    onTap: processing.value || !hasAudio
                        ? null
                        : () => processVideo(const SeparateVideoAudio()),
                  ),
                ),
                menuButton(
                  RevericIcons.image_outlined,
                  context.t(LocaleKeys.productionCaptureFrame),
                  () {
                    // 卡片里正在播放（或停在某处）才有「当前帧」。
                    final current = productionInlinePosition(
                      ref.read(playbackServiceProvider),
                      node.id,
                    );
                    return [
                      RevericMenuItem(
                        label: context.t(LocaleKeys.productionCaptureCurrent),
                        tooltip: current == null
                            ? context.t(LocaleKeys.productionCaptureCurrentHint)
                            : null,
                        enabled: current != null,
                        onTap: () =>
                            processVideo(CaptureVideoFrame(at: current)),
                      ),
                      RevericMenuItem(
                        label: context.t(LocaleKeys.productionCaptureFirst),
                        onTap: () => processVideo(const CaptureVideoFrame()),
                      ),
                      RevericMenuItem(
                        label: context.t(LocaleKeys.productionCaptureLast),
                        onTap: () =>
                            processVideo(const CaptureVideoFrame(last: true)),
                      ),
                    ];
                  },
                ),
                if (processing.value)
                  const Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: RevericSpacing.sm,
                    ),
                    child: SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
              ],
            ],
            // 与其他节点、剧本的关联。
            [
              if (video)
                ProductionPopover(
                  trigger: (context, open, toggle) => _BarButton(
                    icon: RevericIcons.flow_arrow,
                    label: context.t(
                      LocaleKeys.productionUsedAsReference,
                      namedArgs: {'count': '${uses.length}'},
                    ),
                    open: open,
                    onTap: toggle,
                  ),
                  panel: (_, close) => ProductionPopoverPanel(
                    width: RevericSizes.productionResultsWidth,
                    maxHeight: RevericSizes.productionResultsMaxHeight,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ProductionPopoverHead(
                          title: clip?.title.isNotEmpty == true
                              ? clip!.title
                              : node.title,
                          detail: context.t(
                            LocaleKeys.productionUsedAsReferenceHint,
                          ),
                        ),
                        if (uses.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: RevericSpacing.xs,
                              vertical: RevericSpacing.md,
                            ),
                            child: Text(
                              context.t(
                                LocaleKeys.productionUsedAsReferenceEmpty,
                              ),
                              style: typo.uiSmall.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                          ),
                        Flexible(
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final (edge, target) in uses)
                                  ProductionPopoverItem(
                                    leading: ProductionSegmentTag(
                                      label: segmentLabels[target.clipId],
                                      image: target.type == canvasNodeTypeImage,
                                    ),
                                    label: target.title,
                                    meta: switch (VideoInputRole.values
                                        .asNameMap()[edge.role]) {
                                      final role? => productionRole(
                                        context,
                                        role,
                                        middleFrameIndex: edge.middleFrameIndex,
                                      ),
                                      null => null,
                                    },
                                    onTap: () {
                                      close();
                                      onSelectNode(target);
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (director)
                Builder(
                  builder: (context) => button(
                    RevericIcons.movie_outlined,
                    context.t(
                      LocaleKeys.productionDirectorOutputs,
                      namedArgs: {'count': '${linked.length}'},
                    ),
                    linked.isEmpty
                        ? null
                        : () {
                            final box =
                                context.findRenderObject()! as RenderBox;
                            showProductionMenu(
                              context: context,
                              position: box.localToGlobal(
                                Offset(0, box.size.height + RevericSpacing.xs),
                              ),
                              entries: [
                                for (final output in linked.reversed)
                                  RevericMenuItem(
                                    label: output.title,
                                    onTap: () => onSelectNode(output),
                                  ),
                              ],
                            );
                          },
                  ),
                ),
              if (!director && linked.isNotEmpty)
                button(
                  RevericIcons.cube,
                  context.t(LocaleKeys.productionOpenDirector),
                  () => onOpenDirector(linked.first),
                ),
              if (segment && !touch) ...[
                _BarButton(
                  icon: RevericIcons.file_text,
                  label: context.t(LocaleKeys.storyboardSource),
                  onTap: onSource,
                ),
                if (onToSegments != null)
                  _BarButton(
                    icon: RevericIcons.format_list_numbered,
                    label: context.t(LocaleKeys.productionToSegments),
                    onTap: onToSegments,
                  ),
              ],
            ],
            // 导出产物。
            [
              if (video || mediaVideoId != null)
                _BarButton(
                  icon: RevericIcons.download_simple,
                  label: context.t(LocaleKeys.commonExport),
                  onTap: exportAsset,
                ),
              if (director)
                for (final still in [true, false])
                  RevericButton.text(
                    icon: still
                        ? RevericIcons.image_outlined
                        : RevericIcons.movie_outlined,
                    label: context.t(
                      still
                          ? LocaleKeys.productionExportStill
                          : LocaleKeys.productionExportMotion,
                    ),
                    size: RevericButtonSize.compact,
                    loading: exporting.value == still,
                    onPressed: saved && exporting.value == null
                        ? () => export(still)
                        : null,
                  ),
            ],
          ].where((group) => group.isNotEmpty).indexed) ...[
            if (index > 0) separator(),
            ...group,
          ],
      ],
    );
    return toolbar(
      context,
      actions: actions,
      attachToChat: attachToChat,
      openMenu: openMenu,
    );
  }

  static Widget adoptionLabel(BuildContext context, ProductionClipRow clip) =>
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.sm),
        child: Text(
          context.t(
            clip.adoptedAssetId == null
                ? LocaleKeys.productionUnselected
                : LocaleKeys.productionSelected,
          ),
          style: RevericTheme.typographyOf(context).uiSmallSemibold,
        ),
      );

  static Widget previewButton(
    BuildContext context,
    CanvasNode node,
    VoidCallback? onTap, {
    String? mediaType,
  }) {
    if (node.type == canvasNodeTypeImage || node.type == canvasNodeTypeVideo) {
      final image = node.type == canvasNodeTypeImage;
      return _BarButton(
        icon: image
            ? RevericIcons.visibility_outlined
            : RevericIcons.play_arrow,
        label: context.t(image ? LocaleKeys.commonView : LocaleKeys.commonPlay),
        onTap: onTap,
      );
    }
    final (icon, label) = switch (node.type) {
      canvasNodeTypeStaging => (
        RevericIcons.cube,
        LocaleKeys.productionOpenDirector,
      ),
      canvasNodeTypeText => (
        RevericIcons.visibility_outlined,
        LocaleKeys.commonView,
      ),
      canvasNodeTypeEditing => (
        RevericIcons.arrow_square_out,
        LocaleKeys.commonOpen,
      ),
      _ => (
        RevericIcons.play_arrow,
        node.mediaAssetId == null
            ? LocaleKeys.productionPreviewAdopted
            : mediaType == 'video'
            ? LocaleKeys.commonPlay
            : LocaleKeys.commonView,
      ),
    };
    return RevericButton.text(
      icon: icon,
      label: context.t(label),
      size: RevericButtonSize.compact,
      onPressed: onTap,
    );
  }

  static Widget sourceButton(BuildContext context, VoidCallback? onTap) =>
      RevericButton.text(
        icon: RevericIcons.file_text,
        label: context.t(LocaleKeys.storyboardSource),
        size: RevericButtonSize.compact,
        onPressed: onTap,
      );

  static Widget historyButton(
    BuildContext context,
    int count,
    VoidCallback onTap, {
    bool open = false,
  }) => _BarButton(
    icon: RevericIcons.movie_outlined,
    label: context.t(
      LocaleKeys.productionResults,
      namedArgs: {'count': '$count'},
    ),
    open: open,
    onTap: onTap,
  );

  static Widget toolbar(
    BuildContext context, {
    required Widget actions,
    required VoidCallback? attachToChat,
    ValueChanged<Offset>? openMenu,
  }) {
    final touch = ProductionPlatformAdapter.maybeOf(context)?.touch == true;
    final trailing = [
      if (attachToChat != null)
        RevericIconButton(
          icon: RevericIcons.chat_bubble_outline,
          tooltip: context.t(LocaleKeys.productionAddToChat),
          onPressed: attachToChat,
        ),
      if (openMenu != null)
        Builder(
          builder: (context) => RevericIconButton(
            icon: RevericIcons.more_horiz,
            tooltip: context.t(LocaleKeys.commonMoreActions),
            onPressed: () {
              final box = context.findRenderObject()! as RenderBox;
              openMenu(
                box.localToGlobal(
                  Offset(0, box.size.height + RevericSpacing.xs),
                ),
              );
            },
          ),
        ),
    ];
    return Material(
      type: MaterialType.transparency,
      child: CanvasGlass(
        raised: true,
        padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.xs),
        child: SizedBox(
          height: touch ? RevericSizes.touchTargetSize : 40,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (touch)
                Flexible(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: actions,
                  ),
                )
              else
                actions,
              ...trailing,
            ],
          ),
        ),
      ),
    );
  }
}

/// 工具条上的图标 + 文字按钮；带弹层的按钮展开时保持 hover 底色。
class _BarButton extends StatelessWidget {
  const _BarButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.open = false,
    this.dropdown = false,
  });
  final String icon;
  final String label;
  final VoidCallback? onTap;
  final bool open;

  /// 点开是菜单，标签后面带下拉箭头。
  final bool dropdown;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final color = onTap == null
        ? colors.textSubtle
        : open
        ? colors.textPrimary
        : colors.textSecondary;
    return ProductionPill(
      open: open,
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RevericIcon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: typo.uiSmall.copyWith(
              color: color,
              fontWeight: FontWeight.w500,
            ),
          ),
          if (dropdown) ...[
            const SizedBox(width: 3),
            RevericIcon(RevericIcons.caret_down, size: 10, color: color),
          ],
        ],
      ),
    );
  }
}
