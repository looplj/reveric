// 职责: 按资源类型渲染只读聊天业务卡片，支持角色名片、媒体舞台、文档概览、平滑折叠与一键复制。
// 关联文件:
//   lib/shared/widgets/a2ui/components/work_card.dart
//   lib/shared/widgets/production/asset_thumbnail.dart
//   lib/shared/components/reveric_badge.dart
//   lib/shared/components/reveric_surfaces.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/a2ui.json
//   assets/translations/zh-CN/a2ui.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
//   .agents/rules/performance.md

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_badge.dart';
import '../../../components/reveric_surfaces.dart';
import '../../../localization/app_localization.dart';
import '../../../localization/locale_keys.dart';
import '../../../models/production/library_asset.dart';
import '../../../models/work_ref.dart';
import '../../../providers/production_media.dart';
import '../../../theme/theme.dart';
import '../../production/asset_thumbnail.dart';

const _cardRadius = BorderRadius.all(Radius.circular(RevericRadius.x2l));
const _expandDuration = Duration(milliseconds: 180);
const _copiedDuration = Duration(milliseconds: 1500);
const _maxVisibleTags = 5;
const _collapsibleThreshold = 72;

enum WorkPreviewVariant { character, media, document }

enum WorkPreviewBadgeTone { neutral, accent, success, warning, error }

class WorkPreviewBadge {
  const WorkPreviewBadge(
    this.label, [
    this.tone = WorkPreviewBadgeTone.neutral,
  ]);

  final String label;
  final WorkPreviewBadgeTone tone;
}

class WorkPreviewData {
  const WorkPreviewData({
    required this.variant,
    required this.icon,
    required this.kindLabel,
    required this.title,
    this.subtitle,
    this.badge,
    this.summary,
    this.copyableText,
    this.copyLabel,
    this.tags = const [],
    this.specs = const [],
    this.assetId,
    this.mediaType,
    this.aspectRatio,
    this.emptyMediaLabel,
    this.emptyMediaTone = WorkPreviewBadgeTone.neutral,
    this.primaryActionLabel,
    this.primaryActionIcon,
  });

  final WorkPreviewVariant variant;
  final String icon;
  final String kindLabel;
  final String title;
  final String? subtitle;
  final WorkPreviewBadge? badge;
  final String? summary;
  final String? copyableText;
  final String? copyLabel;
  final List<String> tags;
  final List<String> specs;
  final String? assetId;
  final String? mediaType;
  final double? aspectRatio;
  final String? emptyMediaLabel;
  final WorkPreviewBadgeTone emptyMediaTone;
  final String? primaryActionLabel;
  final String? primaryActionIcon;
}

/// 数据加载期间的轻量静态骨架，避免列表项高度跳变与循环转圈。
class WorkCardSkeleton extends StatelessWidget {
  const WorkCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return RevericElevatedCard(
      fallback: colors.surface,
      borderRadius: _cardRadius,
      borderColor: colors.borderSubtle,
      padding: const EdgeInsets.all(RevericSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SkeletonBar(width: 84, height: 10, color: colors.surfaceDim),
          const SizedBox(height: RevericSpacing.sm),
          _SkeletonBar(width: 168, height: 14, color: colors.surfaceDim),
          const SizedBox(height: RevericSpacing.xs),
          _SkeletonBar(
            width: double.infinity,
            height: 11,
            color: colors.surfaceContainer,
          ),
        ],
      ),
    );
  }
}

