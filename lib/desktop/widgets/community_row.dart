// 职责: 在桌面首页侧栏底部直接展开 QQ 群、微信群和 GitHub 仓库入口。
// 关联文件:
//   lib/shared/widgets/community_group_dialog.dart
//   lib/shared/widgets/community_links.dart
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

class CommunityRow extends StatelessWidget {
  const CommunityRow({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: RevericButton.secondary(
            label: context.t(LocaleKeys.settingsCommunityQq),
            onPressed: () =>
                showCommunityGroups(context, filter: CommunityGroupFilter.qq),
            icon: RevericIcons.qq_logo,
            labelMaxLines: 1,
            size: RevericButtonSize.compact,
          ),
        ),
        const SizedBox(width: RevericSpacing.xs),
        Expanded(
          child: RevericButton.secondary(
            label: context.t(LocaleKeys.settingsCommunityWechat),
            onPressed: () => showCommunityGroups(
              context,
              filter: CommunityGroupFilter.wechat,
            ),
            icon: RevericIcons.wechat,
            labelMaxLines: 1,
            size: RevericButtonSize.compact,
          ),
        ),
        const SizedBox(width: RevericSpacing.xxs),
        RevericIconButton(
          icon: RevericIcons.github_logo,
          tooltip: context.t(LocaleKeys.settingsAboutGithubRepository),
          onPressed: () => openGitHubRepo(context),
        ),
      ],
    );
  }
}
