// 职责: 桌面端平台技能和已安装技能共用的只读文件树、元信息与文档预览。
// 关联文件:
//   lib/desktop/features/agent_skills/catalog_detail_panel.dart
//   lib/desktop/features/agent_skills/installed_skill_detail_panel.dart
//   lib/desktop/features/agent_skills/agent_skill_reference_file_tree.dart
//   lib/shared/widgets/agent_skill/markdown.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/agent_skill.json
//   assets/translations/zh-CN/agent_skill.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/widget-decomposition.md
import 'package:material_ui/material_ui.dart';

import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/agent_skill_reference.dart';
import '../../../shared/models/novel_agent_skill.dart';
import '../../../shared/models/official_agent_skill.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/agent_skill/markdown.dart';
import '../../../shared/widgets/ai/chat/chat_message_parts.dart'
    show CopyIconButton;
import '../../../shared/widgets/promo_badge.dart';
import 'agent_skill_reference_file_tree.dart';
import 'source_card.dart';

class SkillDetailBody extends StatefulWidget {
  SkillDetailBody.official(OfficialAgentSkill skill)
    : name = skill.name,
      whenToUse = skill.whenToUse,
      description = skill.description,
      prompt = skill.prompt,
      category = skill.category,
      tags = skill.tags,
      references = AgentSkillReferences.sanitize(skill.references),
      version = skill.version.toString(),
      badgeIcon = RevericIcons.seal_check,
      badgeLabel = skill.badge,
      showSource = true,
      super(key: ValueKey(skill.listingId));

  SkillDetailBody.installed(
    NovelAgentSkillModel skill, {
    required this.badgeIcon,
  }) : name = skill.name,
       whenToUse = skill.whenToUse,
       description = skill.description,
       prompt = skill.prompt,
       category = skill.category,
       tags = skill.tags,
       references = AgentSkillReferences.sanitize(skill.references),
       version = skill.sourceVersion,
       badgeLabel = null,
       showSource = false,
       super(key: ValueKey(skill.id));

  final String name;
  final String whenToUse;
  final String description;
  final String prompt;
  final String category;
  final List<String> tags;
  final List<AgentSkillReferenceFile> references;
  final String? version;
  final String badgeIcon;
  final String? badgeLabel;
  final bool showSource;

  @override
  State<SkillDetailBody> createState() => _SkillDetailBodyState();
}

class _SkillDetailBodyState extends State<SkillDetailBody> {
  String? _selectedPath;

  void _select(String? path) {
    setState(() => _selectedPath = path);
  }

