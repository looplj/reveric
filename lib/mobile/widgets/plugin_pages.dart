// 职责: 移动端插件页面入口 — 首页中的插件分区按钮。
// 关联文件:
//   lib/shared/widgets/plugin_view/navigation.dart
//   lib/shared/widgets/plugin_view/page.dart
//   lib/mobile/pages/home_page.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
import 'package:material_ui/material_ui.dart';
import '../../shared/components/reveric_button.dart';
import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';
import '../../shared/theme/theme.dart';
import '../../shared/widgets/plugin_view/navigation.dart';
import '../../shared/widgets/plugin_view/page.dart';

/// 首页中的插件分区：自带与上方分区的间距，标题与「最近作品」对齐，入口横向换行排列。
class MobilePluginPageShelf extends StatelessWidget {
  const MobilePluginPageShelf({super.key});

  @override
  Widget build(BuildContext context) {
    return PluginPageNavigation(
      builder: (context, views, badgeOf) {
        final colors = RevericTheme.colorsOf(context);
        final typo = RevericTheme.typographyOf(context);
        return Padding(
          padding: const EdgeInsets.only(top: RevericSpacing.x4l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.t(LocaleKeys.settingsPlugins),
                style: typo.uiSemibold.copyWith(color: colors.textSecondary),
              ),
              const SizedBox(height: RevericSpacing.md),
              Wrap(
                spacing: RevericSpacing.sm,
                runSpacing: RevericSpacing.sm,
                children: [
                  for (final view in views)
                    Builder(
                      builder: (context) {
                        final badge = badgeOf(view);
                        final button = RevericButton.secondary(
                          label: view.title.resolve(
                            Localizations.localeOf(context),
                          ),
                          icon: pluginPageIcon,
                          onPressed: () => openPluginPage(context, view),
                        );
                        if (badge == null) {
                          return button;
                        }
                        return Stack(
                          clipBehavior: Clip.none,
                          children: [
                            button,
                            Positioned(
                              top: -RevericSpacing.xxs,
                              right: -RevericSpacing.xxs,
                              child: PluginPageBadgeIndicator(
                                badge: badge,
                                mobile: true,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
