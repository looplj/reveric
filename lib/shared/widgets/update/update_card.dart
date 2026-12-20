// 职责: 展示新版本更新卡片、分类双语更新明细以及下载与安装状态操作栏。
// 关联文件:
//   lib/shared/widgets/settings/about_settings_section.dart
//   lib/shared/services/update/models.dart
//   lib/shared/services/update/release_changelogs.dart
//   lib/shared/components/reveric_badge.dart
//   lib/shared/components/reveric_button.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/hooks.md
//   .agents/rules/icons.md
//   .agents/rules/i18n.md
import 'dart:io';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_badge.dart';
import '../../components/reveric_button.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../services/update.dart';
import '../../theme/theme.dart';

/// 设置 → 关于页的新版本更新卡片，桌面与移动端共用。
class UpdateAvailableCard extends HookWidget {
  const UpdateAvailableCard({
    super.key,
    required this.info,
    required this.downloadState,
    required this.compact,
    required this.onDownload,
    required this.onCancelDownload,
    required this.onApplyAndRestart,
    required this.onClearDownload,
    required this.checkButton,
    required this.formatError,
  });

  final UpdateInfo info;
  final UpdateProgress downloadState;
  final bool compact;
  final VoidCallback onDownload;
  final VoidCallback onCancelDownload;
  final VoidCallback onApplyAndRestart;
  final VoidCallback onClearDownload;
  final Widget checkButton;
  final String Function(BuildContext context, String error) formatError;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final locale = Localizations.localeOf(context);
    final expanded = useState(false);
    final notesOpenDuringDownload = useState(false);

