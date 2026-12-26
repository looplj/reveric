// 职责: 在桌面首页侧栏底部展示社区图标和赞赏按钮。
// 关联文件:
//   lib/shared/widgets/community_group_dialog.dart
//   lib/shared/widgets/community_links.dart
//   lib/shared/widgets/sponsor_qr_dialog.dart
//   lib/desktop/pages/home.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/icons.md

import 'package:material_ui/material_ui.dart';

import '../../shared/components/reveric_button.dart';
import '../../shared/components/reveric_icon_button.dart';
import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';
import '../../shared/theme/theme.dart';
import '../../shared/widgets/community_group_dialog.dart';
import '../../shared/widgets/community_links.dart';
import '../../shared/widgets/sponsor_qr_dialog.dart';

class CommunityRow extends StatelessWidget {
  const CommunityRow({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        RevericIconButton(
          icon: RevericIcons.qq_logo,
          tooltip: context.t(LocaleKeys.settingsCommunityQq),
          onPressed: () =>
              showCommunityGroups(context, filter: CommunityGroupFilter.qq),
        ),
        RevericIconButton(
          icon: RevericIcons.wechat,
          tooltip: context.t(LocaleKeys.settingsCommunityWechat),
          onPressed: () => showCommunityGroups(
            context,
            filter: CommunityGroupFilter.wechat,
          ),
        ),
        RevericIconButton(
          icon: RevericIcons.github_logo,
          tooltip: context.t(LocaleKeys.settingsAboutGithubRepository),
          onPressed: () => openGitHubRepo(context),
        ),
        Flexible(
          child: Tooltip(
            message: context.t(LocaleKeys.settingsAboutSupportAuthor),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.warningText.withValues(
                  alpha: colors.isDark ? 0.12 : 0.08,
                ),
                borderRadius: BorderRadius.circular(RevericRadius.button),
                border: Border.all(
                  color: colors.warningText.withValues(
                    alpha: colors.isDark ? 0.30 : 0.24,
                  ),
                ),
              ),
              child: RevericButton.text(
                icon: RevericIcons.coffee_outlined,
                label: context.t(LocaleKeys.settingsSponsorSidebarAction),
                labelMaxLines: 1,
                size: RevericButtonSize.compact,
                onPressed: () => showSponsorQrDialog(context),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
