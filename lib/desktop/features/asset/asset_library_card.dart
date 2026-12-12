// 职责: 渲染资产库单条媒体卡片与缩略图（图片/视频首帧/音频占位），并提供右键与更多菜单动作。
// 关联文件:
//   lib/desktop/features/asset/asset_library_view.dart
//   lib/shared/widgets/production/video_thumb.dart
//   lib/shared/services/production/library_service.dart
//   lib/shared/database/app_database.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
//   .agents/rules/performance.md
import 'dart:async';
import 'dart:io';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_context_menu.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/database/app_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/models/production/asset_content.dart';
import '../../../shared/models/production/builtin_voices.dart';
import '../../../shared/models/production/media.dart';
import '../../../shared/services/production/ffmpeg_runner.dart';
import '../../../shared/services/production/library_service.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/production/video_thumb.dart';
import '../../../shared/widgets/production/library_menu_item.dart';

final _log = AppLogger.forModule('AssetLibraryCard');

String? formatAssetDuration(int? durationMs) {
  if (durationMs == null || durationMs <= 0) {
    return null;
  }
  final totalSeconds = (durationMs / 1000).round();
  final minutes = totalSeconds ~/ 60;
  final seconds = totalSeconds % 60;
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}

String? formatAssetBytes(int? bytes) {
  if (bytes == null || bytes <= 0) {
    return null;
  }
  if (bytes < 1024) {
    return '$bytes B';
  }
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

int? assetDurationMs(AssetRow asset) {
  final content = asset.content;
  if (content is VideoAssetContent) {
    return content.durationMs;
  }
  if (content is AudioAssetContent) {
    return content.durationMs;
  }
  return null;
}

String assetTypeIcon(String type) {
  return switch (type) {
    'video' => RevericIcons.video_camera,
    'audio' => RevericIcons.waveform,
    _ => RevericIcons.image,
  };
}

class AssetLibraryThumbnail extends HookWidget {
  const AssetLibraryThumbnail({
    super.key,
    required this.library,
    required this.asset,
    this.fit = BoxFit.cover,
  });

  final MediaLibraryService library;
  final AssetRow asset;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final stored = asset.path;
    // 解析路径并同步检查文件只在路径变化时做一次，避免网格每次重建都逐卡读盘。
    final resolved = useMemoized(() {
      if (stored == null) {
        return null;
      }
      try {
        final path = library.resolvePath(stored);
        return File(path).existsSync() ? path : null;
      } catch (_) {
        return null;
      }
    }, [library, stored]);

    if (resolved == null) {
      return ColoredBox(
        color: colors.surfaceDim,
        child: Center(
          child: Tooltip(
            message: context.t(LocaleKeys.productionFileMissing),
            child: RevericIcon(
              RevericIcons.broken_image_outlined,
              size: 20,
              color: colors.error,
            ),
          ),
        ),
      );
    }

    if (asset.type == 'image') {
      return ProductionCoverFileImage(
        file: File(resolved),
        maxZoom: 1.5,
        fit: fit,
        fallback: ColoredBox(
          color: colors.surfaceDim,
          child: Center(
            child: RevericIcon(
              RevericIcons.broken_image_outlined,
              size: 20,
              color: colors.error,
            ),
          ),
        ),
      );
    }

    if (asset.type == 'video' && stored != null) {
      return _LibraryVideoThumb(library: library, filePath: stored, fit: fit);
    }

    return ColoredBox(
      color: colors.surfaceDim,
      child: Center(
        child: RevericIcon(
          RevericIcons.waveform,
          size: 26,
          color: colors.textMuted,
        ),
      ),
    );
  }
}

class _LibraryVideoThumb extends HookWidget {
  const _LibraryVideoThumb({
    required this.library,
    required this.filePath,
    required this.fit,
  });

  final MediaLibraryService library;
  final String filePath;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final active = TickerMode.valuesOf(context).enabled;
    final token = useMemoized(MediaCancellation.new, [
      library,
      filePath,
      active,
    ]);
    useEffect(
      () => () {
        unawaited(token.cancel());
      },
      [token],
    );
    final thumb = useFuture(
      useMemoized(() async {
        if (!active) {
          return null;
        }
        try {
          return await library.videoThumbnail(filePath, cancellation: token);
        } on MediaException catch (error) {
          if (error.reason != MediaFailure.cancelled) {
            _log.warning('video thumb failed reason=${error.reason.name}');
          }
          return null;
        } catch (error) {
          _log.warning('video thumb failed error=$error');
          return null;
        }
      }, [library, filePath, active, token]),
    );

    final placeholder = ColoredBox(
      color: colors.surfaceDim,
      child: Center(
        child: RevericIcon(
          RevericIcons.video_camera,
          size: 24,
          color: colors.textMuted,
        ),
      ),
    );

