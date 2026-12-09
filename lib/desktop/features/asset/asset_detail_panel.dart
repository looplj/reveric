// 职责: 展示资产库当前选中媒体资产的详情元数据与管理操作面板。
// 关联文件:
//   lib/desktop/features/asset/asset_library_view.dart
//   lib/desktop/features/asset/asset_library_card.dart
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
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_badge.dart';
import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/database/app_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/production/asset_content.dart';
import '../../../shared/models/production/builtin_voices.dart';
import '../../../shared/services/production/library_service.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/app_background.dart';
import 'asset_library_card.dart';

class AssetDetailPanel extends ConsumerWidget {
  const AssetDetailPanel({
    super.key,
    required this.library,
    required this.asset,
    required this.sourceLabel,
    required this.busy,
    required this.onClose,
    required this.onPreview,
    this.onToggleLibrary,
    required this.onToggleFavorite,
    required this.onExport,
    this.onDelete,
    this.onShareGlobal,
    this.onOpenWork,
    this.onAddToCanvas,
  });

  final MediaLibraryService library;
  final AssetRow asset;
  final String sourceLabel;
  final bool busy;
  final VoidCallback onClose;
  final VoidCallback onPreview;
  final VoidCallback? onToggleLibrary;
  final VoidCallback onToggleFavorite;
  final VoidCallback onExport;
  final VoidCallback? onDelete;
  final VoidCallback? onShareGlobal;
  final VoidCallback? onOpenWork;
  final VoidCallback? onAddToCanvas;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final backgroundActive = ref.watch(appBackgroundActiveProvider);
    final typo = RevericTheme.typographyOf(context);
    final content = asset.content;
    final dimensions = switch (content) {
      ImageAssetContent(:final width?, :final height?) => '$width × $height',
      VideoAssetContent(:final width?, :final height?) => '$width × $height',
      _ => null,
    };
    final duration = formatAssetDuration(assetDurationMs(asset));
    final size = formatAssetBytes(
      content is MediaAssetContent ? content.bytes : null,
    );
    final generation = content is MediaAssetContent ? content.generation : null;
    final prompt = generation?.prompt?.trim();
    final model = generation?.model?.trim();
    final typeLabel = switch (asset.type) {
      'video' => context.t(LocaleKeys.mediaVideos),
      'audio' => context.t(LocaleKeys.mediaAudio),
      _ => context.t(LocaleKeys.mediaImages),
    };
    final created = _formatDateTime(asset.createdAt);

