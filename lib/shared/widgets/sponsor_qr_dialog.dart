// 职责: 在桌面弹窗或移动底部弹层内展示开源支持引导（微信赞赏码与 GitHub Star），Android 上支持分享赞赏码。
// 关联文件:
//   lib/mobile/widgets/sheet.dart
//   lib/shared/widgets/community_links.dart
//   lib/shared/widgets/settings/about_settings_section.dart
//   lib/desktop/widgets/community_row.dart
//   lib/mobile/pages/settings_page.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
//   .agents/rules/i18n.md

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../mobile/widgets/sheet.dart';
import '../components/dialog_feedback.dart';
import '../components/reveric_button.dart';
import '../components/reveric_dialog.dart';
import '../components/reveric_placeholder.dart';
import '../localization/app_localization.dart';
import '../localization/locale_keys.dart';
import '../logger/app_logger.dart';
import '../theme/theme.dart';
import 'community_links.dart';

final _log = AppLogger.forModule('SponsorQrUi');

const String sponsorQrAssetPath = 'assets/images/sponsor-qr.jpg';
const double _qrPreviewSize = 200;

bool _isMobilePlatform(BuildContext context) {
  return switch (Theme.of(context).platform) {
    TargetPlatform.android || TargetPlatform.iOS => true,
    _ => false,
  };
}

/// 展示作者微信赞赏码（桌面端使用弹窗，移动端使用底部弹层）。
Future<void> showSponsorQrDialog(BuildContext context) {
  if (_isMobilePlatform(context)) {
    final theme = RevericTheme.of(context);
    return showMobileSheet<void>(
      context: context,
      builder: (_) => RevericTheme(
        data: theme,
        child: DialogFeedback.scope(
          builder: (_) => const _SponsorQrSurface(mobile: true),
        ),
      ),
    );
  }
  return showRevericDialog<void>(
    context: context,
    builder: (_) => DialogFeedback.scope(
      builder: (_) => const _SponsorQrSurface(mobile: false),
    ),
  );
}

class _SponsorQrSurface extends StatelessWidget {
  const _SponsorQrSurface({required this.mobile});

  final bool mobile;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final title = context.t(LocaleKeys.settingsAboutSupportAuthor);

    final leadingBadge = ExcludeSemantics(
      child: Container(
        padding: const EdgeInsets.all(RevericSizes.iconButtonPadding),
        decoration: BoxDecoration(
          color: colors.warningText.withValues(
            alpha: colors.isDark ? 0.16 : 0.12,
          ),
          borderRadius: BorderRadius.circular(RevericRadius.large),
        ),
        child: RevericIcon(
          RevericIcons.coffee_outlined,
          size: RevericSizes.iconButtonIconSize,
          color: colors.warningText,
        ),
      ),
    );

    if (mobile) {
      return DialogFeedback.surface(
        builder: (feedbackContext) => MobileSheetScaffold(
          header: MobileSheetHeader.closable(
            title: title,
            leading: leadingBadge,
            onClose: () => Navigator.of(feedbackContext).pop(),
          ),
          child: const SingleChildScrollView(
            padding: EdgeInsets.all(RevericSpacing.lg),
            child: _SponsorQrBody(),
          ),
        ),
      );
    }

    return RevericDialog(
      title: title,
      leading: leadingBadge,
      width: RevericSizes.dialogWidth,
      content: DialogFeedback.surface(builder: (_) => const _SponsorQrBody()),
      actions: [
        RevericButton.secondary(
          label: context.t(LocaleKeys.commonClose),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

class _SponsorQrBody extends StatelessWidget {
  const _SponsorQrBody();

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final isAndroid = Theme.of(context).platform == TargetPlatform.android;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          context.t(LocaleKeys.settingsSponsorDialogIntro),
          style: typo.ui.copyWith(
            color: colors.textSecondary,
            height: typo.bodySmall.height,
          ),
        ),
        const SizedBox(height: RevericSpacing.lg),
        Container(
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
              Center(
                child: Container(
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
                    child: Image.asset(
                      sponsorQrAssetPath,
                      semanticLabel: context.t(LocaleKeys.settingsSponsorQrAlt),
                      fit: BoxFit.contain,
                      errorBuilder: (_, error, stack) {
                        _log.error(
                          'Sponsor QR image load failed',
                          error: error,
                          stackTrace: stack,
                        );
                        return RevericPlaceholder.error(
                          title: context.t(
                            LocaleKeys.settingsCommunityQrFailed,
                          ),
                          compact: true,
                        );
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(height: RevericSpacing.md),
              Text(
                context.t(
                  isAndroid
                      ? LocaleKeys.settingsSponsorQrAndroid
                      : LocaleKeys.settingsSponsorQrScan,
                ),
                textAlign: TextAlign.center,
                style: typo.uiSmall.copyWith(
                  color: colors.textMuted,
                  height: typo.bodySmall.height,
                ),
              ),
              if (isAndroid) ...[
                const SizedBox(height: RevericSpacing.lg),
                RevericButton.primary(
                  label: context.t(LocaleKeys.settingsCommunityShareQr),
                  icon: RevericIcons.share_outlined,
                  size: RevericButtonSize.compact,
                  onPressed: () => _shareQr(context),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: RevericSpacing.md),
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: RevericSpacing.lg,
            vertical: RevericSpacing.md,
          ),
          decoration: BoxDecoration(
            color: colors.surfaceContainer,
            borderRadius: BorderRadius.circular(RevericRadius.x2l),
            border: Border.all(color: colors.borderSubtle),
          ),
          child: Row(
            children: [
              RevericIcon(
                RevericIcons.star,
                size: RevericSizes.iconButtonIconSize,
                color: colors.warningText,
              ),
              const SizedBox(width: RevericSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.t(LocaleKeys.settingsSponsorStarTitle),
                      style: typo.uiSemibold.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: RevericSpacing.xxs),
                    Text(
                      context.t(LocaleKeys.settingsSponsorStarSubtitle),
                      style: typo.uiSmall.copyWith(
                        color: colors.textMuted,
                        height: typo.bodySmall.height,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: RevericSpacing.md),
              RevericButton.secondary(
                icon: RevericIcons.github_logo,
                label: context.t(LocaleKeys.settingsSponsorStarAction),
                size: RevericButtonSize.compact,
                onPressed: () => openGitHubRepo(context),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _shareQr(BuildContext context) async {
    try {
      final data = await rootBundle.load(sponsorQrAssetPath);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(bytes, mimeType: 'image/jpeg')],
          fileNameOverrides: ['reveric-sponsor-qr.jpg'],
        ),
      );
    } catch (error, stack) {
      _log.error('Sponsor QR share failed', error: error, stackTrace: stack);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: DialogToast(
              variant: DialogToastVariant.error,
              child: Text(context.t(LocaleKeys.settingsCommunityShareFailed)),
            ),
          ),
        );
      }
    }
  }
}
