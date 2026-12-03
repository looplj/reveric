// 职责: 在单个桌面弹窗或移动底部弹层内直接展示全部交流群的二维码、群号、复制、加群链接与分享入口。
// 关联文件:
//   lib/mobile/widgets/sheet.dart
//   lib/shared/widgets/community_links.dart
//   lib/shared/providers/community_group_providers.dart
//   lib/shared/services/community_group_service.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
//   .agents/rules/i18n.md

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../mobile/widgets/sheet.dart';
import '../app_config.dart';
import '../components/dialog_feedback.dart';
import '../components/reveric_button.dart';
import '../components/reveric_dialog.dart';
import '../components/reveric_icon_button.dart';
import '../components/reveric_placeholder.dart';
import '../localization/app_localization.dart';
import '../localization/locale_keys.dart';
import '../logger/app_logger.dart';
import '../providers/community_group_providers.dart';
import '../services/community_group_service.dart';
import '../theme/theme.dart';
import 'community_links.dart';

final _log = AppLogger.forModule('CommunityGroupsUi');

const double _multiGroupDialogWidth = 640;
const double _twoColumnBreakpoint = 480;
const double _groupBadgeSize = 36;
const double _groupBadgeIconSize = 18;
const double _qrPreviewSize = 180;
const double _qrLoadingSpinnerSize = 22;
const double _statusSpinnerSize = 14;
const double _statusIconSize = 16;

enum CommunityGroupFilter { qq, wechat }

bool _isMobilePlatform(BuildContext context) {
  return switch (Theme.of(context).platform) {
    TargetPlatform.android || TargetPlatform.iOS => true,
    _ => false,
  };
}

Future<void> showCommunityGroups(
  BuildContext context, {
  CommunityGroupFilter? filter,
}) {
  if (_isMobilePlatform(context)) {
    final theme = RevericTheme.of(context);
    return showMobileSheet<void>(
      context: context,
      builder: (_) => RevericTheme(
        data: theme,
        child: DialogFeedback.scope(
          builder: (_) => _CommunityGroupSurface(mobile: true, filter: filter),
        ),
      ),
    );
  }
  return showRevericDialog<void>(
    context: context,
    builder: (_) => DialogFeedback.scope(
      builder: (_) => _CommunityGroupSurface(mobile: false, filter: filter),
    ),
  );
}

class _CommunityGroupSurface extends ConsumerWidget {
  const _CommunityGroupSurface({required this.mobile, this.filter});

  final bool mobile;
  final CommunityGroupFilter? filter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final remote = ref.watch(communityGroupsProvider);
    final hasLiveData =
        remote is AsyncData<List<CommunityGroup>> && !remote.isLoading;
    final groups = hasLiveData
        ? [
            for (final group in remote.value)
              if (_matchesFilter(group) &&
                  (group is! WechatCommunityGroup ||
                      !ref.watch(
                        communityInviteExpiredProvider(group.expiresAt),
                      )))
                group,
          ]
        : filter == CommunityGroupFilter.wechat
        ? const <CommunityGroup>[]
        : [
            QqCommunityGroup(
              context.t(LocaleKeys.settingsCommunityLocalQq),
              revericQqGroupNumber,
              Uri.parse(revericQqGroupJoinUrl),
            ),
          ];

    final title = context.t(switch (filter) {
      CommunityGroupFilter.qq => LocaleKeys.settingsCommunityQq,
      CommunityGroupFilter.wechat => LocaleKeys.settingsCommunityWechat,
      null => LocaleKeys.settingsCommunityJoin,
    });
    final refreshLabel = context.t(
      remote.hasError ? LocaleKeys.commonRetry : LocaleKeys.commonRefresh,
    );
    final VoidCallback? onRefresh = remote.isLoading
        ? null
        : () => ref.invalidate(communityGroupsProvider);

    final (badgeIcon, badgeBg, badgeFg) = switch (filter) {
      CommunityGroupFilter.qq => (
        RevericIcons.qq_logo,
        colors.selected,
        colors.accent,
      ),
      CommunityGroupFilter.wechat => (
        RevericIcons.wechat,
        colors.additionBg,
        colors.additionBorder,
      ),
      null => (RevericIcons.group, colors.selected, colors.accent),
    };

    final leadingBadge = ExcludeSemantics(
      child: Container(
        padding: const EdgeInsets.all(RevericSizes.iconButtonPadding),
        decoration: BoxDecoration(
          color: badgeBg,
          borderRadius: BorderRadius.circular(RevericRadius.large),
        ),
        child: RevericIcon(
          badgeIcon,
          size: RevericSizes.iconButtonIconSize,
          color: badgeFg,
        ),
      ),
    );

