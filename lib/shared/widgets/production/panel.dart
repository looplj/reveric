// 职责: 在桌面对话框与移动侧边弹层内呈现同一制片表单。
// 关联文件:
//   lib/shared/components/reveric_dialog.dart
//   lib/shared/widgets/production/platform_adapter.dart

import 'package:material_ui/material_ui.dart';

import '../../components/reveric_dialog.dart';
import '../../theme/theme.dart';
import 'platform_adapter.dart';

class ProductionPanel extends StatelessWidget {
  const ProductionPanel({
    super.key,
    required this.title,
    required this.content,
    this.width = RevericSizes.dialogWidth,
    this.actions = const [],
  });

  final Widget title;
  final Widget content;
  final double width;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    if (ProductionPlatformAdapter.maybeOf(context)?.touch != true) {
      return RevericDialog.panel(
        title: title,
        content: content,
        actions: actions,
        width: width,
      );
    }
    final colors = RevericTheme.colorsOf(context);
    final typography = RevericTheme.typographyOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(RevericSpacing.md),
          child: DefaultTextStyle(
            style: typography.uiSemibold.copyWith(color: colors.textPrimary),
            child: title,
          ),
        ),
        Divider(height: 1, color: colors.borderSubtle),
        Expanded(child: content),
        if (actions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(RevericSpacing.md),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: RevericSpacing.sm,
              runSpacing: RevericSpacing.xs,
              children: actions,
            ),
          ),
      ],
    );
  }
}
