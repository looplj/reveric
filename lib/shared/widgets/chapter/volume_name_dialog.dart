// 职责: 输入新建或重命名的卷名，随弹窗卸载释放输入控制器。
// 关联文件:
//   lib/mobile/pages/novel_editor_page.dart
//   lib/desktop/pages/novel_editor.dart
//   lib/shared/components/reveric_dialog.dart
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
import '../../components/reveric_text_field.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';

Future<String?> showVolumeNameDialog(
  BuildContext context, {
  String? initialTitle,
}) => showRevericDialog<String>(
  context: context,
  builder: (_) => _VolumeNameDialog(initialTitle: initialTitle),
);

class _VolumeNameDialog extends HookWidget {
  const _VolumeNameDialog({required this.initialTitle});

  final String? initialTitle;

  @override
  Widget build(BuildContext context) {
    final controller = useTextEditingController(text: initialTitle);
    final rename = initialTitle != null;
    return RevericDialog(
      title: context.t(
        rename
            ? LocaleKeys.workspaceRenameVolume
            : LocaleKeys.workspaceNewVolume,
      ),
      content: RevericTextField(
        controller: controller,
        autofocus: true,
        hintText: context.t(LocaleKeys.workspaceNewVolumeHint),
      ),
      actions: [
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
      ],
    );
  }
}