  @override
  Widget build(BuildContext context) {
    final refs = widget.references;
    final selected = refs.indexWhere((file) => file.path == _selectedPath);
    final reference = selected < 0 ? null : refs[selected];
    final main = _DocumentScroll(
      child: _MainContent(
        view: widget,
        preview: _DocumentPreview(
          view: widget,
          onOpen: (file) => _select(file.path),
        ),
      ),
    );
    if (refs.isEmpty) {
      return main;
    }
    final colors = RevericTheme.colorsOf(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AgentSkillReferenceFileTree(
          references: refs,
          selectedIndex: selected,
          readOnly: true,
          onSelectMain: () => _select(null),
          onSelectReference: (index) => _select(refs[index].path),
        ),
        VerticalDivider(
          width: RevericSizes.dividerThickness,
          thickness: RevericSizes.dividerThickness,
          color: colors.border,
        ),
        Expanded(
          child: IndexedStack(
            index: reference == null ? 0 : 1,
            sizing: StackFit.expand,
            children: [
              main,
              if (reference != null)
                _DocumentScroll(
                  key: ValueKey(reference.path),
                  child: _DocumentPreview(
                    view: widget,
                    reference: reference,
                    onOpen: (file) => _select(file.path),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DocumentScroll extends StatelessWidget {
  const _DocumentScroll({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.x6l,
        RevericSpacing.x4l,
        RevericSpacing.x6l,
        RevericSpacing.x6l,
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: child,
        ),
      ),
    );
  }
}

/// 只读详情主体：intro + 各字段 + 指令预览。
class _MainContent extends StatelessWidget {
  const _MainContent({required this.view, required this.preview});

  final SkillDetailBody view;
  final Widget preview;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _DetailIntro(view: view),
        const SizedBox(height: RevericSpacing.x3l),
        _SectionLabel(label: context.t(LocaleKeys.agentSkillWhenToUse)),
        const SizedBox(height: RevericSpacing.sm),
        _BodyText(
          text: view.whenToUse,
          emptyLabel: context.t(LocaleKeys.commonNone),
        ),
        const SizedBox(height: RevericSpacing.x2l),
        _SectionLabel(label: context.t(LocaleKeys.agentSkillDescription)),
        const SizedBox(height: RevericSpacing.sm),
        _BodyText(
          text: view.description,
          emptyLabel: context.t(LocaleKeys.commonNone),
        ),
        if (view.category.isNotEmpty) ...[
          const SizedBox(height: RevericSpacing.x2l),
          _SectionLabel(label: context.t(LocaleKeys.agentSkillCategory)),
          const SizedBox(height: RevericSpacing.sm),
          AgentSkillSourceTag(
            icon: RevericIcons.label_outline,
            label: view.category,
          ),
        ],
        if (view.tags.isNotEmpty) ...[
          const SizedBox(height: RevericSpacing.x2l),
          _SectionLabel(label: context.t(LocaleKeys.commonTags)),
          const SizedBox(height: RevericSpacing.sm),
          Wrap(
            spacing: RevericSpacing.sm,
            runSpacing: RevericSpacing.sm,
            children: [
              for (final tag in view.tags) AgentSkillSourceTag(label: tag),
            ],
          ),
        ],
        const SizedBox(height: RevericSpacing.x2l),
        _SectionLabel(label: context.t(LocaleKeys.agentSkillPrompt)),
        const SizedBox(height: RevericSpacing.sm),
        preview,
      ],
    );
  }
}

class _DocumentPreview extends StatelessWidget {
  const _DocumentPreview({
    required this.view,
    required this.onOpen,
    this.reference,
  });

  final SkillDetailBody view;
  final ValueChanged<AgentSkillReferenceFile> onOpen;
  final AgentSkillReferenceFile? reference;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final file = reference;
    final source = file?.content ?? view.prompt;
    final data = file == null ? _promptForDetail(source, view.name) : source;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (file != null) ...[
          Text(
            file.path.substring(AgentSkillReferences.relativeDirPrefix.length),
            style: typo.uiSemibold.copyWith(color: colors.textPrimary),
          ),
          const SizedBox(height: RevericSpacing.md),
        ],
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(RevericSpacing.x2l),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(RevericRadius.large),
            border: Border.all(color: colors.borderInput),
          ),
          child: data.trim().isEmpty
              ? Text(
                  context.t(LocaleKeys.commonNone),
                  style: typo.uiSmall.copyWith(color: colors.textSubtle),
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: SkillMarkdown(
                        data: data,
                        path: file?.path ?? 'SKILL.md',
                        references: view.references,
                        onOpenReference: onOpen,
                      ),
                    ),
                    const SizedBox(width: RevericSpacing.sm),
                    CopyIconButton(
                      text: source,
                      tooltip: context.t(LocaleKeys.commonCopy),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

String _promptForDetail(String prompt, String skillName) {
  final lines = prompt.split('\n');
  final firstContentIndex = lines.indexWhere((line) => line.trim().isNotEmpty);
  if (firstContentIndex == -1) {
    return prompt;
  }

  final headingMatch = RegExp(
    r'^#{1,6}\s+(.+?)\s*$',
  ).firstMatch(lines[firstContentIndex].trim());
  if (headingMatch?.group(1)?.trim() != skillName.trim()) {
    return prompt;
  }

  lines.removeAt(firstContentIndex);
  while (lines.isNotEmpty && lines.first.trim().isEmpty) {
    lines.removeAt(0);
  }
  return lines.join('\n');
}

class _DetailIntro extends StatelessWidget {
  const _DetailIntro({required this.view});

  final SkillDetailBody view;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 64,
          height: 64,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.accent.withValues(alpha: 0.13),
            borderRadius: BorderRadius.circular(RevericRadius.large),
          ),
          child: RevericIcon(view.badgeIcon, size: 28, color: colors.accent),
        ),
        const SizedBox(width: RevericSpacing.lg),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                view.name,
                overflow: TextOverflow.ellipsis,
                style: typo.display.copyWith(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (view.showSource) ...[
                const SizedBox(height: RevericSpacing.xs),
                Text(
                  context.t(LocaleKeys.agentSkillSourceOfficial),
                  style: typo.bodySmall.copyWith(color: colors.textMuted),
                ),
              ],
              if (view.version?.isNotEmpty ?? false) ...[
                const SizedBox(height: RevericSpacing.md),
                Wrap(
                  spacing: RevericSpacing.sm,
                  runSpacing: RevericSpacing.sm,
                  children: [
                    if (view.badgeLabel != null &&
                        view.badgeLabel!.trim().isNotEmpty)
                      RevericPromoBadge(view.badgeLabel!.trim()),
                    AgentSkillSourceTag(
                      icon: RevericIcons.git_fork,
                      label: context.t(
                        LocaleKeys.agentSkillVersionLabel,
                        namedArgs: {'version': view.version!},
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Text(
      label,
      style: typo.uiSmallSemibold.copyWith(color: colors.textSecondary),
    );
  }
}

class _BodyText extends StatelessWidget {
  const _BodyText({required this.text, required this.emptyLabel});

  final String text;
  final String emptyLabel;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final trimmed = text.trim();
    return Text(
      trimmed.isEmpty ? emptyLabel : trimmed,
      style: typo.uiSmall.copyWith(
        color: trimmed.isEmpty ? colors.textSubtle : colors.textSecondary,
        height: 1.55,
      ),
    );
  }
}
