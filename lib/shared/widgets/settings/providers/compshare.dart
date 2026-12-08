// 职责: 展示优云智算 MiniMax H3 及多模态媒体服务的介绍卡片、价格要点和渠道入口。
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

// 768P 最低参考单价（元/秒），以优云智算官网为准。
const _hdPrice = '0.08';

const compshareShowcase = ProviderShowcase(
  card: _buildCard,
  listTagline: _listTagline,
);

Widget _buildCard(BuildContext context) => const _CompShareCard();

String _listTagline(BuildContext context) =>
    context.t(LocaleKeys.providerCompshareListTagline);

class _CompShareCard extends StatelessWidget {
  const _CompShareCard();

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
          final wide = constraints.maxWidth >= 380;
          // 按钮与说明并排需要更宽的空间，单独判断。
          final footerWide = constraints.maxWidth >= 520;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      context.t(LocaleKeys.providerCompshareCategory),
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
              Text.rich(
                TextSpan(
                  text: 'MiniMax',
                  children: [
                    TextSpan(
                      text: ' H3',
                      style: typo.uiSmallSemibold.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
                style: typo.uiSmallSemibold.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: RevericSpacing.xs),
              Text(
                context.t(LocaleKeys.providerCompshareTagline),
                style: typo.heading2.copyWith(color: colors.textPrimary),
              ),
              const SizedBox(height: RevericSpacing.sm),
              Text(
                context.t(LocaleKeys.providerCompshareSummary),
                style: typo.uiSmall.copyWith(color: colors.textSecondary),
              ),
              divider,
              _pair(
                wide: wide,
                divided: false,
                first: _Feature(
                  icon: RevericIcons.image,
                  title: context.t(LocaleKeys.providerCompshareMediaTitle),
                  description: 'Qwen-Image · MiniMax-H3-Image · IndexTTS 2.5',
                ),
                second: _Feature(
                  icon: RevericIcons.film_slate,
                  title: context.t(LocaleKeys.providerCompshareVideoTitle),
                  description: context.t(
                    LocaleKeys.providerCompshareVideoDescription,
                  ),
                ),
              ),
              divider,
              _pair(
                wide: wide,
                first: _Metric(
                  heading: 'MiniMax H3',
                  label: context.t(LocaleKeys.providerCompshareUpscaleLabel),
                  value: '4K',
                  unit: context.t(LocaleKeys.providerCompshareUpscaleUnit),
                ),
                second: _Metric(
                  heading: '480P – 4K',
                  label: context.t(LocaleKeys.providerCompshareMaxDuration),
                  value: '30',
                  unit: context.t(LocaleKeys.providerCompshareSeconds),
                ),
              ),
              divider,
              Flex(
                direction: footerWide ? Axis.horizontal : Axis.vertical,
                crossAxisAlignment: footerWide
                    ? CrossAxisAlignment.center
                    : CrossAxisAlignment.stretch,
                children: [
                  _flexible(
                    wide: footerWide,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: RevericSpacing.lg,
                          runSpacing: RevericSpacing.xxs,
                          children: [
                            for (final label in [
                              context.t(LocaleKeys.providerCompshareApi),
                              context.t(
                                LocaleKeys.providerCompshareConcurrency,
                              ),
                              context.t(LocaleKeys.providerCompshareInvoicing),
                            ])
                              Text(
                                label,
                                style: typo.uiSmallSemibold.copyWith(
                                  color: colors.textPrimary,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: RevericSpacing.sm),
                        Wrap(
                          spacing: RevericSpacing.xs,
                          runSpacing: RevericSpacing.xxs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '768P',
                              style: typo.uiTinySemibold.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                            Text(
                              context.t(LocaleKeys.providerCompshareHd),
                              style: typo.uiTiny.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                            Text(
                              _hdPrice,
                              style: typo.uiSmallSemibold.copyWith(
                                color: colors.textPrimary,
                              ),
                            ),
                            Text(
                              context.t(LocaleKeys.providerCompsharePriceUnit),
                              style: typo.uiTiny.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: RevericSpacing.xs),
                        Text(
                          context.t(LocaleKeys.providerCompsharePromo),
                          style: typo.uiTiny.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(
                    width: RevericSpacing.x4l,
                    height: RevericSpacing.lg,
                  ),
                  RevericButton.primary(
                    label: context.t(LocaleKeys.providerCompshareLink),
                    icon: RevericIcons.arrow_square_out,
                    onPressed: () => openProviderChannelUrl(
                      context,
                      providerChannelUrls['compshare']!,
                      providerType: 'compshare',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: RevericSpacing.x3l),
              Text(
                context.t(LocaleKeys.providerCompsharePricingNote),
                style: typo.uiTiny.copyWith(color: colors.textMuted),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 宽屏左右并排（可选竖分隔线），窄屏上下堆叠。
  Widget _pair({
    required bool wide,
    required Widget first,
    required Widget second,
    bool divided = true,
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
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: first),
          if (divided)
            Builder(
              builder: (context) => VerticalDivider(
                width: RevericSpacing.x6l,
                thickness: RevericSizes.dividerThickness,
                color: RevericTheme.colorsOf(context).borderSubtle,
              ),
            )
          else
            const SizedBox(width: RevericSpacing.x4l),
          Expanded(child: second),
        ],
      ),
    );
  }

  Widget _flexible({required bool wide, required Widget child}) =>
      wide ? Expanded(child: child) : child;
}

class _Figure extends StatelessWidget {
  const _Figure({required this.value, required this.unit});
  final String value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(value, style: typo.display.copyWith(color: colors.textPrimary)),
        const SizedBox(width: RevericSpacing.xs),
        Flexible(
          child: Text(
            unit,
            style: typo.uiSmall.copyWith(color: colors.textSecondary),
          ),
        ),
      ],
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.heading,
    required this.label,
    required this.value,
    required this.unit,
  });
  final String heading;
  final String label;
  final String value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              heading,
              style: typo.uiSmallSemibold.copyWith(color: colors.textPrimary),
            ),
            const SizedBox(width: RevericSpacing.sm),
            Flexible(
              child: Text(
                label,
                style: typo.uiTiny.copyWith(color: colors.textMuted),
              ),
            ),
          ],
        ),
        const SizedBox(height: RevericSpacing.sm),
        _Figure(value: value, unit: unit),
      ],
    );
  }
}

class _Feature extends StatelessWidget {
  const _Feature({
    required this.icon,
    required this.title,
    required this.description,
  });
  final String icon;
  final String title;
  final String description;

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
                description,
                style: typo.uiTiny.copyWith(color: colors.textSecondary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