    if (mobile) {
      return DialogFeedback.surface(
        builder: (feedbackContext) => MobileSheetScaffold(
          header: MobileSheetHeader.closable(
            title: title,
            leading: leadingBadge,
            actions: [
              RevericButton.text(
                label: refreshLabel,
                icon: RevericIcons.arrows_clockwise,
                size: RevericButtonSize.compact,
                onPressed: onRefresh,
              ),
            ],
            onClose: () => Navigator.of(feedbackContext).pop(),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(RevericSpacing.lg),
            child: _CommunityGroupBody(
              remote: remote,
              groups: groups,
              filter: filter,
            ),
          ),
        ),
      );
    }

    return RevericDialog(
      title: title,
      leading: leadingBadge,
      width: groups.length > 1
          ? _multiGroupDialogWidth
          : RevericSizes.dialogWidth,
      content: DialogFeedback.surface(
        builder: (_) =>
            _CommunityGroupBody(remote: remote, groups: groups, filter: filter),
      ),
      actions: [
        RevericButton.text(
          label: refreshLabel,
          icon: RevericIcons.arrows_clockwise,
          onPressed: onRefresh,
        ),
        RevericButton.secondary(
          label: context.t(LocaleKeys.commonClose),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  bool _matchesFilter(CommunityGroup group) {
    return switch (filter) {
      null => true,
      CommunityGroupFilter.qq => group is QqCommunityGroup,
      CommunityGroupFilter.wechat => group is WechatCommunityGroup,
    };
  }
}

class _CommunityGroupBody extends StatelessWidget {
  const _CommunityGroupBody({
    required this.remote,
    required this.groups,
    this.filter,
  });

  final AsyncValue<List<CommunityGroup>> remote;
  final List<CommunityGroup> groups;
  final CommunityGroupFilter? filter;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final wechatOnly = filter == CommunityGroupFilter.wechat;

    if (wechatOnly && groups.isEmpty) {
      if (remote.isLoading) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: RevericSpacing.x4l),
          child: Center(
            child: SizedBox.square(
              dimension: _qrLoadingSpinnerSize,
              child: CircularProgressIndicator(
                strokeWidth: RevericSizes.buttonProgressStroke,
                color: colors.accent,
              ),
            ),
          ),
        );
      }
      if (remote.hasError) {
        return Center(
          child: RevericPlaceholder.error(
            title: context.t(LocaleKeys.settingsCommunityQrFailed),
            compact: true,
          ),
        );
      }
      return Center(
        child: RevericPlaceholder.empty(
          icon: RevericIcons.wechat,
          title: context.t(LocaleKeys.settingsCommunityEmpty),
          compact: true,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (remote.isLoading) ...[
          _StatusBanner.loading(
            message: context.t(LocaleKeys.settingsCommunityLoading),
          ),
          const SizedBox(height: RevericSpacing.lg),
        ] else if (remote.hasError) ...[
          _StatusBanner.warning(
            message: context.t(LocaleKeys.settingsCommunityLocal),
          ),
          const SizedBox(height: RevericSpacing.lg),
        ],
        if (groups.isEmpty)
          Center(
            child: RevericPlaceholder.empty(
              icon: filter == CommunityGroupFilter.qq
                  ? RevericIcons.qq_logo
                  : RevericIcons.group,
              title: context.t(LocaleKeys.settingsCommunityEmpty),
              compact: true,
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final twoColumns =
                  groups.length > 1 &&
                  constraints.maxWidth >= _twoColumnBreakpoint;
              if (!twoColumns) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (index, group) in groups.indexed) ...[
                      if (index > 0) const SizedBox(height: RevericSpacing.lg),
                      _CommunityGroupCard(group: group),
                    ],
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < groups.length; i += 2) ...[
                    if (i > 0) const SizedBox(height: RevericSpacing.lg),
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: _CommunityGroupCard(
                              group: groups[i],
                              expandToFill: true,
                            ),
                          ),
                          const SizedBox(width: RevericSpacing.lg),
                          Expanded(
                            child: i + 1 < groups.length
                                ? _CommunityGroupCard(
                                    group: groups[i + 1],
                                    expandToFill: true,
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
      ],
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner.loading({required this.message}) : _isWarning = false;

  const _StatusBanner.warning({required this.message}) : _isWarning = true;

  final String message;
  final bool _isWarning;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.lg,
        vertical: RevericSpacing.md,
      ),
      decoration: BoxDecoration(
        color: _isWarning ? colors.warningBg : colors.surfaceDim,
        borderRadius: BorderRadius.circular(RevericRadius.large),
      ),
      child: Row(
        children: [
          if (_isWarning)
            RevericIcon(
              RevericIcons.warning_circle,
              size: _statusIconSize,
              color: colors.warningText,
            )
          else
            SizedBox.square(
              dimension: _statusSpinnerSize,
              child: CircularProgressIndicator(
                strokeWidth: RevericSizes.buttonProgressStroke,
                color: colors.accent,
              ),
            ),
          const SizedBox(width: RevericSpacing.md),
          Expanded(
            child: Text(
              message,
              style: typo.uiSmall.copyWith(
                color: _isWarning ? colors.textPrimary : colors.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CommunityGroupCard extends ConsumerWidget {
  const _CommunityGroupCard({required this.group, this.expandToFill = false});

  final CommunityGroup group;
  final bool expandToFill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final isAndroid = Theme.of(context).platform == TargetPlatform.android;
    final group = this.group;
    final isQq = group is QqCommunityGroup;
    final imageUrl = group.imageUrl;
    final expired =
        group is WechatCommunityGroup &&
        ref.watch(communityInviteExpiredProvider(group.expiresAt));
    final qrProvider = imageUrl == null
        ? null
        : communityQrImageProvider(imageUrl);
    final qrAsync = qrProvider == null || expired
        ? null
        : ref.watch(qrProvider);
    final qrBytes = qrAsync?.asData?.value;
    final qrError = qrAsync?.hasError ?? false;

    final scanHintKey = switch ((group, isAndroid)) {
      (QqCommunityGroup(), true) => LocaleKeys.settingsCommunityQqQrAndroid,
      (QqCommunityGroup(), false) => LocaleKeys.settingsCommunityQqQrScan,
      (WechatCommunityGroup(), true) => LocaleKeys.settingsCommunityQrAndroid,
      (WechatCommunityGroup(), false) => LocaleKeys.settingsCommunityQrScan,
    };

    return Container(
      padding: const EdgeInsets.all(RevericSpacing.x2l),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(RevericRadius.x2l),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              _PlatformBadge(
                icon: isQq ? RevericIcons.qq_logo : RevericIcons.wechat,
                background: isQq ? colors.selected : colors.additionBg,
                foreground: isQq ? colors.accent : colors.additionBorder,
              ),
              const SizedBox(width: RevericSpacing.md),
              Expanded(
                child: Text(
                  group.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                ),
              ),
            ],
          ),
          if (imageUrl != null) ...[
            const SizedBox(height: RevericSpacing.lg),
            Center(
              child: _InlineQrStage(
                expired: expired,
                hasError: qrError,
                bytes: qrBytes,
                onRetry: qrProvider == null
                    ? null
                    : () => ref.invalidate(qrProvider),
              ),
            ),
            if (!expired && !qrError && qrBytes != null) ...[
              const SizedBox(height: RevericSpacing.md),
              Text(
                context.t(scanHintKey),
                textAlign: TextAlign.center,
                style: typo.uiSmall.copyWith(
                  color: colors.textMuted,
                  height: typo.bodySmall.height,
                ),
              ),
            ],
          ],
          if (group is QqCommunityGroup) ...[
            if (expandToFill) const Spacer(),
            const SizedBox(height: RevericSpacing.lg),
            Container(
              padding: const EdgeInsets.fromLTRB(
                RevericSpacing.lg,
                RevericSpacing.xxs,
                RevericSpacing.xxs,
                RevericSpacing.xxs,
              ),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(RevericRadius.large),
                border: Border.all(color: colors.borderSubtle),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      group.number,
                      style: typo.mono.copyWith(
                        fontSize: typo.ui.fontSize,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  RevericIconButton(
                    icon: RevericIcons.copy,
                    tooltip: context.t(LocaleKeys.commonCopy),
                    onPressed: () => copyQqGroupNumber(context, group.number),
                  ),
                ],
              ),
            ),
            const SizedBox(height: RevericSpacing.sm),
            if (isAndroid && qrBytes != null && imageUrl != null)
              Row(
                children: [
                  Expanded(
                    child: RevericButton.secondary(
                      label: context.t(LocaleKeys.settingsCommunityShareQr),
                      icon: RevericIcons.share_outlined,
                      size: RevericButtonSize.compact,
                      onPressed: () => _shareQr(context, imageUrl, qrBytes),
                    ),
                  ),
                  const SizedBox(width: RevericSpacing.sm),
                  Expanded(
                    child: RevericButton.primary(
                      label: context.t(LocaleKeys.settingsCommunityOpenQq),
                      icon: RevericIcons.arrow_square_out,
                      size: RevericButtonSize.compact,
                      onPressed: () => openQqGroup(context, group.joinUrl),
                    ),
                  ),
                ],
              )
            else if (isAndroid)
              RevericButton.primary(
                label: context.t(LocaleKeys.settingsCommunityOpenQq),
                icon: RevericIcons.arrow_square_out,
                size: RevericButtonSize.compact,
                onPressed: () => openQqGroup(context, group.joinUrl),
              )
            else
              RevericButton.secondary(
                label: context.t(LocaleKeys.settingsCommunityOpenQq),
                icon: RevericIcons.arrow_square_out,
                size: RevericButtonSize.compact,
                onPressed: () => openQqGroup(context, group.joinUrl),
              ),
          ] else if (isAndroid && qrBytes != null && imageUrl != null) ...[
            if (expandToFill) const Spacer(),
            const SizedBox(height: RevericSpacing.lg),
            RevericButton.primary(
              label: context.t(LocaleKeys.settingsCommunityShareQr),
              icon: RevericIcons.share_outlined,
              size: RevericButtonSize.compact,
              onPressed: () => _shareQr(context, imageUrl, qrBytes),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _shareQr(
    BuildContext context,
    Uri imageUrl,
    Uint8List bytes,
  ) async {
    final group = this.group;
    if (group is WechatCommunityGroup && group.isExpired) {
      _showError(context, LocaleKeys.settingsCommunityQrExpired);
      return;
    }
    try {
      final filename = imageUrl.pathSegments.last;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(bytes, mimeType: 'image/png')],
          fileNameOverrides: [filename],
        ),
      );
    } catch (error, stack) {
      _log.error('QR image share failed', error: error, stackTrace: stack);
      if (context.mounted) {
        _showError(context, LocaleKeys.settingsCommunityShareFailed);
      }
    }
  }

  void _showError(BuildContext context, String key) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: DialogToast(
          variant: DialogToastVariant.error,
          child: Text(context.t(key)),
        ),
      ),
    );
  }
}

class _InlineQrStage extends StatelessWidget {
  const _InlineQrStage({
    required this.expired,
    required this.hasError,
    required this.bytes,
    this.onRetry,
  });

  final bool expired;
  final bool hasError;
  final Uint8List? bytes;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    if (expired) {
      return SizedBox.square(
        dimension: _qrPreviewSize,
        child: Center(
          child: RevericPlaceholder.error(
            title: context.t(LocaleKeys.settingsCommunityQrExpired),
            compact: true,
          ),
        ),
      );
    }
    if (hasError) {
      return Container(
        width: _qrPreviewSize,
        height: _qrPreviewSize,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(RevericRadius.xl),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: RevericPlaceholder.error(
          title: context.t(LocaleKeys.settingsCommunityQrFailed),
          compact: true,
          action: onRetry == null
              ? null
              : RevericButton.secondary(
                  label: context.t(LocaleKeys.commonRetry),
                  icon: RevericIcons.arrows_clockwise,
                  size: RevericButtonSize.compact,
                  onPressed: onRetry,
                ),
        ),
      );
    }
    if (bytes == null) {
      return Container(
        width: _qrPreviewSize,
        height: _qrPreviewSize,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(RevericRadius.xl),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: SizedBox.square(
          dimension: _qrLoadingSpinnerSize,
          child: CircularProgressIndicator(
            strokeWidth: RevericSizes.buttonProgressStroke,
            color: colors.accent,
          ),
        ),
      );
    }
    return Container(
      width: _qrPreviewSize,
      height: _qrPreviewSize,
      padding: const EdgeInsets.all(RevericSpacing.xs),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(RevericRadius.xl),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(RevericRadius.large),
        child: Image.memory(
          bytes!,
          semanticLabel: context.t(LocaleKeys.settingsCommunityViewQr),
          fit: BoxFit.contain,
          errorBuilder: (_, error, stack) {
            _log.error(
              'QR image decode failed',
              error: error,
              stackTrace: stack,
            );
            return RevericPlaceholder.error(
              title: context.t(LocaleKeys.settingsCommunityQrFailed),
              compact: true,
            );
          },
        ),
      ),
    );
  }
}

class _PlatformBadge extends StatelessWidget {
  const _PlatformBadge({
    required this.icon,
    required this.background,
    required this.foreground,
  });

  final String icon;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Container(
        width: _groupBadgeSize,
        height: _groupBadgeSize,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(RevericRadius.large),
        ),
        child: RevericIcon(icon, size: _groupBadgeIconSize, color: foreground),
      ),
    );
  }
}
