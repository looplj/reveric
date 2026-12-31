// 职责: 在首页年末展示报告入口，在用量页提供常驻入口。
// 关联文件:
//   lib/shared/widgets/annual_report/view.dart
//   lib/shared/providers/annual_report_banner.dart
//   lib/shared/widgets/settings/usage_view.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/state-management.md
//   .agents/rules/icons.md
//   .agents/rules/error-handling.md
//   .agents/rules/design-system.md

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_button.dart';
import '../../components/reveric_dialog.dart';
import '../../components/reveric_icon_button.dart';
import '../../components/reveric_surfaces.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../providers/annual_report_banner.dart';
import '../../providers/novel_providers.dart';
import '../../theme/theme.dart';
import 'illustration.dart';
import 'view.dart';

class AnnualReportEntry extends ConsumerWidget {
  const AnnualReportEntry({
    super.key,
    this.seasonal = false,
    this.clock = DateTime.now,
  });
  final bool seasonal;
  final DateTime Function() clock;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = clock();
    if (seasonal && now.month != 12 && now.month != 1) {
      return const SizedBox.shrink();
    }
    final year = now.month == 1 ? now.year - 1 : now.year;
    if (seasonal) {
      final provider = annualReportDismissedProvider(year);
      final dismissed = ref.watch(provider);
      if (dismissed.hasError) {
        return RevericButton.text(
          label: context.t(LocaleKeys.commonRetry),
          onPressed: () => ref.invalidate(provider),
        );
      }
      if (dismissed.asData?.value != false) {
        return const SizedBox.shrink();
      }
    }
    final colors = RevericTheme.colorsOf(context);
    final type = RevericTheme.typographyOf(context);
    return Padding(
      padding: seasonal
          ? const EdgeInsets.only(top: RevericSpacing.x2l)
          : const EdgeInsets.only(bottom: RevericSpacing.x3l),
      child: RevericElevatedInkWell(
        fallback: colors.surface,
        onTap: () => _open(context, year),
        padding: const EdgeInsets.symmetric(
          horizontal: RevericSpacing.lg,
          vertical: RevericSpacing.sm,
        ),
        child: Row(
          children: [
            const SizedBox.square(
              dimension: RevericSizes.touchTargetSize,
              child: AnnualBookArt(),
            ),
            const SizedBox(width: RevericSpacing.lg),
            Expanded(
              child: Text(
                context.t(
                  LocaleKeys.homeAnnualEntry,
                  namedArgs: {'year': '$year'},
                ),
                style: type.uiSemibold.copyWith(color: colors.textPrimary),
              ),
            ),
            RevericIcon(
              RevericIcons.arrow_forward,
              size: RevericSizes.iconButtonIconSize,
              color: colors.textSecondary,
            ),
            if (seasonal) ...[
              const SizedBox(width: RevericSpacing.sm),
              RevericIconButton(
                icon: RevericIcons.close,
                tooltip: context.t(LocaleKeys.commonClose),
                onPressed: () async {
                  try {
                    await dismissAnnualReportBanner(
                      ref.read(appDatabaseProvider),
                      year,
                    );
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(context.t(LocaleKeys.commonSaveFailed)),
                        ),
                      );
                    }
                  }
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _open(BuildContext context, int year) {
    final platform = Theme.of(context).platform;
    final colors = RevericTheme.colorsOf(context);
    final report = AnnualReportView(initialYear: year);
    if (platform == TargetPlatform.android || platform == TargetPlatform.iOS) {
      Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            backgroundColor: colors.canvas,
            body: SafeArea(child: report),
          ),
        ),
      );
      return;
    }
    showRevericDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: colors.canvas,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(RevericRadius.card),
          side: BorderSide(color: revericCardBorder(colors)),
        ),
        constraints: const BoxConstraints.tightFor(
          width: RevericSizes.annualReportWidth,
          height: RevericSizes.annualReportHeight,
        ),
        insetPadding: const EdgeInsets.symmetric(
          horizontal: RevericSpacing.x4l,
          vertical: RevericSizes.touchTargetSize,
        ),
        clipBehavior: Clip.antiAlias,
        child: report,
      ),
    );
  }
}