/// 资源已删除或不可读取时的克制降级提示。
class WorkCardUnavailable extends StatelessWidget {
  const WorkCardUnavailable({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return RevericElevatedCard(
      fallback: colors.surfaceContainer,
      borderRadius: _cardRadius,
      borderColor: colors.borderSubtle,
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.lg,
        vertical: RevericSpacing.md,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RevericIcon(
            RevericIcons.warning_circle,
            size: 14,
            color: colors.textMuted,
          ),
          const SizedBox(width: RevericSpacing.xs),
          Flexible(
            child: Text(
              context.t(LocaleKeys.a2uiComponentUnavailable),
              style: typo.uiSmall.copyWith(color: colors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

class WorkPreview extends ConsumerWidget {
  const WorkPreview({
    super.key,
    required this.card,
    required this.work,
    this.onOpen,
    this.onOpenMedia,
  });

  final WorkPreviewData card;
  final WorkRef work;
  final VoidCallback? onOpen;
  final VoidCallback? onOpenMedia;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = card.assetId;
    final asset = id == null || id.isEmpty
        ? null
        : ref
              .watch(libraryAssetProvider((source: work.source, assetId: id)))
              .value;
    final visibleAsset = asset != null && asset.visibleIn(work) ? asset : null;

    return switch (card.variant) {
      WorkPreviewVariant.character => _CharacterPreviewCard(
        card: card,
        asset: visibleAsset,
        onOpen: onOpen,
      ),
      WorkPreviewVariant.media => _MediaPreviewCard(
        card: card,
        asset: visibleAsset,
        onOpen: onOpen,
        onOpenMedia: visibleAsset != null ? onOpenMedia : null,
      ),
      WorkPreviewVariant.document => _DocumentPreviewCard(
        card: card,
        onOpen: onOpen,
      ),
    };
  }
}

class _CharacterPreviewCard extends StatelessWidget {
  const _CharacterPreviewCard({
    required this.card,
    required this.asset,
    required this.onOpen,
  });

  final WorkPreviewData card;
  final LibraryAsset? asset;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final title = _displayTitle(context, card.title);
    final summary = card.summary?.trim() ?? '';
    return RevericElevatedInkWell(
      fallback: colors.surface,
      borderRadius: _cardRadius,
      borderColor: colors.borderSubtle,
      padding: const EdgeInsets.all(RevericSpacing.lg),
      onTap: onOpen,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CharacterAvatar(name: title, asset: asset),
          const SizedBox(width: RevericSpacing.lg),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: typo.uiSemibold.copyWith(
                          color: colors.textPrimary,
                          height: 1.3,
                        ),
                      ),
                    ),
                    if (card.badge != null) ...[
                      const SizedBox(width: RevericSpacing.xs),
                      RevericBadge(
                        label: card.badge!.label,
                        color: _toneColor(colors, card.badge!.tone),
                      ),
                    ],
                  ],
                ),
                if (card.specs.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    card.specs.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typo.uiTiny.copyWith(color: colors.textMuted),
                  ),
                ],
                if (summary.isNotEmpty) ...[
                  const SizedBox(height: RevericSpacing.xs),
                  Text(
                    summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: typo.uiSmall.copyWith(
                      color: colors.textSecondary,
                      height: 1.45,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (onOpen != null) ...[
            const SizedBox(width: RevericSpacing.xs),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: RevericIcon(
                RevericIcons.chevron_right,
                size: 14,
                color: colors.textMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MediaPreviewCard extends StatelessWidget {
  const _MediaPreviewCard({
    required this.card,
    required this.asset,
    required this.onOpen,
    required this.onOpenMedia,
  });

  final WorkPreviewData card;
  final LibraryAsset? asset;
  final VoidCallback? onOpen;
  final VoidCallback? onOpenMedia;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final title = _displayTitle(context, card.title);
    final prompt = card.copyableText?.trim() ?? '';
    final effectiveType = asset?.type ?? card.mediaType ?? 'image';
    final isAudio = effectiveType == 'audio';
    final isVideo = effectiveType == 'video';
    final actionTap = onOpen ?? onOpenMedia;
    final hasFooter = actionTap != null && card.primaryActionLabel != null;

    return RevericElevatedCard(
      fallback: colors.surface,
      borderRadius: _cardRadius,
      borderColor: colors.borderSubtle,
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (asset != null)
            _MediaStage(
              asset: asset!,
              isAudio: isAudio,
              isVideo: isVideo,
              aspectRatio: card.aspectRatio,
              specs: card.specs,
              onTap: onOpenMedia ?? onOpen,
            )
          else if (card.emptyMediaLabel != null)
            _EmptyMediaStage(
              icon: card.icon,
              label: card.emptyMediaLabel!,
              tone: card.emptyMediaTone,
              onTap: onOpen,
            ),
          Padding(
            padding: const EdgeInsets.all(RevericSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: actionTap,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _KindHeaderRow(card: card, showChevron: false),
                      const SizedBox(height: RevericSpacing.xs),
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: typo.uiSemibold.copyWith(
                          color: colors.textPrimary,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                if (prompt.isNotEmpty) ...[
                  const SizedBox(height: RevericSpacing.sm),
                  _CollapsibleTextBox(
                    label: card.copyLabel,
                    text: prompt,
                    collapsedLines: asset != null ? 2 : 3,
                  ),
                ],
              ],
            ),
          ),
          if (hasFooter)
            _CardActionFooter(
              icon: card.primaryActionIcon ?? RevericIcons.chevron_right,
              label: card.primaryActionLabel!,
              onTap: actionTap,
            ),
        ],
      ),
    );
  }
}

class _DocumentPreviewCard extends StatelessWidget {
  const _DocumentPreviewCard({required this.card, required this.onOpen});

  final WorkPreviewData card;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final title = _displayTitle(context, card.title);
    final summary = card.summary?.trim() ?? '';
    final copyText = card.copyableText?.trim() ?? '';
    final hasCopyBox = copyText.isNotEmpty;
    final hasFooter = onOpen != null && card.primaryActionLabel != null;

    final body = Padding(
      padding: const EdgeInsets.all(RevericSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: hasCopyBox ? onOpen : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _KindHeaderRow(
                  card: card,
                  showChevron: !hasFooter && onOpen != null,
                ),
                const SizedBox(height: RevericSpacing.xs),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiSemibold.copyWith(
                    color: colors.textPrimary,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          if (hasCopyBox) ...[
            const SizedBox(height: RevericSpacing.sm),
            _CollapsibleTextBox(
              label: card.copyLabel,
              text: copyText,
              collapsedLines: 3,
            ),
          ] else if (summary.isNotEmpty) ...[
            const SizedBox(height: RevericSpacing.xs),
            Text(
              summary,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: typo.uiSmall.copyWith(
                color: colors.textSecondary,
                height: 1.5,
              ),
            ),
          ],
          if (card.tags.isNotEmpty) ...[
            const SizedBox(height: RevericSpacing.sm),
            _CompactTagWrap(tags: card.tags),
          ],
        ],
      ),
    );

    if (hasCopyBox || hasFooter) {
      return RevericElevatedCard(
        fallback: colors.surface,
        borderRadius: _cardRadius,
        borderColor: colors.borderSubtle,
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!hasCopyBox && onOpen != null)
              Material(
                color: Colors.transparent,
                child: InkWell(onTap: onOpen, child: body),
              )
            else
              body,
            if (hasFooter)
              _CardActionFooter(
                icon: card.primaryActionIcon ?? RevericIcons.chevron_right,
                label: card.primaryActionLabel!,
                onTap: onOpen!,
              ),
          ],
        ),
      );
    }

    return RevericElevatedInkWell(
      fallback: colors.surface,
      borderRadius: _cardRadius,
      borderColor: colors.borderSubtle,
      onTap: onOpen,
      child: body,
    );
  }
}

class _KindHeaderRow extends StatelessWidget {
  const _KindHeaderRow({required this.card, required this.showChevron});

