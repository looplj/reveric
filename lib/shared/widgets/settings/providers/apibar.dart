// 职责: 展示 APIBar 的统一网关卖点、代表模型价格与官方价对比、接入步骤和渠道入口。
// 关联文件:
//   lib/shared/widgets/settings/providers/registry.dart
//   lib/shared/widgets/settings/provider_overview.dart
//   lib/shared/models/provider_brand.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/provider.json
//   assets/translations/zh-CN/provider.json
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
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

// 参考单价（元），以 APIBar 官网为准。DeepSeek 为闲时输入价；
// Seedance 为 720P 按条计费，官方价按 30 秒成片估算。
const _deepseekPrice = '¥0.40';
const _deepseekOfficialPrice = '¥1.00';
const _imagePrice = '¥0.04';
const _videoPrice = '¥6.50';
const _videoOfficialPrice = '¥45.30';

const apiBarShowcase = ProviderShowcase(
  card: _buildCard,
  listTagline: _listTagline,
);

Widget _buildCard(BuildContext context) => const _ApiBarCard();

String _listTagline(BuildContext context) =>
    context.t(LocaleKeys.providerApiBarListTagline);

class _ApiBarCard extends StatelessWidget {
  const _ApiBarCard();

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
    void open(String url) =>
        openProviderChannelUrl(context, url, providerType: 'apibar');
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
                      context.t(LocaleKeys.providerApiBarCategory),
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
                context.t(LocaleKeys.providerApiBarTitle),
                style: typo.heading2.copyWith(color: colors.textPrimary),
              ),
              const SizedBox(height: RevericSpacing.sm),
              Text(
                context.t(LocaleKeys.providerApiBarSummary),
                style: typo.uiSmall.copyWith(color: colors.textSecondary),
              ),
              divider,
              _ModelPrice(
                wide: wide,
                name: 'DeepSeek V4.1 Flash',
                badge: context.t(LocaleKeys.providerApiBarDeepseekDiscount),
                description: context.t(LocaleKeys.providerApiBarDeepseekDetail),
                price: _deepseekPrice,
                officialPrice: _deepseekOfficialPrice,
                unit: context.t(LocaleKeys.providerApiBarTokensUnit),
              ),
              const SizedBox(height: RevericSpacing.x3l),
              _ModelPrice(
                wide: wide,
                name: 'GPT Image 2.6 Flare',
                description: context.t(LocaleKeys.providerApiBarImageDetail),
                price: _imagePrice,
                unit: context.t(LocaleKeys.providerApiBarImageUnit),
              ),
              const SizedBox(height: RevericSpacing.x3l),
              _ModelPrice(
                wide: wide,
                name: 'Seedance 2.6',
                badge: context.t(LocaleKeys.providerApiBarVideoDiscount),
                description: context.t(LocaleKeys.providerApiBarVideoDetail),
                price: _videoPrice,
                officialPrice: _videoOfficialPrice,
                unit: context.t(LocaleKeys.providerApiBarVideoUnit),
              ),
              divider,
              _pair(
                wide: wide,
                first: _Capability(
                  icon: RevericIcons.pencil_simple,
                  title: context.t(LocaleKeys.providerApiBarChatModels),
                  models: 'DeepSeek · GLM · Kimi · GPT · Gemini',
                ),
                second: _Capability(
                  icon: RevericIcons.film_slate,
                  title: context.t(LocaleKeys.providerApiBarMediaModels),
                  models: 'Seedance · HappyWan · Kling · Seedream',
                ),
              ),
              divider,
              Text(
                context.t(LocaleKeys.providerApiBarSetup),
                style: typo.uiSmall.copyWith(color: colors.textSecondary),
              ),
              const SizedBox(height: RevericSpacing.lg),
              Wrap(
                spacing: RevericSpacing.lg,
                runSpacing: RevericSpacing.sm,
                children: [
                  RevericButton.primary(
                    label: context.t(LocaleKeys.providerApiBarLink),
                    icon: RevericIcons.arrow_square_out,
                    onPressed: () => open(providerChannelUrls['apibar']!),
                  ),
                  RevericButton.secondary(
                    label: context.t(LocaleKeys.providerApiBarPricingLink),
                    onPressed: () => open('$apiBarOrigin/models/'),
                  ),
                ],
              ),
              const SizedBox(height: RevericSpacing.lg),
              Text(
                context.t(LocaleKeys.providerApiBarPricingNote),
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

class _ModelPrice extends StatelessWidget {
  const _ModelPrice({
    required this.wide,
    required this.name,
    required this.description,
    required this.price,
    required this.unit,
    this.officialPrice,
    this.badge,
  });

  final bool wide;
  final String name;
  final String description;
  final String price;
  final String unit;
  final String? officialPrice;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final badge = this.badge;
    final officialPrice = this.officialPrice;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                name,
                style: typo.uiSemibold.copyWith(color: colors.textPrimary),
              ),
            ),
            if (badge != null) ...[
              const SizedBox(width: RevericSpacing.sm),
              RevericBadge(label: badge, color: colors.success),
            ],
          ],
        ),
        const SizedBox(height: RevericSpacing.xxs),
        Text(
          description,
          style: typo.uiTiny.copyWith(color: colors.textSecondary),
        ),
      ],
    );
    final muted = typo.uiTiny.copyWith(color: colors.textMuted);
    final figure = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(price, style: typo.heading2.copyWith(color: colors.textPrimary)),
        if (officialPrice != null) ...[
          const SizedBox(width: RevericSpacing.xs),
          Text(
            officialPrice,
            style: muted.copyWith(
              decoration: TextDecoration.lineThrough,
              decorationColor: colors.textMuted,
            ),
          ),
        ],
        const SizedBox(width: RevericSpacing.xs),
        Flexible(child: Text(unit, style: muted)),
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
