// 职责: 按作品来源订阅只读快照，为共用制片画布提供分镜、节点详情和聊天引用。
// 关联文件:
//   lib/shared/providers/remote_production.dart
//   lib/shared/widgets/production/board.dart
//   lib/mobile/features/production/node_detail.dart
//   lib/mobile/features/production/storyboard.dart
//   lib/mobile/features/production/workspace_page.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/mobile.json
//   assets/translations/zh-CN/mobile.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/widgets/production/support.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/novel_workspace.dart';
import '../../../shared/models/screenplay.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/production_canvas.dart';
import '../../../shared/providers/remote_production.dart';
import '../../../shared/services/ai/media/nodes.dart' show productionNodePath;
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/canvas/floating_cluster.dart';
import '../../../shared/widgets/production/board.dart';
import '../../../shared/widgets/production/canvas_controls.dart';
import '../../../shared/widgets/production/region.dart';
import '../../../shared/widgets/production/touch_toolbar.dart';
import '../../widgets/sheet.dart';
import '../../../shared/widgets/production/asset_picker.dart';
import '../../../shared/widgets/production/platform_adapter.dart';
import '../../../shared/widgets/production/node_bar.dart';
import 'node_detail.dart';
import 'storyboard.dart';

class ProductionSnapshotBinding extends HookConsumerWidget {
  const ProductionSnapshotBinding({
    super.key,
    required this.episode,
    required this.canvasId,
    required this.nodeId,
    required this.leading,
    required this.onAttach,
    required this.onSource,
  });

  final EpisodeRef episode;
  final String? canvasId, nodeId;
  final Widget leading;
  final ValueChanged<AiContextReference> onAttach;
  final Future<void> Function(String sceneId) onSource;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final work = episode.work;
    final focus = useState(nodeId);
    final storyboard = useState(false);
    final camera = useMemoized(ProductionBoardCamera.new);
    final link = canvasId == null
        ? ref.watch(productionEpisodeCanvasProvider(episode))
        : AsyncData(canvasId);
    final id = link.value;
    final hasEpisode = episode.episodeId.isNotEmpty;
    final snapshot = id == null
        ? null
        : ref.watch(
            productionCanvasSnapshotProvider((work: work, canvasId: id)),
          );
    final data = snapshot?.value;
    final hasAssets = useMemoized(
      () =>
          data?.nodes.any(
            (node) =>
                node.mediaAssetId != null ||
                data.clips[node.clipId]?.adoptedAssetId != null,
          ) ??
          false,
      [data],
    );
    final topInset =
        ProductionTouchToolbar.topOf(context) + RevericSizes.touchTargetSize;

    void details(CanvasNode? node, ProductionClipRow? clip) {
      showMobileSheet<void>(
        context: context,
        builder: (_) => ProductionNodeDetailSheet(
          work: work,
          node: node,
          clip: clip,
          title: productionNodeDetailTitle(context, node, clip),
        ),
      );
    }

    void attach(CanvasNode node, ProductionClipRow? clip) {
      onAttach(
        AiContextReference(
          section: NovelWorkspaceSection.storyboard,
          itemId: node.id,
          label: productionNodeDetailTitle(context, node, clip),
          path: productionNodePath(episode.episodeId, node.id),
        ),
      );
    }

    Widget error() => Center(
      child: RevericPlaceholder.error(
        title: context.t(LocaleKeys.commonLoadFailed),
      ),
    );
    final tools = ProductionCanvasTools(
      readOnly: true,
      onAssets: () => showProductionPanel<void>(
        context: context,
        wide: true,
        builder: (_) => ProductionAssetPicker(
          work: work,
          types: const {'image', 'video', 'audio'},
          readOnly: true,
        ),
      ),
    );