  final WorkPreviewData card;
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final meta = [
      card.kindLabel,
      if (card.subtitle != null && card.subtitle!.trim().isNotEmpty)
        card.subtitle!.trim(),
    ].join(' · ');
    return Row(
      children: [
        RevericIcon(card.icon, size: 14, color: colors.textMuted),
        const SizedBox(width: RevericSpacing.xs),
        Expanded(
          child: Text(
            meta,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: typo.uiTinySemibold.copyWith(color: colors.textMuted),
          ),
        ),
        if (card.badge != null) ...[
          const SizedBox(width: RevericSpacing.xs),
          RevericBadge(
            label: card.badge!.label,
            color: _toneColor(colors, card.badge!.tone),
          ),
        ] else if (card.specs.isNotEmpty) ...[
          const SizedBox(width: RevericSpacing.xs),
          Text(
            card.specs.join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: typo.uiTiny.copyWith(color: colors.textMuted),
          ),
        ],
        if (showChevron) ...[
          const SizedBox(width: RevericSpacing.xs),
          RevericIcon(
            RevericIcons.chevron_right,
            size: 14,
            color: colors.textMuted,
          ),
        ],
      ],
    );
  }
}

class _MediaStage extends StatelessWidget {
  const _MediaStage({
    required this.asset,
    required this.isAudio,
    required this.isVideo,
    required this.aspectRatio,
    required this.specs,
    required this.onTap,
  });

