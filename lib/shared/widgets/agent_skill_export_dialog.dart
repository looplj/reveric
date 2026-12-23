// 职责: AgentSkill 导出选择 — 勾选要导出的已安装技能条目，并选择文件夹或 ZIP 格式。
//   桌面用对话框，移动端用底部弹层，内容共用。
// 关联文件:
//   lib/shared/models/novel_agent_skill.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/localization/locale_keys.dart
//   lib/shared/theme/theme.dart
//   assets/translations/en/agent_skill.json
//   assets/translations/zh-CN/agent_skill.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
//   .agents/rules/icons.md
//   .agents/rules/code-style.md
import 'package:material_ui/material_ui.dart';

import '../../mobile/widgets/sheet.dart';
import '../components/reveric_button.dart';
import '../localization/app_localization.dart';
import '../localization/locale_keys.dart';
import '../models/novel_agent_skill.dart';
import '../theme/theme.dart';

/// 导出目标格式。
enum AgentSkillExportMode {
  /// 每个技能一个目录（含 SKILL.md），写入所选文件夹。
  folder,

  /// 全部打成单个 .zip（内含多个 skill 目录）。
  zip,
}

/// 用户确认导出后的请求：已选条目 + 格式。
class AgentSkillExportRequest {
  const AgentSkillExportRequest({required this.entries, required this.mode});

  final List<NovelAgentSkillModel> entries;
  final AgentSkillExportMode mode;
}

bool _isMobilePlatform(BuildContext context) {
  return switch (Theme.of(context).platform) {
    TargetPlatform.android || TargetPlatform.iOS => true,
    _ => false,
  };
}

