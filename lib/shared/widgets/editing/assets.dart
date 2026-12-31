// 职责: 右栏「素材」：按片段采用结果与资产库里的视频、图片、音频分组列出素材，支持筛选、导入、加入或移出资产库、拖到时间线、加到播放头和替换。
// 关联文件:
//   lib/shared/widgets/editing/controller.dart
//   lib/shared/providers/production_media.dart
//   lib/shared/providers/storyboard.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/file-access.md
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../components/reveric_button.dart';
import '../../components/reveric_icon_button.dart';
import '../../components/reveric_more_menu_button.dart';
import '../../models/optional.dart';
import '../../models/production/library_asset.dart';
import '../production/asset_thumbnail.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../providers/production_media.dart';
import '../../providers/screenplay_providers.dart';
import '../../providers/storyboard.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../../theme/theme.dart';
import '../production/library_menu_item.dart';
import 'controller.dart';
import 'host.dart';
import 'nested_timeline.dart';
import '../../services/editing/service.dart';
import '../../database/novel_content_database.dart';
import '../../models/screenplay.dart';
import 'support.dart';

class EditingAssets extends HookConsumerWidget {
  const EditingAssets({
    super.key,
    required this.controller,
    required this.host,
    this.touch = false,
  });
  final EditingController controller;
  final EditingWorkspaceHost host;
  final bool touch;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final work = controller.session.projects.work;
    final episodeId = host.episodeId;
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final assets = ref.watch(mediaAssetsProvider(work)).value ?? const [];
    final adoptedById = {for (final asset in assets) asset.id: asset};
    final shots = episodeId == null
        ? const <ProductionClipRow>[]
        : ref
                  .watch(
                    storyboardShotsProvider((work: work, episodeId: episodeId)),
                  )
                  .value ??
              const [];
    final scenes = episodeId == null
        ? const <ScreenplaySceneSummary>[]
        : ref.watch(screenplayScenesProvider(work, episodeId)).value ??
              const [];
    final canvasClips = useStream(
      useMemoized(
        () => episodeId == null
            ? controller.session.projects.watchCanvasAdopted(
                controller.session.editingId,
              )
            : const Stream<List<EditingAdoptedClip>>.empty(),
        [controller.session, episodeId],
      ),
    );
    final replaceFor = controller.replaceFor;
    final filter = useState('video');
    final busy = useState(false);
    final activeImport = useRef<MediaCancellation?>(null);
    useEffect(() {
      if (!touch) {
        return null;
      }
      return () => unawaited(activeImport.value?.cancel());
    }, [touch]);
    useEffect(() {
      if (replaceFor != null) {
        filter.value = 'video';
      }
      return null;
    }, [replaceFor]);
    final doc = controller.doc;
    final used = <String, int>{};
    for (final c in doc.clips) {
      if (c.media != null) {
        used.update(c.media!.source.assetId, (n) => n + 1, ifAbsent: () => 1);
      }
    }

    Future<void> act(Future<void> Function() action) async {
      if (busy.value) {
        return;
      }
      busy.value = true;
      try {
        await editingRun(context, action);
      } finally {
        if (context.mounted) {
          busy.value = false;
        }
      }
    }

    Future<void> import() async {
      final cancellation = MediaCancellation();
      activeImport.value = cancellation;
      try {
        await host.pickImportMedia(cancellation);
      } finally {
        activeImport.value = null;
      }
    }