  final LibraryAsset asset;
  final bool isAudio;
  final bool isVideo;
  final double? aspectRatio;
  final List<String> specs;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    if (isAudio) {
      return Material(
        color: colors.surfaceContainer,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: RevericSpacing.lg,
              vertical: RevericSpacing.md,
            ),
            child: Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.accentAmber.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(RevericRadius.large),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(RevericSpacing.sm),
                    child: RevericIcon(
                      onTap != null
                          ? RevericIcons.play_arrow_rounded
                          : RevericIcons.waveform,
                      size: 18,
                      color: colors.accentAmber,
                    ),
                  ),
                ),
                const SizedBox(width: RevericSpacing.md),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          RevericIcon(
                            RevericIcons.waveform,
                            size: 16,
                            color: colors.textMuted,
                          ),
                          const SizedBox(width: RevericSpacing.xs),
                          if (specs.isNotEmpty)
                            Flexible(
                              child: Text(
                                specs.join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: typo.uiSmall.copyWith(
                                  color: colors.textSecondary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (onTap != null)
                  RevericIcon(
                    RevericIcons.open_in_full_rounded,
                    size: 14,
                    color: colors.textMuted,
                  ),
              ],
            ),
          ),
        ),
      );
    }

    final clampedRatio = (aspectRatio ?? (16 / 10)).clamp(1.15, 2.0);
    return Material(
      color: colors.surfaceDim,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 220),
          child: AspectRatio(
            aspectRatio: clampedRatio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                AssetLibraryThumbnail(asset: asset, fit: BoxFit.cover),
                if (isVideo)
                  Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.accent.withValues(alpha: 0.72),
                        shape: BoxShape.circle,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(RevericSpacing.md),
                        child: RevericIcon(
                          RevericIcons.play_arrow_rounded,
                          size: 20,
                          color: colors.onAccent,
                        ),
                      ),
                    ),
                  ),
                if (onTap != null)
                  Positioned(
                    top: RevericSpacing.sm,
                    right: RevericSpacing.sm,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.surface.withValues(alpha: 0.86),
                        borderRadius: BorderRadius.circular(
                          RevericRadius.medium,
                        ),
                        border: Border.all(color: colors.borderSubtle),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(RevericSpacing.xxs + 1),
                        child: RevericIcon(
                          RevericIcons.open_in_full_rounded,
                          size: 12,
                          color: colors.textPrimary,
                        ),
                      ),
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

class _EmptyMediaStage extends StatelessWidget {
  const _EmptyMediaStage({
    required this.icon,
    required this.label,
    required this.tone,
    required this.onTap,
  });

  final String icon;
  final String label;
  final WorkPreviewBadgeTone tone;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final toneColor = _toneColor(colors, tone);
    return Material(
      color: colors.surfaceContainer,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 68,
          padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: colors.borderSubtle)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              RevericIcon(icon, size: 18, color: toneColor),
              const SizedBox(width: RevericSpacing.sm),
              RevericBadge(label: label, color: toneColor),
            ],
          ),
        ),
      ),
    );
  }
}

class _CollapsibleTextBox extends HookWidget {
  const _CollapsibleTextBox({
    required this.label,
    required this.text,
    required this.collapsedLines,
  });

  final String? label;
  final String text;
  final int collapsedLines;

