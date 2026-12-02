// 职责: 展示 noonoo.ai 的模型能力、接入说明与赞助渠道入口。
// 关联文件:
//   lib/shared/widgets/settings/providers/registry.dart
//   lib/shared/widgets/settings/provider_overview.dart
//   lib/shared/models/provider_brand.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/provider.json
//   assets/translations/zh-CN/provider.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md

import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_badge.dart';
import '../../../components/reveric_button.dart';
import '../../../components/reveric_surfaces.dart';
import '../../../localization/app_localization.dart';
import '../../../localization/locale_keys.dart';
import '../../../models/provider_brand.dart';
import '../../../theme/theme.dart';
import '../provider_overview.dart';
import 'registry.dart';

const noonooShowcase = ProviderShowcase(
  card: _buildCard,
  listTagline: _listTagline,
);

Widget _buildCard(BuildContext context) => const _NoonooCard();

String _listTagline(BuildContext context) =>
    context.t(LocaleKeys.providerNoonooListTagline);

class _NoonooCard extends StatelessWidget {
  const _NoonooCard();

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final divider = Padding(
      padding: const EdgeInsets.symmetric(vertical: RevericSpacing.x3l),
      child: Divider(
        height: RevericSizes.dividerThickness,
        color: colors.borderSubtle,
      ),
    );
    return RevericElevatedCard(
      fallback: colors.surface,
      padding: const EdgeInsets.all(RevericSpacing.x4l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.t(LocaleKeys.providerNoonooCategory),
                  style: typo.uiTiny.copyWith(color: colors.textMuted),
                ),
              ),
              RevericBadge(
                label: context.t(LocaleKeys.providerSponsoredBadge),
                color: colors.textMuted,
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.lg),
          Text(
            context.t(LocaleKeys.providerNoonooTitle),
            style: typo.heading2.copyWith(color: colors.textPrimary),
          ),
          const SizedBox(height: RevericSpacing.sm),
          Text(
            context.t(LocaleKeys.providerNoonooSummary),
            style: typo.uiSmall.copyWith(color: colors.textSecondary),
          ),
          divider,
          Text(
            'Claude · GPT · Gemini',
            style: typo.uiSemibold.copyWith(color: colors.textPrimary),
          ),
          const SizedBox(height: RevericSpacing.sm),
          Text(
            context.t(LocaleKeys.providerNoonooModels),
            style: typo.uiSmall.copyWith(color: colors.textSecondary),
          ),
          divider,
          Text(
            context.t(LocaleKeys.providerNoonooSetupTitle),
            style: typo.uiSemibold.copyWith(color: colors.textPrimary),
          ),
          const SizedBox(height: RevericSpacing.sm),
          Text(
            context.t(LocaleKeys.providerNoonooSetup),
            style: typo.uiSmall.copyWith(color: colors.textSecondary),
          ),
          const SizedBox(height: RevericSpacing.x3l),
          Wrap(
            spacing: RevericSpacing.lg,
            runSpacing: RevericSpacing.sm,
            children: [
              RevericButton.primary(
                label: context.t(LocaleKeys.providerNoonooLink),
                icon: RevericIcons.arrow_square_out,
                onPressed: () => openProviderChannelUrl(
                  context,
                  providerChannelUrls['noonoo']!,
                  providerType: 'noonoo',
                ),
              ),
              RevericButton.secondary(
                label: context.t(LocaleKeys.providerNoonooPricingLink),
                onPressed: () => openProviderChannelUrl(
                  context,
                  'https://noonoo.ai/?aff=Y3u6#pricing',
                  providerType: 'noonoo',
                ),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.lg),
          Text(
            context.t(LocaleKeys.providerNoonooNote),
            style: typo.uiTiny.copyWith(color: colors.textMuted),
          ),
        ],
      ),
    );
  }
}