    return Container(
      width: RevericSizes.assetLibraryDetailWidth,
      decoration: BoxDecoration(
        // 右侧详情栏属于布局壳，启用全局背景时透出背景。
        color: appChromeBackgroundColor(
          colors,
          backgroundActive,
          colors.surfaceContainer,
        ),
        border: Border(left: BorderSide(color: colors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              RevericSpacing.lg,
              RevericSpacing.md,
              RevericSpacing.sm,
              RevericSpacing.md,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    switch (builtinVoiceByAssetId(asset.id)) {
                      final voice? => context.t(voice.nameKey),
                      null =>
                        asset.name.isEmpty
                            ? context.t(LocaleKeys.commonUntitled)
                            : asset.name,
                    },
                    style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                RevericIconButton(
                  icon: RevericIcons.close,
                  tooltip: context.t(LocaleKeys.commonClose),
                  onPressed: onClose,
                ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: colors.borderSubtle),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(RevericSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GestureDetector(
                    onTap: onPreview,
                    child: AspectRatio(
                      aspectRatio: 16 / 10,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(
                          RevericRadius.medium,
                        ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            // 详情预览完整显示画面，竖图和竖屏视频不被裁切。
                            ColoredBox(
                              color: colors.surfaceDim,
                              child: AssetLibraryThumbnail(
                                library: library,
                                asset: asset,
                                fit: BoxFit.contain,
                              ),
                            ),
                            if (asset.type != 'image')
                              Center(
                                child: Container(
                                  padding: const EdgeInsets.all(
                                    RevericSpacing.sm,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.surface.withValues(
                                      alpha: 0.88,
                                    ),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: colors.borderSubtle,
                                    ),
                                  ),
                                  child: RevericIcon(
                                    RevericIcons.play_arrow,
                                    size: 18,
                                    color: colors.textPrimary,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: RevericSpacing.md),
                  Wrap(
                    spacing: RevericSpacing.xs,
                    runSpacing: RevericSpacing.xs,
                    children: [
                      RevericBadge(
                        label: typeLabel,
                        color: colors.textSecondary,
                      ),
                      if (asset.inLibrary)
                        RevericBadge(
                          label: context.t(
                            LocaleKeys.assetLibraryFilterInLibrary,
                          ),
                          color: colors.accent,
                        ),
                      if (asset.favorite)
                        RevericBadge(
                          label: context.t(
                            LocaleKeys.assetLibraryFilterFavorites,
                          ),
                          color: colors.warningText,
                        ),
                    ],
                  ),
                  const SizedBox(height: RevericSpacing.lg),
                  if (onAddToCanvas != null) ...[
                    RevericButton.primary(
                      label: context.t(LocaleKeys.assetLibraryAddToCanvas),
                      icon: RevericIcons.add,
                      size: RevericButtonSize.compact,
                      onPressed: busy ? null : onAddToCanvas,
                    ),
                    const SizedBox(height: RevericSpacing.sm),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: RevericButton.secondary(
                          label: context.t(LocaleKeys.commonPreview),
                          icon: RevericIcons.visibility_outlined,
                          size: RevericButtonSize.compact,
                          onPressed: onPreview,
                        ),
                      ),
                      const SizedBox(width: RevericSpacing.sm),
                      Expanded(
                        child: RevericButton.secondary(
                          label: context.t(LocaleKeys.commonExport),
                          icon: RevericIcons.download_simple,
                          size: RevericButtonSize.compact,
                          onPressed: busy ? null : onExport,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: RevericSpacing.sm),
                  Row(
                    children: [
                      if (onToggleLibrary != null) ...[
                        Expanded(
                          child: RevericButton.secondary(
                            label: context.t(
                              asset.inLibrary
                                  ? LocaleKeys.productionRemoveFromLibrary
                                  : LocaleKeys.productionAddToLibrary,
                            ),
                            icon: RevericIcons.bookmark_outline,
                            size: RevericButtonSize.compact,
                            onPressed: onToggleLibrary,
                          ),
                        ),
                        const SizedBox(width: RevericSpacing.sm),
                      ],
                      Expanded(
                        child: RevericButton.secondary(
                          label: context.t(
                            asset.favorite
                                ? LocaleKeys.assetLibraryFavoriteRemove
                                : LocaleKeys.assetLibraryFavoriteAdd,
                          ),
                          icon: RevericIcons.star,
                          size: RevericButtonSize.compact,
                          onPressed: onToggleFavorite,
                        ),
                      ),
                    ],
                  ),
                  if (onShareGlobal != null) ...[
                    const SizedBox(height: RevericSpacing.sm),
                    RevericButton.secondary(
                      label: context.t(LocaleKeys.assetLibraryShareGlobal),
                      icon: RevericIcons.share_outlined,
                      size: RevericButtonSize.compact,
                      onPressed: busy ? null : onShareGlobal,
                    ),
                  ],
                  if (onOpenWork != null) ...[
                    const SizedBox(height: RevericSpacing.sm),
                    RevericButton.text(
                      label: context.t(LocaleKeys.assetLibraryOpenWork),
                      icon: RevericIcons.arrow_square_out,
                      size: RevericButtonSize.compact,
                      onPressed: busy ? null : onOpenWork,
                    ),
                  ],
                  const SizedBox(height: RevericSpacing.lg),
                  Divider(height: 1, thickness: 1, color: colors.borderSubtle),
                  const SizedBox(height: RevericSpacing.md),
                  _MetaRow(
                    label: context.t(LocaleKeys.assetLibraryFieldSource),
                    value: sourceLabel,
                  ),
                  _MetaRow(
                    label: context.t(LocaleKeys.assetLibraryFieldType),
                    value: typeLabel,
                  ),
                  if (dimensions != null)
                    _MetaRow(
                      label: context.t(LocaleKeys.assetLibraryFieldDimensions),
                      value: dimensions,
                    ),
                  if (duration != null)
                    _MetaRow(
                      label: context.t(LocaleKeys.assetLibraryFieldDuration),
                      value: duration,
                    ),
                  if (size != null)
                    _MetaRow(
                      label: context.t(LocaleKeys.assetLibraryFieldSize),
                      value: size,
                    ),
                  if (model != null && model.isNotEmpty)
                    _MetaRow(
                      label: context.t(LocaleKeys.assetLibraryFieldModel),
                      value: model,
                    ),
                  _MetaRow(
                    label: context.t(LocaleKeys.assetLibraryFieldCreated),
                    value: created,
                  ),
                  if (prompt != null && prompt.isNotEmpty) ...[
                    const SizedBox(height: RevericSpacing.md),
                    Text(
                      context.t(LocaleKeys.assetLibraryFieldPrompt),
                      style: typo.uiTinySemibold.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                    const SizedBox(height: RevericSpacing.xs),
                    Container(
                      padding: const EdgeInsets.all(RevericSpacing.sm),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(
                          RevericRadius.medium,
                        ),
                        border: Border.all(color: colors.borderSubtle),
                      ),
                      child: SelectableText(
                        prompt,
                        style: typo.uiSmall.copyWith(
                          color: colors.textSecondary,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                  if (onDelete != null) ...[
                    const SizedBox(height: RevericSpacing.xl),
                    RevericButton.danger(
                      label: context.t(LocaleKeys.commonDelete),
                      icon: RevericIcons.delete_outline,
                      size: RevericButtonSize.compact,
                      onPressed: busy ? null : onDelete,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatDateTime(DateTime dt) {
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d $hh:$mm';
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: RevericSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: typo.uiTiny.copyWith(color: colors.textMuted),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: typo.uiSmall.copyWith(color: colors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}