/// 弹出导出选择。取消或关闭返回 `null`。
/// 桌面用对话框，移动端用底部弹层。
Future<AgentSkillExportRequest?> showAgentSkillExportDialog(
  BuildContext context, {
  required List<NovelAgentSkillModel> entries,
}) {
  assert(entries.isNotEmpty, 'entries must not be empty');
  final theme = RevericTheme.of(context);
  if (_isMobilePlatform(context)) {
    return showMobileSheet<AgentSkillExportRequest>(
      context: context,
      wide: true,
      builder: (sheetContext) {
        return RevericTheme(
          data: theme,
          child: _AgentSkillExportForm(
            entries: entries,
            mobile: true,
            shellBuilder: (context, content, actions) {
              return MobileSheetScaffold(
                expand: true,
                header: MobileSheetHeader.closable(
                  title: context.t(LocaleKeys.agentSkillExport),
                  subtitle: context.t(LocaleKeys.agentSkillExportSubtitle),
                  onClose: () => Navigator.of(context).maybePop(),
                ),
                footer: actions,
                child: content,
              );
            },
          ),
        );
      },
    );
  }
  return showDialog<AgentSkillExportRequest>(
    context: context,
    builder: (dialogContext) {
      return RevericTheme(
        data: theme,
        child: _AgentSkillExportForm(
          entries: entries,
          mobile: false,
          shellBuilder: (context, content, actions) {
            final colors = RevericTheme.colorsOf(context);
            return Dialog(
              backgroundColor: colors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(RevericRadius.x2l),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 480,
                  maxHeight: 640,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Header(
                      title: context.t(LocaleKeys.agentSkillExport),
                      subtitle: context.t(LocaleKeys.agentSkillExportSubtitle),
                      onClose: () => Navigator.of(context).maybePop(),
                    ),
                    Divider(
                      height: RevericSizes.dividerThickness,
                      color: colors.borderSubtle,
                    ),
                    content,
                    Divider(
                      height: RevericSizes.dividerThickness,
                      color: colors.borderSubtle,
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        RevericSpacing.x3l,
                        RevericSpacing.lg,
                        RevericSpacing.x3l,
                        RevericSpacing.x3l,
                      ),
                      child: actions,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
    },
  );
}

class _AgentSkillExportForm extends StatefulWidget {
  const _AgentSkillExportForm({
    required this.entries,
    required this.mobile,
    required this.shellBuilder,
  });

  final List<NovelAgentSkillModel> entries;
  final bool mobile;
  final Widget Function(BuildContext context, Widget content, Widget actions)
  shellBuilder;

  @override
  State<_AgentSkillExportForm> createState() => _AgentSkillExportFormState();
}

class _AgentSkillExportFormState extends State<_AgentSkillExportForm> {
  late Set<String> _selectedIds;
  AgentSkillExportMode _mode = AgentSkillExportMode.zip;

  @override
  void initState() {
    super.initState();
    _selectedIds = widget.entries.map((e) => e.id).toSet();
  }

  bool get _allSelected => _selectedIds.length == widget.entries.length;

  void _toggleAll() {
    setState(() {
      if (_allSelected) {
        _selectedIds = <String>{};
      } else {
        _selectedIds = widget.entries.map((e) => e.id).toSet();
      }
    });
  }

  void _toggle(String id) {
    setState(() {
      final next = Set<String>.from(_selectedIds);
      if (!next.remove(id)) {
        next.add(id);
      }
      _selectedIds = next;
    });
  }

  void _confirm() {
    final selected = widget.entries
        .where((e) => _selectedIds.contains(e.id))
        .toList(growable: false);
    if (selected.isEmpty) {
      return;
    }
    Navigator.of(
      context,
    ).pop(AgentSkillExportRequest(entries: selected, mode: _mode));
  }

  @override
  Widget build(BuildContext context) {
    final selectedCount = _selectedIds.length;
    final canExport = selectedCount > 0;
    return widget.shellBuilder(
      context,
      _ExportFields(
        entries: widget.entries,
        selectedIds: _selectedIds,
        mode: _mode,
        mobile: widget.mobile,
        onToggle: _toggle,
        onToggleAll: _toggleAll,
        onModeChanged: (mode) => setState(() => _mode = mode),
      ),
      widget.mobile
          ? _MobileActions(
              selectedCount: selectedCount,
              canExport: canExport,
              onCancel: () => Navigator.of(context).maybePop(),
              onConfirm: _confirm,
            )
          : _DesktopActions(
              selectedCount: selectedCount,
              canExport: canExport,
              onCancel: () => Navigator.of(context).maybePop(),
              onConfirm: _confirm,
            ),
    );
  }
}

class _ExportFields extends StatelessWidget {
  const _ExportFields({
    required this.entries,
    required this.selectedIds,
    required this.mode,
    required this.mobile,
    required this.onToggle,
    required this.onToggleAll,
    required this.onModeChanged,
  });

  final List<NovelAgentSkillModel> entries;
  final Set<String> selectedIds;
  final AgentSkillExportMode mode;
  final bool mobile;
  final ValueChanged<String> onToggle;
  final VoidCallback onToggleAll;
  final ValueChanged<AgentSkillExportMode> onModeChanged;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final selectedCount = selectedIds.length;
    final allSelected = selectedCount == entries.length;
    final list = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(RevericRadius.large),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: ListView.separated(
        shrinkWrap: true,
        physics: mobile ? const NeverScrollableScrollPhysics() : null,
        padding: const EdgeInsets.symmetric(vertical: RevericSpacing.xs),
        itemCount: entries.length,
        separatorBuilder: (_, _) => Divider(
          height: RevericSizes.dividerThickness,
          indent: RevericSpacing.x3l + 22,
          color: colors.borderSubtle,
        ),
        itemBuilder: (context, index) {
          final entry = entries[index];
          return _SkillRow(
            name: entry.name,
            category: entry.category,
            selected: selectedIds.contains(entry.id),
            onTap: () => onToggle(entry.id),
          );
        },
      ),
    );

    final folderCard = _FormatCard(
      selected: mode == AgentSkillExportMode.folder,
      icon: RevericIcons.folder_outlined,
      title: context.t(LocaleKeys.agentSkillExportFolder),
      hint: context.t(LocaleKeys.agentSkillExportFolderHint),
      onTap: () => onModeChanged(AgentSkillExportMode.folder),
    );
    final zipCard = _FormatCard(
      selected: mode == AgentSkillExportMode.zip,
      icon: RevericIcons.archive_outlined,
      title: context.t(LocaleKeys.agentSkillExportZip),
      hint: context.t(LocaleKeys.agentSkillExportZipHint),
      onTap: () => onModeChanged(AgentSkillExportMode.zip),
    );
    final selectAllButton = RevericButton.text(
      size: RevericButtonSize.compact,
      label: context.t(
        allSelected
            ? LocaleKeys.agentSkillExportDeselectAll
            : LocaleKeys.agentSkillExportSelectAll,
      ),
      onPressed: onToggleAll,
    );
    final fields = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.t(LocaleKeys.agentSkillExportFormat),
          style: typo.uiSmallSemibold.copyWith(color: colors.textSecondary),
        ),
        const SizedBox(height: RevericSpacing.md),
        if (mobile) ...[
          folderCard,
          const SizedBox(height: RevericSpacing.md),
          zipCard,
        ] else
          Row(
            children: [
              Expanded(child: folderCard),
              const SizedBox(width: RevericSpacing.md),
              Expanded(child: zipCard),
            ],
          ),
        const SizedBox(height: RevericSpacing.x3l),
        if (mobile) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  context.t(LocaleKeys.agentSkillExportSelectSkills),
                  style: typo.uiSmallSemibold.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
              Text(
                context.t(
                  LocaleKeys.agentSkillExportSelectedCount,
                  namedArgs: {
                    'selected': '$selectedCount',
                    'total': '${entries.length}',
                  },
                ),
                style: typo.uiSmall.copyWith(color: colors.textMuted),
              ),
            ],
          ),
          Align(alignment: Alignment.centerRight, child: selectAllButton),
        ] else
          Row(
            children: [
              Expanded(
                child: Text(
                  context.t(LocaleKeys.agentSkillExportSelectSkills),
                  style: typo.uiSmallSemibold.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
              Text(
                context.t(
                  LocaleKeys.agentSkillExportSelectedCount,
                  namedArgs: {
                    'selected': '$selectedCount',
                    'total': '${entries.length}',
                  },
                ),
                style: typo.uiSmall.copyWith(color: colors.textMuted),
              ),
              const SizedBox(width: RevericSpacing.md),
              selectAllButton,
            ],
          ),
        const SizedBox(height: RevericSpacing.md),
        if (mobile)
          list
        else
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 120, maxHeight: 280),
            child: list,
          ),
      ],
    );

    if (mobile) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          RevericSpacing.lg,
          RevericSpacing.lg,
          RevericSpacing.lg,
          RevericSpacing.lg,
        ),
        child: fields,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.x3l,
        RevericSpacing.x3l,
        RevericSpacing.x3l,
        RevericSpacing.x2l,
      ),
      child: fields,
    );
  }
}