  @override
  Widget build(BuildContext context) {
    final expanded = useState(false);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final canCollapse =
        text.length > _collapsibleThreshold ||
        '\n'.allMatches(text).length >= collapsedLines;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(RevericRadius.large),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          RevericSpacing.md,
          RevericSpacing.sm,
          RevericSpacing.sm,
          RevericSpacing.sm,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (label != null && label!.trim().isNotEmpty)
                  Expanded(
                    child: Text(
                      label!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: typo.uiTinySemibold.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                  )
                else
                  const Spacer(),
                _CompactCopyButton(text: text),
                if (canCollapse) ...[
                  const SizedBox(width: RevericSpacing.xxs),
                  InkWell(
                    borderRadius: BorderRadius.circular(RevericRadius.medium),
                    onTap: () => expanded.value = !expanded.value,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: RevericSpacing.xs,
                        vertical: 2,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            context.t(
                              expanded.value
                                  ? LocaleKeys.commonCollapse
                                  : LocaleKeys.commonExpand,
                            ),
                            style: typo.uiTiny.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                          const SizedBox(width: 2),
                          RevericIcon(
                            expanded.value
                                ? RevericIcons.expand_less_rounded
                                : RevericIcons.expand_more_rounded,
                            size: 12,
                            color: colors.textMuted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: RevericSpacing.xxs),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: canCollapse ? () => expanded.value = !expanded.value : null,
              child: AnimatedSize(
                duration: _expandDuration,
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.only(right: RevericSpacing.xs),
                  child: Text(
                    text,
                    maxLines: expanded.value ? null : collapsedLines,
                    overflow: expanded.value ? null : TextOverflow.ellipsis,
                    style: typo.uiSmall.copyWith(
                      color: colors.textSecondary,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactCopyButton extends HookWidget {
  const _CompactCopyButton({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final copied = useState(false);
    final timerRef = useRef<Timer?>(null);
    useEffect(
      () => () {
        timerRef.value?.cancel();
      },
      const [],
    );

    final colors = RevericTheme.colorsOf(context);
    final tooltip = context.t(
      copied.value ? LocaleKeys.commonCopied : LocaleKeys.commonCopy,
    );
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        onTap: () {
          unawaited(Clipboard.setData(ClipboardData(text: text)));
          copied.value = true;
          timerRef.value?.cancel();
          timerRef.value = Timer(_copiedDuration, () {
            if (context.mounted) {
              copied.value = false;
            }
          });
        },
        child: Padding(
          padding: const EdgeInsets.all(RevericSpacing.xxs),
          child: RevericIcon(
            copied.value ? RevericIcons.check : RevericIcons.copy,
            size: 13,
            color: copied.value ? colors.success : colors.textMuted,
          ),
        ),
      ),
    );
  }
}

class _CardActionFooter extends StatelessWidget {
  const _CardActionFooter({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final String icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.borderSubtle)),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: RevericSpacing.lg,
              vertical: RevericSpacing.sm + 1,
            ),
            child: Row(
              children: [
                RevericIcon(icon, size: 14, color: colors.textSecondary),
                const SizedBox(width: RevericSpacing.xs),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typo.uiSmallSemibold.copyWith(
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                RevericIcon(
                  RevericIcons.chevron_right,
                  size: 14,
                  color: colors.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CompactTagWrap extends StatelessWidget {
  const _CompactTagWrap({required this.tags});

  final List<String> tags;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final visible = tags.take(_maxVisibleTags).toList();
    final overflow = tags.length - visible.length;
    return Wrap(
      spacing: RevericSpacing.xs,
      runSpacing: RevericSpacing.xs,
      children: [
        for (final tag in visible)
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: RevericSpacing.sm,
              vertical: 2,
            ),
            decoration: BoxDecoration(
              color: colors.surfaceContainer,
              borderRadius: BorderRadius.circular(RevericRadius.medium),
            ),
            child: Text(
              tag,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typo.uiTiny.copyWith(color: colors.textSecondary),
            ),
          ),
        if (overflow > 0)
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: RevericSpacing.sm,
              vertical: 2,
            ),
            decoration: BoxDecoration(
              color: colors.surfaceDim,
              borderRadius: BorderRadius.circular(RevericRadius.medium),
            ),
            child: Text(
              '+$overflow',
              style: typo.uiTinySemibold.copyWith(color: colors.textMuted),
            ),
          ),
      ],
    );
  }
}

class _CharacterAvatar extends StatelessWidget {
  const _CharacterAvatar({required this.name, required this.asset});

  final String name;
  final LibraryAsset? asset;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final radius = BorderRadius.circular(RevericRadius.xl);
    if (asset != null) {
      return ClipRRect(
        borderRadius: radius,
        child: SizedBox.square(
          dimension: 44,
          child: AssetLibraryThumbnail(asset: asset!, fit: BoxFit.cover),
        ),
      );
    }
    final trimmed = name.trim();
    final initial = trimmed.isEmpty
        ? '?'
        : String.fromCharCode(trimmed.runes.first).toUpperCase();
    final tone =
        RevericColors.avatarTones[trimmed.hashCode.abs() %
            RevericColors.avatarTones.length];
    final bg = Color.lerp(tone, colors.surface, colors.isDark ? 0.65 : 0.82)!;
    final fg = Color.lerp(tone, colors.textPrimary, colors.isDark ? 0.45 : 0.2)!;
    return Container(
      width: 44,
      height: 44,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, borderRadius: radius),
      child: Text(initial, style: typo.uiSemibold.copyWith(color: fg)),
    );
  }
}

class _SkeletonBar extends StatelessWidget {
  const _SkeletonBar({
    required this.width,
    required this.height,
    required this.color,
  });

  final double width;
  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(RevericRadius.small),
      ),
    );
  }
}

String _displayTitle(BuildContext context, String raw) {
  final trimmed = raw.trim();
  return trimmed.isEmpty ? context.t(LocaleKeys.commonUntitled) : trimmed;
}

Color _toneColor(RevericColors colors, WorkPreviewBadgeTone tone) =>
    switch (tone) {
      WorkPreviewBadgeTone.accent => colors.accentAmber,
      WorkPreviewBadgeTone.success => colors.success,
      WorkPreviewBadgeTone.warning => colors.warningText,
      WorkPreviewBadgeTone.error => colors.error,
      WorkPreviewBadgeTone.neutral => colors.textMuted,
    };