    Widget body() {
      if ((link.hasError && !link.hasValue) ||
          (snapshot?.hasError == true && data == null)) {
        return error();
      }
      if (!link.hasValue || (id != null && data == null)) {
        return const Center(child: CircularProgressIndicator());
      }
      if (storyboard.value && hasEpisode) {
        return Padding(
          padding: EdgeInsets.only(top: topInset),
          child: MobileProductionStoryboard(
            work: work,
            episodeId: episode.episodeId,
            focusedClipId: data?.nodes
                .where((n) => n.id == focus.value)
                .firstOrNull
                ?.clipId,
            onSource: onSource,
            onProduce: (clip) {
              final node = data?.nodes
                  .where((n) => n.clipId == clip.id)
                  .firstOrNull;
              if (node == null) {
                // 未放置的分镜只能查看，不能让手机补建节点。
                details(null, clip);
                return;
              }
              focus.value = node.id;
              storyboard.value = false;
            },
          ),
        );
      }
      final empty = Center(
        child: RevericPlaceholder.empty(
          icon: RevericIcons.space_dashboard_outlined,
          title: context.t(LocaleKeys.mobileEditorEntryNoContent),
        ),
      );
      if (id == null || data == null) {
        return LayoutBuilder(
          builder: (context, box) {
            final vertical = box.maxWidth < 600;
            return Stack(
              children: [
                empty,
                positionProductionTools(
                  vertical: vertical,
                  topInset: topInset,
                  bottom:
                      MediaQuery.paddingOf(context).bottom + RevericSpacing.x2l,
                  child: CanvasFloatingCluster(
                    axis: vertical ? Axis.vertical : Axis.horizontal,
                    children: [tools],
                  ),
                ),
              ],
            );
          },
        );
      }
      final shots = hasEpisode
          ? ref.watch(productionStoryboardShotsProvider(episode))
          : const AsyncData<List<ProductionClipRow>>([]);
      final scenes = hasEpisode
          ? ref.watch(productionSceneHeadersProvider(episode))
          : const AsyncData<List<ScreenplaySceneSummary>>([]);
      if (!shots.hasValue || !scenes.hasValue) {
        return shots.hasError || scenes.hasError
            ? error()
            : const Center(child: CircularProgressIndicator());
      }
      final sceneRows = scenes.value ?? const <ScreenplaySceneSummary>[];
      final shotRows = shots.value ?? const <ProductionClipRow>[];
      final (:sceneLabels, :segmentLabels) = productionBoardLabels(
        context,
        ref,
        work,
        sceneRows,
        shotRows,
      );
      final assets = hasAssets
          ? ref.watch(productionAssetsProvider(work)).value
          : null;
      final selected = data.nodes
          .where((node) => node.id == focus.value)
          .firstOrNull;
      final clip = data.clips[selected?.clipId];
      final asset = assets?[selected?.mediaAssetId ?? clip?.adoptedAssetId];
      final results = clip == null
          ? null
          : ref.watch(
              productionClipResultsProvider((work: work, clipId: clip.id)),
            );
      void preview(CanvasNode node) {
        if (node.stagingId != null) {
          openProductionDirectorPreview(context, work, node);
        } else if (node.editingId != null) {
          openProductionEditingPreview(context, work, node);
        } else if (asset != null) {
          productionPlatform(
            context,
          ).previewAsset(context, asset: asset.ref, work: work);
        } else {
          details(node, clip);
        }
      }

      return ProductionBoard.snapshot(
        target: (work: work, canvasId: id),
        snapshot: data,
        assets: assets ?? const {},
        bar: selected == null
            ? null
            : ProductionNodeBar.toolbar(
                context,
                attachToChat: () => attach(selected, clip),
                actions: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (clip?.sceneId case final sceneId?)
                      if (sceneRows.any((scene) => scene.id == sceneId))
                        ProductionNodeBar.sourceButton(
                          context,
                          () => productionRun(context, () => onSource(sceneId)),
                        ),
                    if (clip?.sceneId != null)
                      ProductionNodeBar.adoptionLabel(context, clip!),
                    if (clip != null)
                      ProductionNodeBar.historyButton(
                        context,
                        results?.value?.length ?? 0,
                        () => details(selected, clip),
                      ),
                    if (selected.type != canvasNodeTypeAudio &&
                        selected.type != canvasNodeTypeGroup &&
                        asset?.type != 'audio')
                      ProductionNodeBar.previewButton(
                        context,
                        selected,
                        selected.isGenerationNode && asset == null
                            ? null
                            : () => preview(selected),
                        mediaType: asset?.type,
                      ),
                  ],
                ),
              ),
        onPreviewText: (node) => details(node, null),
        selected: focus.value,
        segments: shotRows,
        segmentLabels: segmentLabels,
        sceneLabels: sceneLabels,
        camera: camera,
        tools: tools,
        empty: empty,
        onOpenDirector: (node) =>
            openProductionDirectorPreview(context, work, node),
        topInset: topInset,
        onSelect: (node) => focus.value = node.id,
        onClear: () => focus.value = null,
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        body(),
        ProductionTouchToolbar(
          leading: leading,
          storyboard: storyboard.value,
          showSwitch: hasEpisode,
          onSwitch: () => storyboard.value = !storyboard.value,
        ),
      ],
    );
  }
}