    final changelog = info.changelog;
    final hasChangelogItems = changelog != null && changelog.hasItems;
    final horizontalPadding = compact ? RevericSpacing.xl : RevericSpacing.x2l;
    final isDownloading =
        downloadState.state == UpdateDownloadState.downloading;

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(RevericRadius.card),
        border: Border.all(color: revericCardBorder(colors)),
        boxShadow: revericCardShadows(colors),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              compact ? RevericSpacing.xl : RevericSpacing.x2l,
              horizontalPadding,
              RevericSpacing.lg,
            ),
            child: _buildHeader(
              context,
              colors,
              typo,
              hasChangelogItems ? changelog.totalCount : 0,
            ),
          ),
          if (hasChangelogItems) ...[
            Divider(
              height: RevericSizes.dividerThickness,
              thickness: RevericSizes.dividerThickness,
              indent: horizontalPadding,
              endIndent: horizontalPadding,
              color: colors.borderSubtle,
            ),
            if (isDownloading)
              _buildDownloadingNotesSection(
                context,
                colors,
                typo,
                locale,
                changelog,
                horizontalPadding,
                notesOpenDuringDownload,
              )
            else
              _buildChangelogSection(
                context,
                colors,
                typo,
                locale,
                changelog,
                horizontalPadding,
                expanded,
              ),
          ],
          _buildFooter(context, colors, typo, horizontalPadding),
        ],
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
    int changesCount,
  ) {
    final metaParts = <String>[
      if (info.fileSize != null) _formatFileSize(info.fileSize!),
      if (changesCount > 0)
        context.t(
          LocaleKeys.settingsAboutUpdateChangesCount,
          namedArgs: {'count': '$changesCount'},
        ),
    ];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: compact ? 34 : 36,
          height: compact ? 34 : 36,
          decoration: BoxDecoration(
            color: colors.accentAmber.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(RevericRadius.xl),
          ),
          alignment: Alignment.center,
          child: RevericIcon(
            RevericIcons.system_update_outlined,
            size: 18,
            color: colors.accentAmber,
          ),
        ),
        const SizedBox(width: RevericSpacing.lg),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: RevericSpacing.sm,
                runSpacing: RevericSpacing.xxs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'v${info.version}',
                    style: (compact ? typo.uiSemibold : typo.heading2).copyWith(
                      color: colors.textPrimary,
                      fontSize: compact ? 16 : 18,
                    ),
                  ),
                  RevericBadge(
                    label: context.t(LocaleKeys.settingsAboutUpdateNewBadge),
                    color: colors.accentAmber,
                  ),
                ],
              ),
              if (metaParts.isNotEmpty) ...[
                const SizedBox(height: RevericSpacing.xxs),
                Text(
                  metaParts.join(' · '),
                  style: typo.uiSmall.copyWith(color: colors.textMuted),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDownloadingNotesSection(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
    Locale locale,
    ReleaseChangelog changelog,
    double horizontalPadding,
    ValueNotifier<bool> open,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () {
              open.value = !open.value;
            },
            hoverColor: colors.hover,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: horizontalPadding,
                vertical: RevericSpacing.md,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      context.t(
                        LocaleKeys.settingsAboutUpdateChangelogViewCount,
                        namedArgs: {'count': '${changelog.totalCount}'},
                      ),
                      style: typo.uiSmall.copyWith(
                        color: colors.textSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  RevericIcon(
                    open.value
                        ? RevericIcons.expand_less_rounded
                        : RevericIcons.expand_more,
                    size: 16,
                    color: colors.textMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (open.value)
          Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              0,
              horizontalPadding,
              RevericSpacing.lg,
            ),
            child: _ChangelogGroups(
              changelog: changelog,
              locale: locale,
              compact: compact,
              maxItems: null,
            ),
          ),
      ],
    );
  }

  Widget _buildChangelogSection(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
    Locale locale,
    ReleaseChangelog changelog,
    double horizontalPadding,
    ValueNotifier<bool> expanded,
  ) {
    final collapsedLimit = compact ? 3 : 4;
    final hasOverflow = changelog.totalCount > collapsedLimit;
    final remaining = changelog.totalCount - collapsedLimit;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        RevericSpacing.xl,
        horizontalPadding,
        RevericSpacing.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ChangelogGroups(
            changelog: changelog,
            locale: locale,
            compact: compact,
            maxItems: expanded.value ? null : collapsedLimit,
          ),
          if (hasOverflow) ...[
            const SizedBox(height: RevericSpacing.md),
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () {
                  expanded.value = !expanded.value;
                },
                borderRadius: BorderRadius.circular(RevericRadius.medium),
                hoverColor: colors.hover,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: RevericSpacing.xs,
                    vertical: RevericSpacing.xxs,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        expanded.value
                            ? context.t(
                                LocaleKeys.settingsAboutUpdateChangelogCollapse,
                              )
                            : context.t(
                                LocaleKeys.settingsAboutUpdateChangelogExpand,
                                namedArgs: {'count': '$remaining'},
                              ),
                        style: typo.uiSmall.copyWith(
                          color: colors.textMuted,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(width: RevericSpacing.xxs),
                      RevericIcon(
                        expanded.value
                            ? RevericIcons.expand_less_rounded
                            : RevericIcons.expand_more,
                        size: 14,
                        color: colors.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFooter(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
    double horizontalPadding,
  ) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: horizontalPadding,
        vertical: RevericSpacing.lg,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border(top: BorderSide(color: colors.borderSubtle)),
      ),
      child: _buildFooterContent(context, colors, typo),
    );
  }

  Widget _buildFooterContent(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
  ) {
    if (downloadState.state == UpdateDownloadState.downloading) {
      final percent = downloadState.progress != null
          ? (downloadState.progress! * 100).clamp(0, 100).toInt()
          : 0;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(RevericRadius.capsule),
                  child: LinearProgressIndicator(
                    minHeight: 5,
                    value: downloadState.progress,
                    backgroundColor: colors.border,
                    valueColor: AlwaysStoppedAnimation(colors.accentAmber),
                  ),
                ),
              ),
              const SizedBox(width: RevericSpacing.md),
              Text(
                '$percent%',
                style: typo.uiSmallSemibold.copyWith(color: colors.textPrimary),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.sm),
          Row(
            children: [
              Expanded(
                child: Text(
                  context.t(LocaleKeys.settingsAboutDownloadingProgress),
                  style: typo.uiSmall.copyWith(color: colors.textMuted),
                ),
              ),
              RevericButton.text(
                size: RevericButtonSize.compact,
                label: context.t(LocaleKeys.commonCancel),
                onPressed: onCancelDownload,
              ),
            ],
          ),
        ],
      );
    }

    final verifying = downloadState.state == UpdateDownloadState.verifying;
    if (verifying || downloadState.state == UpdateDownloadState.applying) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: colors.accentAmber,
            ),
          ),
          const SizedBox(width: RevericSpacing.sm),
          Text(
            context.t(
              verifying
                  ? LocaleKeys.settingsAboutVerifyingUpdate
                  : LocaleKeys.settingsAboutApplyingUpdate,
            ),
            style: typo.uiSmall.copyWith(color: colors.textMuted),
          ),
        ],
      );
    }

    if (downloadState.state == UpdateDownloadState.downloaded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              RevericIcon(
                RevericIcons.check_circle,
                size: 16,
                color: colors.additionBorder,
              ),
              const SizedBox(width: RevericSpacing.xs),
              Expanded(
                child: Text(
                  context.t(
                    LocaleKeys.settingsAboutUpdateReady,
                    namedArgs: {'version': info.version},
                  ),
                  style: typo.uiSmallSemibold.copyWith(
                    color: colors.additionBorder,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.md),
          Wrap(
            spacing: RevericSpacing.sm,
            runSpacing: RevericSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              RevericButton.primary(
                icon: RevericIcons.system_update_outlined,
                label: context.t(
                  Platform.isAndroid
                      ? LocaleKeys.settingsAboutInstallUpdate
                      : LocaleKeys.settingsAboutRestartToUpdate,
                ),
                onPressed: onApplyAndRestart,
              ),
              RevericButton.text(
                label: context.t(LocaleKeys.commonCancel),
                onPressed: onClearDownload,
              ),
            ],
          ),
        ],
      );
    }

    if (downloadState.error != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: RevericSpacing.lg,
              vertical: RevericSpacing.md,
            ),
            decoration: BoxDecoration(
              color: colors.deletionBg,
              borderRadius: BorderRadius.circular(RevericRadius.large),
            ),
            child: Row(
              children: [
                RevericIcon(
                  RevericIcons.warning_circle,
                  size: 16,
                  color: colors.error,
                ),
                const SizedBox(width: RevericSpacing.sm),
                Expanded(
                  child: Text(
                    formatError(context, downloadState.error!),
                    style: typo.uiSmall.copyWith(color: colors.error),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: RevericSpacing.md),
          Wrap(
            spacing: RevericSpacing.sm,
            runSpacing: RevericSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              RevericButton.primary(
                icon: RevericIcons.download_outlined,
                label: context.t(LocaleKeys.commonRetry),
                onPressed: onDownload,
              ),
              checkButton,
            ],
          ),
        ],
      );
    }

    return Wrap(
      spacing: RevericSpacing.sm,
      runSpacing: RevericSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        RevericButton.primary(
          icon: RevericIcons.download_outlined,
          label: context.t(LocaleKeys.settingsAboutDownloadUpdate),
          onPressed: onDownload,
        ),
        checkButton,
      ],
    );
  }

  String _formatFileSize(int bytes) {
    if (bytes >= 1073741824) {
      return '${(bytes / 1073741824).toStringAsFixed(1)} GB';
    } else if (bytes >= 1048576) {
      return '${(bytes / 1048576).toStringAsFixed(1)} MB';
    } else if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return '$bytes B';
  }
}