    final file = thumb.data;
    final fileExists = useMemoized(() => file?.existsSync() ?? false, [file]);
    if (file == null || !fileExists) {
      return placeholder;
    }

    return ProductionCoverFileImage(
      file: file,
      maxZoom: 1.5,
      fit: fit,
      fallback: placeholder,
      gaplessPlayback: true,
      placeholderUntilDecoded: true,
    );
  }
}

class AssetLibraryCard extends HookWidget {
  const AssetLibraryCard({
    super.key,
    required this.library,
    required this.asset,
    required this.sourceLabel,
    required this.selected,
    required this.onSelect,
    required this.onPreview,
    this.onToggleLibrary,
    required this.onToggleFavorite,
    required this.onExport,
    this.onDelete,
    this.showInLibraryBadge = true,
    this.onShareGlobal,
    this.onOpenWork,
    this.onAddToCanvas,
  });

  final MediaLibraryService library;
  final AssetRow asset;
  final String sourceLabel;
  final bool selected;

  /// 「已入库」筛选下每张卡都已入库，角标只会重复噪音，由调用方关闭。
  final bool showInLibraryBadge;
  final VoidCallback onSelect;
  final VoidCallback onPreview;
  final VoidCallback? onToggleLibrary;
  final VoidCallback onToggleFavorite;
  final VoidCallback onExport;
  final VoidCallback? onDelete;
  final VoidCallback? onShareGlobal;
  final VoidCallback? onOpenWork;
  final VoidCallback? onAddToCanvas;