class _DesktopActions extends StatelessWidget {
  const _DesktopActions({
    required this.selectedCount,
    required this.canExport,
    required this.onCancel,
    required this.onConfirm,
  });

  final int selectedCount;
  final bool canExport;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        TextButton(
          onPressed: onCancel,
          child: Text(context.t(LocaleKeys.commonCancel)),
        ),
        const SizedBox(width: RevericSpacing.sm),
        FilledButton(
          onPressed: canExport ? onConfirm : null,
          child: Text(
            context.t(
              LocaleKeys.agentSkillExportConfirm,
              namedArgs: {'count': '$selectedCount'},
            ),
          ),
        ),
      ],
    );
  }
}

class _MobileActions extends StatelessWidget {
  const _MobileActions({
    required this.selectedCount,
    required this.canExport,
    required this.onCancel,
    required this.onConfirm,
  });

  final int selectedCount;
  final bool canExport;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: RevericButton.secondary(
            label: context.t(LocaleKeys.commonCancel),
            onPressed: onCancel,
          ),
        ),
        const SizedBox(width: RevericSpacing.sm),
        Expanded(
          child: RevericButton.primary(
            label: context.t(
              LocaleKeys.agentSkillExportConfirm,
              namedArgs: {'count': '$selectedCount'},
            ),
            onPressed: canExport ? onConfirm : null,
          ),
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.subtitle,
    required this.onClose,
  });

  final String title;
  final String subtitle;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.x3l,
        RevericSpacing.x3l,
        RevericSpacing.x3l,
        RevericSpacing.lg,
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.accent.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(RevericRadius.large),
            ),
            child: RevericIcon(
              RevericIcons.download,
              size: 18,
              color: colors.accent,
            ),
          ),
          const SizedBox(width: RevericSpacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: typo.uiSmallSemibold.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: typo.uiSmall.copyWith(color: colors.textMuted),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onClose,
            icon: RevericIcon(
              RevericIcons.close,
              size: 16,
              color: colors.textMuted,
            ),
            iconSize: RevericSizes.iconButtonSize,
            constraints: const BoxConstraints(
              minWidth: RevericSizes.iconButtonSize,
              minHeight: RevericSizes.iconButtonSize,
            ),
            padding: EdgeInsets.zero,
            splashRadius: RevericSizes.iconButtonSize / 2,
          ),
        ],
      ),
    );
  }
}