    Widget item(EditingMedia media, {String? subtitle, bool tile = false}) {
      final count = used[media.assetId];
      final canReplace =
          replaceFor != null &&
          (media.type == 'video' || media.type == 'image');
      final asset = adoptedById[media.assetId]!;
      final libraryItem = asset.isProtectedBuiltin
          ? null
          : assetLibraryMenuItem(
              context,
              inLibrary: asset.inLibrary,
              onToggle: () => act(
                () => ref
                    .read(assetCommandsProvider(asset.ref.source))
                    .update(
                      asset.ref,
                      ownerId: asset.novelId,
                      inLibrary: Optional.present(!asset.inLibrary),
                    ),
              ),
            );
      final primary = canReplace
          ? RevericButton.secondary(
              label: context.t(LocaleKeys.editingReplaceAction),
              size: RevericButtonSize.compact,
              onPressed: busy.value
                  ? null
                  : () => act(() => controller.replace(context, media)),
            )
          : RevericIconButton(
              icon: RevericIcons.add,
              tooltip: context.t(LocaleKeys.editingAddAtPlayhead),
              onPressed: busy.value
                  ? null
                  : () => act(() => controller.addAtPlayhead(context, media)),
            );
      return _BinItem(
        media: media,
        tile: tile,
        touch: touch,
        asset: asset,
        subtitle: [
          ?subtitle,
          if (count != null)
            context.t(
              LocaleKeys.editingUsedCount,
              namedArgs: {'count': '$count'},
            ),
        ].join(' · '),
        action: libraryItem == null
            ? primary
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  primary,
                  if (touch)
                    RevericIconButton(
                      icon: libraryItem.icon!,
                      tooltip: libraryItem.label,
                      onPressed: busy.value ? null : libraryItem.onTap,
                    )
                  else
                    RevericMoreMenuButton(entries: () => [libraryItem]),
                ],
              ),
      );
    }

    Widget section(String label, {int? count}) => Padding(
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.xs,
        RevericSpacing.md,
        RevericSpacing.xs,
        RevericSpacing.xs,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: typo.uiTinySemibold.copyWith(color: colors.textMuted),
            ),
          ),
          if (count != null)
            Text(
              '$count',
              style: typo.uiTiny.copyWith(
                color: colors.textSubtle,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
        ],
      ),
    );

    final sceneById = {for (final s in scenes) s.id: s};
    final perScene = <String, int>{};
    final segments = episodeId == null
        ? [
            for (final clip in canvasClips.data ?? <EditingAdoptedClip>[])
              (
                clipId: clip.id,
                title: clip.title.trim().isEmpty
                    ? context.t(LocaleKeys.productionVideoTag)
                    : clip.title,
                assetId: clip.assetId,
                number: null as String?,
              ),
          ]
        : [
            for (final shot in shots.where((s) => s.kind == 'video'))
              (
                clipId: shot.id,
                title: shot.title,
                assetId: shot.adoptedAssetId,
                number:
                    '${sceneById[shot.sceneId]?.sceneNumber ?? '?'}.${perScene.update(shot.sceneId ?? '', (n) => n + 1, ifAbsent: () => 1)}'
                        as String?,
              ),
          ];
    final adoptedIds = {
      for (final s in segments)
        if (s.assetId != null) s.assetId!,
    };
    List<EditingMedia> of(String type) => [
      for (final a in assets)
        if (a.inLibrary && !adoptedIds.contains(a.id) && a.type == type)
          EditingMedia(assetId: a.id, type: type, name: a.name),
    ];
    final others = of('video');
    final replacing = replaceFor == null
        ? null
        : doc.clips.where((c) => c.id == replaceFor).firstOrNull;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (replacing != null)
          Container(
            margin: const EdgeInsets.fromLTRB(
              RevericSpacing.md,
              RevericSpacing.sm,
              RevericSpacing.md,
              RevericSpacing.xs,
            ),
            padding: const EdgeInsets.fromLTRB(RevericSpacing.md, 2, 2, 2),
            decoration: BoxDecoration(
              color: colors.selected,
              border: Border.all(color: colors.accent),
              borderRadius: BorderRadius.circular(RevericRadius.large),
            ),
            child: Row(
              children: [
                RevericIcon(
                  RevericIcons.arrows_clockwise,
                  size: 13,
                  color: colors.textPrimary,
                ),
                const SizedBox(width: RevericSpacing.xs),
                Expanded(
                  child: Text(
                    context.t(
                      LocaleKeys.editingReplacing,
                      namedArgs: {
                        'name': editingClipLabel(controller, replacing),
                      },
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typo.uiSmall.copyWith(color: colors.textPrimary),
                  ),
                ),
                RevericIconButton(
                  icon: RevericIcons.close,
                  tooltip: context.t(LocaleKeys.commonCancel),
                  onPressed: () => controller.showAssets(false),
                ),
              ],
            ),
          ),
        _MediaCategoryTabs(
          selected: filter.value,
          touch: touch,
          onChanged: (v) => filter.value = v,
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              RevericSpacing.sm,
              RevericSpacing.xs,
              RevericSpacing.sm,
              RevericSpacing.lg,
            ),
            children: [
              if (filter.value == 'video') ...[
                if (!controller.readOnly && replacing == null)
                  InsertTimelineButton(
                    controller: controller,
                    presenter: host.platform.presentPanel,
                  ),
                section(
                  context.t(LocaleKeys.editingAdoptedSegments),
                  count: segments.length,
                ),
                if (canvasClips.hasError)
                  Text(context.t(LocaleKeys.commonLoadFailed)),
                for (final s in segments)
                  if (adoptedById[s.assetId] == null)
                    _PendingItem(
                      title: s.number == null
                          ? s.title
                          : '${context.t(LocaleKeys.productionExportSegment, namedArgs: {'number': s.number!})} · ${s.title}',
                    )
                  else
                    item(
                      EditingMedia(
                        assetId: s.assetId!,
                        type: 'video',
                        name: s.title,
                        productionClipId: s.clipId,
                      ),
                      subtitle: s.number == null
                          ? null
                          : context.t(
                              LocaleKeys.productionExportSegment,
                              namedArgs: {'number': s.number!},
                            ),
                    ),
                if (others.isNotEmpty) ...[
                  section(
                    context.t(LocaleKeys.editingOtherVideos),
                    count: others.length,
                  ),
                  for (final m in others) item(m),
                ],
                if (segments.isEmpty && others.isEmpty && !canvasClips.hasError)
                  _EmptyBinBox(
                    icon: RevericIcons.movie_outlined,
                    message: context.t(LocaleKeys.editingDragHint),
                  ),
              ] else if (filter.value == 'image') ...[
                if (of('image').isEmpty)
                  _EmptyBinBox(
                    icon: RevericIcons.image_outlined,
                    message: context.t(LocaleKeys.editingDragHint),
                  )
                else
                  LayoutBuilder(
                    builder: (context, constraints) {
                      const gap = RevericSpacing.sm;
                      final width = (constraints.maxWidth - gap) / 2;
                      final images = of('image');
                      return Wrap(
                        spacing: gap,
                        runSpacing: gap,
                        children: [
                          for (final m in images)
                            SizedBox(width: width, child: item(m, tile: true)),
                        ],
                      );
                    },
                  ),
              ] else ...[
                if (of(filter.value).isEmpty)
                  _EmptyBinBox(
                    icon: RevericIcons.music_notes,
                    message: context.t(LocaleKeys.editingDragHint),
                  )
                else
                  for (final m in of(filter.value)) item(m),
              ],
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.all(RevericSpacing.md),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: colors.borderSubtle)),
          ),
          child: RevericButton.secondary(
            label: context.t(LocaleKeys.commonImport),
            icon: RevericIcons.upload,
            size: touch
                ? RevericButtonSize.standard
                : RevericButtonSize.compact,
            onPressed: busy.value ? null : () => act(import),
          ),
        ),
      ],
    );
  }
}

