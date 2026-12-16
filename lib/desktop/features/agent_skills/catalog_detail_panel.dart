// 职责: 官方技能整页只读详情 — 独立展示页(非本地编辑面板),左列文件列表
//   (SKILL.md 主体 + references)+ 右侧只读预览,含名称/类别/标签/使用条件/描述/
//   指令/参考文档与来源元信息。
// 关联文件:
//   lib/desktop/features/agent_skills/setup_panel.dart
//   lib/desktop/features/agent_skills/skill_detail_body.dart
//   lib/shared/providers/agent_skill_catalog_providers.dart
//   lib/shared/models/official_agent_skill.dart
//   lib/shared/localization/locale_keys.dart
//   lib/shared/theme/theme.dart
//   assets/translations/en/agent_skill.json
//   assets/translations/zh-CN/agent_skill.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
//   .agents/rules/i18n.md
//   .agents/rules/code-style.md
import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/providers/agent_skill_catalog_providers.dart';
import '../../../shared/models/official_agent_skill.dart';
import '../../../shared/theme/theme.dart';
import '../../widgets/desktop_window_frame.dart';
import 'skill_detail_body.dart';

/// 技能目录只读详情目标。
sealed class AgentSkillCatalogDetailTarget {
  const AgentSkillCatalogDetailTarget();
}

/// 官方技能（目录仅含摘要，进入详情后按 listing_id 拉取全文）。
final class OfficialSkillCatalogDetail extends AgentSkillCatalogDetailTarget {
  const OfficialSkillCatalogDetail(this.skill);

  final OfficialAgentSkillSummary skill;
}

/// 官方技能整页只读详情。
class AgentSkillCatalogDetailPanel extends ConsumerWidget {
  const AgentSkillCatalogDetailPanel({
    super.key,
    required this.target,
    required this.onBack,
  });

  final AgentSkillCatalogDetailTarget target;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return switch (target) {
      OfficialSkillCatalogDetail(:final skill) => _OfficialDetailHost(
        listingId: skill.listingId,
        titleHint: skill.name,
        onBack: onBack,
      ),
    };
  }
}

class _OfficialDetailHost extends ConsumerWidget {
  const _OfficialDetailHost({
    required this.listingId,
    required this.titleHint,
    required this.onBack,
  });

  final String listingId;
  final String titleHint;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final detailAsync = ref.watch(officialAgentSkillDetailProvider(listingId));

    return detailAsync.when(
      loading: () => _LoadingScaffold(onBack: onBack, titleHint: titleHint),
      error: (_, _) => _LoadingScaffold(
        onBack: onBack,
        titleHint: titleHint,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.t(LocaleKeys.agentSkillLoadFailed),
                style: typo.uiSmall.copyWith(color: colors.textMuted),
              ),
              const SizedBox(height: RevericSpacing.md),
              TextButton(
                onPressed: () =>
                    ref.invalidate(officialAgentSkillDetailProvider(listingId)),
                child: Text(context.t(LocaleKeys.agentSkillRetry)),
              ),
            ],
          ),
        ),
      ),
      data: (detail) => ColoredBox(
        color: colors.canvas,
        child: Column(
          children: [
            _DetailHeader(title: detail.name, onBack: onBack),
            Divider(
              height: RevericSizes.dividerThickness,
              color: colors.border,
            ),
            Expanded(child: SkillDetailBody.official(detail)),
          ],
        ),
      ),
    );
  }
}

class _DetailHeader extends StatelessWidget {
  const _DetailHeader({required this.title, required this.onBack});

  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      height: DesktopWindowFrame.titleBarHeight,
      color: colors.surfaceContainer,
      padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
      child: Row(
        children: [
          IconButton(
            onPressed: onBack,
            icon: const RevericIcon(RevericIcons.arrow_back, size: 16),
          ),
          const SizedBox(width: RevericSpacing.xs),
          Expanded(
            child: Text(
              title,
              overflow: TextOverflow.ellipsis,
              style: typo.uiSemibold.copyWith(color: colors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadingScaffold extends StatelessWidget {
  const _LoadingScaffold({required this.onBack, this.titleHint, this.child});

  final VoidCallback onBack;
  final String? titleHint;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      color: colors.canvas,
      child: Column(
        children: [
          Container(
            height: DesktopWindowFrame.titleBarHeight,
            color: colors.surfaceContainer,
            padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
            child: Row(
              children: [
                IconButton(
                  onPressed: onBack,
                  icon: const RevericIcon(RevericIcons.arrow_back, size: 16),
                ),
                const SizedBox(width: RevericSpacing.xs),
                Expanded(
                  child: Text(
                    titleHint ??
                        context.t(LocaleKeys.agentSkillSourceMarketplace),
                    overflow: TextOverflow.ellipsis,
                    style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: RevericSizes.dividerThickness, color: colors.border),
          Expanded(
            child: child ?? const Center(child: CircularProgressIndicator()),
          ),
        ],
      ),
    );
  }
}