class _FormatCard extends StatelessWidget {
  const _FormatCard({
    required this.selected,
    required this.icon,
    required this.title,
    required this.hint,
    required this.onTap,
  });

  final bool selected;
  final String icon;
  final String title;
  final String hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Material(
      color: selected
          ? colors.accent.withValues(alpha: 0.08)
          : colors.surfaceContainer,
      borderRadius: BorderRadius.circular(RevericRadius.large),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(RevericRadius.large),
        child: Container(
          padding: const EdgeInsets.all(RevericSpacing.lg),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(RevericRadius.large),
            border: Border.all(
              color: selected ? colors.accent : colors.borderSubtle,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              RevericIcon(
                icon,
                size: 20,
                color: selected ? colors.accent : colors.textSecondary,
              ),
              const SizedBox(height: RevericSpacing.sm),
              Text(
                title,
                style: typo.uiSmallSemibold.copyWith(
                  color: selected ? colors.accent : colors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(hint, style: typo.uiTiny.copyWith(color: colors.textMuted)),
            ],
          ),
        ),
      ),
    );
  }
}

class _SkillRow extends StatelessWidget {
  const _SkillRow({
    required this.name,
    required this.category,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final String category;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: RevericSpacing.lg,
          vertical: RevericSpacing.md,
        ),
        child: Row(
          children: [
            _CheckBox(selected: selected),
            const SizedBox(width: RevericSpacing.md),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: typo.uiSmall.copyWith(color: colors.textPrimary),
              ),
            ),
            if (category.isNotEmpty) ...[
              const SizedBox(width: RevericSpacing.sm),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: RevericSpacing.sm,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(RevericRadius.medium),
                  border: Border.all(color: colors.borderSubtle),
                ),
                child: Text(
                  category,
                  style: typo.uiTiny.copyWith(color: colors.textMuted),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CheckBox extends StatelessWidget {
  const _CheckBox({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: selected ? colors.accent : Colors.transparent,
        border: Border.all(
          color: selected ? colors.accent : colors.borderInput,
          width: 1.5,
        ),
        borderRadius: BorderRadius.circular(RevericRadius.small),
      ),
      child: selected
          ? RevericIcon(RevericIcons.check, size: 12, color: colors.onAccent)
          : null,
    );
  }
}
