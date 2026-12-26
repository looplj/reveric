// 职责: 以移动端底部弹层或桌面端对话框展示完整的行级差异化详情，保留大可视区域与滚动位置。
// 关联文件:
//   lib/shared/widgets/ai/diff/diff_view.dart
//   lib/shared/widgets/ai/tool_activity_group.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/components/reveric_dialog.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
import 'package:material_ui/material_ui.dart';

import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:reveric/shared/theme/theme.dart';
import '../../../../mobile/widgets/sheet.dart';
import '../../../components/reveric_dialog.dart';
import '../../../components/reveric_icon_button.dart';
import '../../../utils/platform.dart';
import 'diff_view.dart';

class DiffDetailDialog extends StatefulWidget {
  const DiffDetailDialog({
    super.key,
    required this.oldText,
    required this.newText,
    this.title,
    this.label,
    this.asSheet = false,
  });

  final String oldText;
  final String newText;
  final String? title;
  final String? label;
  final bool asSheet;

  static Future<void> show(
    BuildContext context, {
    required String oldText,
    required String newText,
    String? title,
    String? label,
  }) {
    if (isMobilePlatform(Theme.of(context).platform)) {
      final theme = RevericTheme.of(context);
      return showMobileSheet<void>(
        context: context,
        wide: true,
        builder: (_) => RevericTheme(
          data: theme,
          child: DiffDetailDialog(
            oldText: oldText,
            newText: newText,
            title: title,
            label: label,
            asSheet: true,
          ),
        ),
      );
    }
    return showRevericDialog<void>(
      context: context,
      builder: (_) => DiffDetailDialog(
        oldText: oldText,
        newText: newText,
        title: title,
        label: label,
      ),
    );
  }

  @override
  State<DiffDetailDialog> createState() => _DiffDetailDialogState();
}

class _DiffDetailDialogState extends State<DiffDetailDialog> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final title = widget.title?.trim() ?? '';
    final label = widget.label?.trim() ?? '';
    final icon = RevericIcon(
      RevericIcons.description_outlined,
      size: 18,
      color: colors.textMuted,
    );
    final diff = Scrollbar(
      controller: _scrollController,
      thumbVisibility: !widget.asSheet,
      child: SingleChildScrollView(
        controller: _scrollController,
        child: AiDiffView(
          oldText: widget.oldText,
          newText: widget.newText,
          contextLines: 5,
          collapseThreshold: 12,
        ),
      ),
    );

    if (widget.asSheet) {
      return MobileSheetScaffold(
        header: MobileSheetHeader(
          leading: icon,
          title: title.isEmpty ? context.t(LocaleKeys.aiViewDiffDetail) : title,
          subtitle: label.isEmpty ? null : label,
          closeButton: RevericIconButton(
            icon: RevericIcons.close,
            tooltip: context.t(LocaleKeys.commonClose),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(RevericSpacing.lg),
          child: diff,
        ),
      );
    }

    return AlertDialog(
      backgroundColor: colors.surfaceContainerHigh,
      title: Row(
        children: [
          icon,
          const SizedBox(width: RevericSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (title.isNotEmpty)
                  Text(
                    title,
                    style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                    overflow: TextOverflow.ellipsis,
                  ),
                if (label.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      label,
                      style: typo.uiSmall.copyWith(color: colors.textMuted),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(width: 960, height: 600, child: diff),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            context.t(LocaleKeys.commonClose),
            style: typo.ui.copyWith(color: colors.textMuted),
          ),
        ),
      ],
    );
  }
}
