// 职责: 输入新建或重命名的卷名，桌面用弹窗、移动端用底部弹层，随路由卸载释放输入控制器。
// 关联文件:
//   lib/mobile/pages/novel_editor_page.dart
//   lib/desktop/pages/novel_editor.dart
//   lib/shared/components/reveric_dialog.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/workspace.json
//   assets/translations/zh-CN/workspace.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_button.dart';
import '../../components/reveric_dialog.dart';
import '../../components/reveric_icon_button.dart';
import '../../components/reveric_text_field.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../theme/theme.dart';
import '../../utils/platform.dart';
import '../../../mobile/widgets/sheet.dart';

Future<String?> showVolumeNameDialog(
  BuildContext context, {
  String? initialTitle,
}) {
  if (isMobilePlatform(Theme.of(context).platform)) {
    final theme = RevericTheme.of(context);
    return showMobileSheet<String>(
      context: context,
      wide: true,
      builder: (_) => RevericTheme(
        data: theme,
        child: _VolumeNameDialog(initialTitle: initialTitle, asSheet: true),
      ),
    );
  }
  return showRevericDialog<String>(
    context: context,
    builder: (_) => _VolumeNameDialog(initialTitle: initialTitle),
  );
}

class _VolumeNameDialog extends HookWidget {
  const _VolumeNameDialog({required this.initialTitle, this.asSheet = false});

  final String? initialTitle;
  final bool asSheet;

  @override
  Widget build(BuildContext context) {
    final controller = useTextEditingController(text: initialTitle);
    final rename = initialTitle != null;
    final title = context.t(
      rename ? LocaleKeys.workspaceRenameVolume : LocaleKeys.workspaceNewVolume,
    );
    final input = RevericTextField(
      controller: controller,
      autofocus: true,
      hintText: context.t(LocaleKeys.workspaceNewVolumeHint),
    );
    final actions = [
      RevericButton.secondary(
        label: context.t(LocaleKeys.commonCancel),
        onPressed: () => Navigator.of(context).pop(),
      ),
      RevericButton.primary(
        label: context.t(
          rename ? LocaleKeys.commonRename : LocaleKeys.commonCreate,
        ),
        onPressed: () => Navigator.of(context).pop(controller.text.trim()),
      ),
    ];
    if (asSheet) {
      return MobileSheetScaffold(
        header: MobileSheetHeader(
          title: title,
          closeButton: RevericIconButton(
            icon: RevericIcons.close,
            tooltip: context.t(LocaleKeys.commonClose),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        footer: Wrap(
          alignment: WrapAlignment.end,
          spacing: RevericSpacing.sm,
          children: actions,
        ),
        child: Padding(
          padding: const EdgeInsets.all(RevericSpacing.lg),
          child: SingleChildScrollView(child: input),
        ),
      );
    }
    return RevericDialog(title: title, content: input, actions: actions);
  }
}