/// 素材一项：可拖到时间线；悬停时露出「＋」或「替换」。
class _BinItem extends HookWidget {
  const _BinItem({
    required this.media,
    required this.asset,
    this.subtitle = '',
    this.action,
    this.tile = false,
    required this.touch,
  });
  final EditingMedia media;

  /// 网格格子：上方 16:9 缩略图、下方名称，操作浮在缩略图右上角。
  final bool tile;
  final bool touch;
  final LibraryAsset asset;
  final String subtitle;
  final Widget? action;
  @override
  Widget build(BuildContext context) {
    final hover = useState(false);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final m = media;
    Widget cell() => Container(
      padding: const EdgeInsets.all(RevericSpacing.xs),
      decoration: BoxDecoration(
        color: hover.value ? colors.hover : null,
        borderRadius: BorderRadius.circular(RevericRadius.large),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: LayoutBuilder(
              builder: (context, constraints) => Stack(
                children: [
                  SizedBox.fromSize(
                    size: constraints.biggest,
                    child: AssetLibraryThumbnail(asset: asset),
                  ),
                  if (action != null)
                    Positioned(
                      top: RevericSpacing.xs,
                      right: RevericSpacing.xs,
                      child: Opacity(
                        opacity: touch || hover.value ? 1 : 0,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.surface,
                            borderRadius: BorderRadius.circular(
                              RevericRadius.medium,
                            ),
                          ),
                          child: action,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (m.name.isNotEmpty || subtitle.isNotEmpty) ...[
            const SizedBox(height: RevericSpacing.xs),
            Text(
              [
                if (m.name.isNotEmpty) m.name,
                if (subtitle.isNotEmpty) subtitle,
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typo.uiTiny.copyWith(color: colors.textMuted),
            ),
          ],
        ],
      ),
    );
    Widget row({bool feedback = false}) => Container(
      width: feedback ? 240 : null,
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.xs,
        vertical: 5,
      ),
      decoration: BoxDecoration(
        color: feedback || hover.value ? colors.hover : null,
        borderRadius: BorderRadius.circular(RevericRadius.large),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 48,
            height: 27,
            child: AssetLibraryThumbnail(asset: asset),
          ),
          const SizedBox(width: RevericSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  m.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiSmallSemibold.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
                if (subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typo.uiTiny.copyWith(color: colors.textMuted),
                  ),
              ],
            ),
          ),
          if (!feedback && action != null)
            Opacity(opacity: touch || hover.value ? 1 : 0, child: action),
        ],
      ),
    );
    final item = tile ? cell() : row();
    if (touch) {
      return item;
    }
    return MouseRegion(
      onEnter: (_) => hover.value = true,
      onExit: (_) => hover.value = false,
      cursor: SystemMouseCursors.grab,
      child: Tooltip(
        message: context.t(LocaleKeys.editingDragHint),
        waitDuration: const Duration(milliseconds: 800),
        child: Draggable<EditingMedia>(
          data: m,
          dragAnchorStrategy: pointerDragAnchorStrategy,
          feedback: Material(
            color: colors.surface,
            elevation: 4,
            borderRadius: BorderRadius.circular(RevericRadius.large),
            child: row(feedback: true),
          ),
          child: item,
        ),
      ),
    );
  }
}

