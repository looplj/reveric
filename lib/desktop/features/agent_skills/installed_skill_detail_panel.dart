// 职责: 已安装技能详情 — 展示 official/marketplace 安装快照，并提供
//   「编辑」入口（编辑即脱离来源，转为本地技能）。
// 关联文件:
//   lib/desktop/features/agent_skills/setup_panel.dart
//   lib/desktop/features/agent_skills/skill_detail_body.dart
//   lib/shared/models/novel_agent_skill.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/agent_skill.json
//   assets/translations/zh-CN/agent_skill.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
//   .agents/rules/i18n.md
//   .agents/rules/code-style.md
import 'package:material_ui/material_ui.dart';

import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/novel_agent_skill.dart';
import '../../../shared/theme/theme.dart';
import '../../widgets/desktop_window_frame.dart';
import 'skill_detail_body.dart';

/// 已安装技能只读详情面板。
class InstalledSkillDetailPanel extends StatelessWidget {
  const InstalledSkillDetailPanel({
    super.key,
    required this.skill,
    required this.onBack,
    this.onEdit,
    this.headerTrailingInset = 0,
    this.headerGestureExclusionKey,
  });

  final NovelAgentSkillModel skill;
  final double headerTrailingInset;
  final GlobalKey? headerGestureExclusionKey;
  final VoidCallback onBack;

  /// 开始编辑。调用方负责先把技能转成本地快照再进编辑面板。
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final meta = _sourceMeta(skill.sourceKind);

    return Container(
      color: colors.canvas,
      child: Column(
        children: [
          Container(
            key: headerGestureExclusionKey,
            height: DesktopWindowFrame.titleBarHeight,
            color: colors.surfaceContainer,
            padding: EdgeInsets.only(
              left: RevericSpacing.x2l,
              right: RevericSpacing.x2l + headerTrailingInset,
            ),
            child: Row(
              children: [
                Tooltip(
                  message: MaterialLocalizations.of(context).backButtonTooltip,
                  child: InkWell(
                    onTap: onBack,
                    borderRadius: BorderRadius.circular(RevericRadius.small),
                    hoverColor: colors.hover,
                    child: Padding(
                      padding: const EdgeInsets.all(RevericSpacing.xs),
                      child: RevericIcon(
                        RevericIcons.chevron_left,
                        size: 18,
                        color: colors.accent,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: RevericSpacing.sm),
                Expanded(
                  child: Row(
                    children: [
                      Text(
                        context.t(meta.labelKey),
                        style: typo.ui.copyWith(color: colors.textMuted),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: RevericSpacing.xs,
                        ),
                        child: RevericIcon(
                          RevericIcons.chevron_right,
                          size: 14,
                          color: colors.textSubtle,
                        ),
                      ),
                      Flexible(
                        child: Text(
                          skill.name,
                          overflow: TextOverflow.ellipsis,
                          style: typo.uiMedium.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (onEdit != null)
                  FilledButton(
                    onPressed: onEdit,
                    child: Text(context.t(LocaleKeys.commonEdit)),
                  ),
              ],
            ),
          ),
          Divider(height: RevericSizes.dividerThickness, color: colors.border),
          Expanded(
            child: SkillDetailBody.installed(skill, badgeIcon: meta.icon),
          ),
        ],
      ),
    );
  }
}

({String icon, String labelKey}) _sourceMeta(AgentSkillSourceKind kind) {
  return switch (kind) {
    AgentSkillSourceKind.official => (
      icon: RevericIcons.seal_check,
      labelKey: LocaleKeys.agentSkillSourceOfficial,
    ),
    AgentSkillSourceKind.marketplace => (
      icon: RevericIcons.storefront,
      labelKey: LocaleKeys.agentSkillSourceMarketplace,
    ),
    AgentSkillSourceKind.novelLocal => (
      icon: RevericIcons.edit_note_outlined,
      labelKey: LocaleKeys.agentSkillSourceNovelLocal,
    ),
  };
}