  Future<void> _showContextMenu(BuildContext context, Offset position) {
    final colors = RevericTheme.colorsOf(context);
    return showRevericContextMenu(
      context: context,
      position: position,
      entries: [
        if (onAddToCanvas != null) ...[
          RevericMenuItem(
            icon: RevericIcons.add,
            iconColor: colors.accent,
            label: context.t(LocaleKeys.assetLibraryAddToCanvas),
            onTap: onAddToCanvas!,
          ),
          const RevericMenuDivider(),
        ],
        RevericMenuItem(
          icon: RevericIcons.visibility_outlined,
          iconColor: colors.textSecondary,
          label: context.t(LocaleKeys.commonPreview),
          onTap: onPreview,
        ),
        if (onToggleLibrary != null)
          assetLibraryMenuItem(
            context,
            asset: asset,
            onToggle: onToggleLibrary!,
          ),
        RevericMenuItem(
          icon: RevericIcons.star,
          iconColor: asset.favorite ? colors.accent : colors.textSecondary,
          label: context.t(
            asset.favorite
                ? LocaleKeys.assetLibraryFavoriteRemove
                : LocaleKeys.assetLibraryFavoriteAdd,
          ),
          onTap: onToggleFavorite,
        ),
        if (onShareGlobal != null)
          RevericMenuItem(
            icon: RevericIcons.share_outlined,
            iconColor: colors.textSecondary,
            label: context.t(LocaleKeys.assetLibraryShareGlobal),
            onTap: onShareGlobal!,
          ),
        RevericMenuItem(
          icon: RevericIcons.download_simple,
          iconColor: colors.textSecondary,
          label: context.t(LocaleKeys.commonExport),
          onTap: onExport,
        ),
        if (onOpenWork != null)
          RevericMenuItem(
            icon: RevericIcons.arrow_square_out,
            iconColor: colors.textSecondary,
            label: context.t(LocaleKeys.assetLibraryOpenWork),
            onTap: onOpenWork!,
          ),
        if (onDelete != null) ...[
          const RevericMenuDivider(),
          RevericMenuItem(
            icon: RevericIcons.delete_outline,
            iconColor: colors.warningText,
            labelColor: colors.warningText,
            label: context.t(LocaleKeys.commonDelete),
            onTap: onDelete!,
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    // 悬停只影响右下角快捷操作，用 notifier 局部重建，不重建缩略图。
    final hovered = useValueNotifier(false);
    final lastTapAt = useRef<DateTime?>(null);
    final durationLabel = formatAssetDuration(assetDurationMs(asset));

    void handleTap() {
      final now = DateTime.now();
      final previous = lastTapAt.value;
      onSelect();
      if (previous != null &&
          now.difference(previous) <= const Duration(milliseconds: 350)) {
        lastTapAt.value = null;
        onPreview();
        return;
      }
      lastTapAt.value = now;
    }

    return MouseRegion(
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: Material(
        color: colors.surface,
        borderRadius: BorderRadius.circular(RevericRadius.large),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: handleTap,
          onSecondaryTapUp: (details) {
            unawaited(_showContextMenu(context, details.globalPosition));
          },
          hoverColor: colors.hover,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(RevericRadius.large),
              border: Border.all(color: colors.borderSubtle),
            ),
            // 选中描边画在前景层，加粗时不挤动卡片内容。
            foregroundDecoration: selected
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(RevericRadius.large),
                    border: Border.all(color: colors.accent, width: 1.5),
                  )
                : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AssetLibraryThumbnail(library: library, asset: asset),
                      Positioned(
                        left: RevericSpacing.xs,
                        top: RevericSpacing.xs,
                        child: _TypePill(
                          type: asset.type,
                          duration: durationLabel,
                        ),
                      ),
                      Positioned(
                        right: RevericSpacing.xs,
                        top: RevericSpacing.xs,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (asset.favorite)
                              _StatusDot(
                                icon: RevericIcons.star,
                                color: colors.accent,
                                tooltip: context.t(
                                  LocaleKeys.assetLibraryFilterFavorites,
                                ),
                              ),
                            if (showInLibraryBadge && asset.inLibrary) ...[
                              if (asset.favorite)
                                const SizedBox(width: RevericSpacing.xxs),
                              _StatusDot(
                                icon: RevericIcons.bookmark_outline,
                                color: colors.textPrimary,
                                tooltip: context.t(
                                  LocaleKeys.assetLibraryFilterInLibrary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      Positioned(
                        right: RevericSpacing.xs,
                        bottom: RevericSpacing.xs,
                        child: ValueListenableBuilder<bool>(
                          valueListenable: hovered,
                          builder: (context, isHovered, _) {
                            if (!isHovered && !selected) {
                              return const SizedBox.shrink();
                            }
                            return Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (onAddToCanvas != null) ...[
                                  _OverlayMiniAction(
                                    icon: RevericIcons.add,
                                    tooltip: context.t(
                                      LocaleKeys.assetLibraryAddToCanvas,
                                    ),
                                    onTap: onAddToCanvas!,
                                  ),
                                  const SizedBox(width: RevericSpacing.xxs),
                                ],
                                _OverlayMiniAction(
                                  icon: RevericIcons.visibility_outlined,
                                  tooltip: context.t(LocaleKeys.commonPreview),
                                  onTap: onPreview,
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    RevericSpacing.sm,
                    RevericSpacing.xs,
                    RevericSpacing.xxs,
                    RevericSpacing.xs,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              switch (builtinVoiceByAssetId(asset.id)) {
                                final voice? => context.t(voice.nameKey),
                                null =>
                                  asset.name.isEmpty
                                      ? context.t(LocaleKeys.commonUntitled)
                                      : asset.name,
                              },
                              style: typo.uiSmall.copyWith(
                                color: colors.textPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              sourceLabel,
                              style: typo.uiTiny.copyWith(
                                color: colors.textMuted,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      Builder(
                        builder: (buttonContext) => RevericIconButton(
                          icon: RevericIcons.more_horiz,
                          tooltip: context.t(LocaleKeys.commonMoreActions),
                          onPressed: () {
                            final box =
                                buttonContext.findRenderObject() as RenderBox?;
                            if (box == null) {
                              return;
                            }
                            final origin = box.localToGlobal(Offset.zero);
                            unawaited(
                              _showContextMenu(
                                context,
                                Offset(origin.dx, origin.dy + box.size.height),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TypePill extends StatelessWidget {
  const _TypePill({required this.type, this.duration});

  final String type;
  final String? duration;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.xs,
        vertical: RevericSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.86),
        borderRadius: BorderRadius.circular(RevericRadius.small),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RevericIcon(assetTypeIcon(type), size: 12, color: colors.textPrimary),
          if (duration != null) ...[
            const SizedBox(width: RevericSpacing.xxs),
            Text(
              duration!,
              style: typo.uiTiny.copyWith(color: colors.textPrimary),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({
    required this.icon,
    required this.color,
    required this.tooltip,
  });

  final String icon;
  final Color color;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return Tooltip(
      message: tooltip,
      child: Container(
        padding: const EdgeInsets.all(RevericSpacing.xxs),
        decoration: BoxDecoration(
          color: colors.surface.withValues(alpha: 0.86),
          borderRadius: BorderRadius.circular(RevericRadius.small),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: RevericIcon(icon, size: 12, color: color),
      ),
    );
  }
}

class _OverlayMiniAction extends StatelessWidget {
  const _OverlayMiniAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final String icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: colors.surface.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(RevericRadius.small),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(RevericRadius.small),
          child: Container(
            padding: const EdgeInsets.all(RevericSpacing.xs),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(RevericRadius.small),
              border: Border.all(color: colors.borderSubtle),
            ),
            child: RevericIcon(icon, size: 14, color: colors.textPrimary),
          ),
        ),
      ),
    );
  }
}
