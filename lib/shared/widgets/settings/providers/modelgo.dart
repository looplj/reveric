// 职责: 展示 ModelGo 的多模态模型能力、专属优惠与赞助渠道入口。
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

const _modelgoDocsUrl =
    'https://modelgo.ai/zh/docs/quickstart/overview/?utm_source=reveric&utm_medium=sponsorship&utm_content=readme&campaign_id=reveric&ad_group_id=readme';

const modelgoShowcase = ProviderShowcase(
  card: _buildCard,
  listTagline: _listTagline,
);

Widget _buildCard(BuildContext context) => const _ModelGoCard();

String _listTagline(BuildContext context) =>
    context.t(LocaleKeys.providerModelgoListTagline);

class _ModelGoCard extends StatelessWidget {
  const _ModelGoCard();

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
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 420;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      context.t(LocaleKeys.providerModelgoCategory),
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
                context.t(LocaleKeys.providerModelgoTitle),
                style: typo.heading2.copyWith(color: colors.textPrimary),
              ),
              const SizedBox(height: RevericSpacing.sm),
              Text(
                context.t(LocaleKeys.providerModelgoSummary),
                style: typo.uiSmall.copyWith(color: colors.textSecondary),
              ),
              divider,
              _OfferHighlight(
                wide: wide,
                title: context.t(LocaleKeys.providerModelgoBonusTitle),
                badge: context.t(LocaleKeys.providerModelgoBonusBadge),
                description: context.t(LocaleKeys.providerModelgoBonusDetail),
                prefix: context.t(LocaleKeys.providerModelgoBonusPrefix),
                value: context.t(LocaleKeys.providerModelgoBonusValue),
              ),
              const SizedBox(height: RevericSpacing.x3l),
              _OfferHighlight(
                wide: wide,
                title: 'GPT · Claude · Gemini · DeepSeek',
                badge: context.t(LocaleKeys.providerModelgoChatDiscountBadge),
                description: context.t(
                  LocaleKeys.providerModelgoChatDiscountDetail,
                ),
                value: context.t(LocaleKeys.providerModelgoChatDiscountValue),
                unit: context.t(LocaleKeys.providerModelgoDiscountUnit),
              ),
              const SizedBox(height: RevericSpacing.x3l),
              _OfferHighlight(
                wide: wide,
                title: 'Seedance',
                badge: context.t(LocaleKeys.providerModelgoSeedanceBadge),
                description: context.t(
                  LocaleKeys.providerModelgoSeedanceDetail,
                ),
                value: context.t(
                  LocaleKeys.providerModelgoSeedanceDiscountValue,
                ),
                unit: context.t(LocaleKeys.providerModelgoDiscountUnit),
              ),
              divider,
              _pair(
                wide: wide,
                first: _Capability(
                  icon: RevericIcons.image,
                  title: context.t(LocaleKeys.providerModelgoImageModels),
                  models: 'GPT Image · Gemini Image · Seedream · MiniMax',
                ),
                second: _Capability(
                  icon: RevericIcons.microphone,
                  title: context.t(LocaleKeys.providerModelgoMediaModels),
                  models: 'HappyWan · Wan 3.0 · MAGI-2 · MiniMax Speech',
                ),
              ),
              divider,
              Wrap(
                spacing: RevericSpacing.lg,
                runSpacing: RevericSpacing.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  RevericButton.primary(
                    label: context.t(LocaleKeys.providerModelgoLink),
                    icon: RevericIcons.arrow_square_out,
                    onPressed: () => openProviderChannelUrl(
                      context,
                      providerChannelUrls['modelgo']!,
                      providerType: 'modelgo',
                    ),
                  ),
                  RevericButton.text(
                    label: context.t(LocaleKeys.providerModelgoDocsLink),
                    onPressed: () => openProviderChannelUrl(
                      context,
                      _modelgoDocsUrl,
                      providerType: 'modelgo',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: RevericSpacing.lg),
              Text(
                context.t(LocaleKeys.providerModelgoNote),
                style: typo.uiTiny.copyWith(color: colors.textMuted),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 宽屏左右并排，窄屏上下堆叠。
  Widget _pair({
    required bool wide,
    required Widget first,
    required Widget second,
  }) {
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          first,
          const SizedBox(height: RevericSpacing.x3l),
          second,
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: first),
        const SizedBox(width: RevericSpacing.x4l),
        Expanded(child: second),
      ],
    );
  }
}

class _OfferHighlight extends StatelessWidget {
  const _OfferHighlight({
    required this.wide,
    required this.title,
    required this.badge,
    required this.description,
    required this.value,
    this.prefix,
    this.unit,
  });

  final bool wide;
  final String title;
  final String badge;
  final String description;
  final String value;
  final String? prefix;
  final String? unit;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: RevericSpacing.sm,
          runSpacing: RevericSpacing.xxs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              title,
              style: typo.uiSemibold.copyWith(color: colors.textPrimary),
            ),
            RevericBadge(label: badge, color: colors.success),
          ],
        ),
        const SizedBox(height: RevericSpacing.xxs),
        Text(
          description,
          style: typo.uiTiny.copyWith(color: colors.textSecondary),
        ),
      ],
    );
    final figure = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        if (prefix != null) ...[
          Text(prefix!, style: typo.uiTiny.copyWith(color: colors.textMuted)),
          const SizedBox(width: RevericSpacing.xs),
        ],
        Text(value, style: typo.heading2.copyWith(color: colors.textPrimary)),
        if (unit != null) ...[
          const SizedBox(width: RevericSpacing.xs),
          Text(unit!, style: typo.uiTiny.copyWith(color: colors.textMuted)),
        ],
      ],
    );
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          details,
          const SizedBox(height: RevericSpacing.sm),
          figure,
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: details),
        const SizedBox(width: RevericSpacing.x3l),
        figure,
      ],
    );
  }
}

class _Capability extends StatelessWidget {
  const _Capability({
    required this.icon,
    required this.title,
    required this.models,
  });

  final String icon;
  final String title;
  final String models;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RevericIcon(icon, size: 18, color: colors.textSecondary),
        const SizedBox(width: RevericSpacing.lg),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: typo.uiSmallSemibold.copyWith(color: colors.textPrimary),
              ),
              const SizedBox(height: RevericSpacing.xxs),
              Text(
                models,
                style: typo.uiTiny.copyWith(color: colors.textSecondary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