class _ChangelogGroups extends StatelessWidget {
  const _ChangelogGroups({
    required this.changelog,
    required this.locale,
    required this.compact,
    required this.maxItems,
  });

  final ReleaseChangelog changelog;
  final Locale locale;
  final bool compact;
  final int? maxItems;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final sections =
        <
          ({
            String labelKey,
            Color badgeColor,
            List<LocalizedChangelogText> items,
          })
        >[
          if (changelog.added.isNotEmpty)
            (
              labelKey: LocaleKeys.settingsAboutUpdateChangelogAdded,
              badgeColor: colors.additionBorder,
              items: changelog.added,
            ),
          if (changelog.improved.isNotEmpty)
            (
              labelKey: LocaleKeys.settingsAboutUpdateChangelogImproved,
              badgeColor: colors.accent,
              items: changelog.improved,
            ),
          if (changelog.fixed.isNotEmpty)
            (
              labelKey: LocaleKeys.settingsAboutUpdateChangelogFixed,
              badgeColor: colors.warningText,
              items: changelog.fixed,
            ),
        ];

    var remaining = maxItems;
    final children = <Widget>[];
    for (final section in sections) {
      if (remaining != null && remaining <= 0) {
        break;
      }
      final visibleItems = remaining == null
          ? section.items
          : section.items.take(remaining).toList();
      if (visibleItems.isEmpty) {
        continue;
      }
      if (remaining != null) {
        remaining -= visibleItems.length;
      }
      if (children.isNotEmpty) {
        children.add(const SizedBox(height: RevericSpacing.lg));
      }
      children.add(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                RevericBadge(
                  label: context.t(section.labelKey),
                  color: section.badgeColor,
                ),
                const SizedBox(width: RevericSpacing.xs),
                Text(
                  '${section.items.length}',
                  style: typo.uiTiny.copyWith(color: colors.textSubtle),
                ),
              ],
            ),
            const SizedBox(height: RevericSpacing.xs),
            for (var i = 0; i < visibleItems.length; i++) ...[
              if (i > 0) const SizedBox(height: RevericSpacing.xs),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.only(
                      top: compact ? 7 : 8,
                      left: 2,
                      right: RevericSpacing.sm,
                    ),
                    child: Container(
                      width: 4,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colors.textSubtle,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      visibleItems[i].resolve(locale),
                      style: (compact ? typo.uiSmall : typo.ui).copyWith(
                        color: colors.textPrimary,
                        height: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }
}