/// 顶部图标 + 标签分类条，带底部高亮指示条。
class _MediaCategoryTabs extends StatelessWidget {
  const _MediaCategoryTabs({
    required this.selected,
    required this.touch,
    required this.onChanged,
  });
  final String selected;
  final bool touch;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final tabs = [
      (
        value: 'video',
        icon: RevericIcons.movie_outlined,
        label: context.t(LocaleKeys.editingFilterVideo),
      ),
      (
        value: 'image',
        icon: RevericIcons.image_outlined,
        label: context.t(LocaleKeys.editingFilterImage),
      ),
      (
        value: 'audio',
        icon: RevericIcons.music_notes,
        label: context.t(LocaleKeys.editingFilterAudio),
      ),
    ];
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.borderSubtle)),
      ),
      child: Row(
        children: [
          for (final tab in tabs)
            Expanded(
              child: InkWell(
                onTap: () => onChanged(tab.value),
                child: SizedBox(
                  height: touch ? RevericSizes.touchTargetSize : 46,
                  child: Stack(
                    children: [
                      Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            RevericIcon(
                              tab.icon,
                              size: 15,
                              color: selected == tab.value
                                  ? colors.textPrimary
                                  : colors.textMuted,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              tab.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  (selected == tab.value
                                          ? typo.uiTinySemibold
                                          : typo.uiTiny)
                                      .copyWith(
                                        color: selected == tab.value
                                            ? colors.textPrimary
                                            : colors.textMuted,
                                      ),
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        left: RevericSpacing.lg,
                        right: RevericSpacing.lg,
                        bottom: 0,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          height: 2,
                          decoration: BoxDecoration(
                            color: selected == tab.value
                                ? colors.accent
                                : Colors.transparent,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(2),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 空分类占位盒。
class _EmptyBinBox extends StatelessWidget {
  const _EmptyBinBox({required this.icon, required this.message});
  final String icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      margin: const EdgeInsets.only(top: RevericSpacing.md),
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.lg,
        vertical: RevericSpacing.x3l,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceContainer.withValues(alpha: .6),
        border: Border.all(color: colors.borderSubtle),
        borderRadius: BorderRadius.circular(RevericRadius.large),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RevericIcon(icon, size: 18, color: colors.textSubtle),
          const SizedBox(height: RevericSpacing.sm),
          Text(
            message,
            textAlign: TextAlign.center,
            style: typo.uiTiny.copyWith(color: colors.textMuted),
          ),
        ],
      ),
    );
  }
}

/// 还没有采用结果的片段：只占一行灰字，不可拖拽。
class _PendingItem extends StatelessWidget {
  const _PendingItem({required this.title});
  final String title;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.xs,
        vertical: RevericSpacing.xs,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typo.uiSmall.copyWith(color: colors.textSubtle),
            ),
          ),
          const SizedBox(width: RevericSpacing.sm),
          Text(
            context.t(LocaleKeys.editingNotAdopted),
            style: typo.uiTiny.copyWith(color: colors.textSubtle),
          ),
        ],
      ),
    );
  }
}
