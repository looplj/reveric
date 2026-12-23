// 职责: 桌面端设置对话框 IM 桥接入口 — 委托给共享 ImBridgeSettingsSection
// 关联文件:
//   lib/desktop/widgets/settings/settings_dialog.dart
//   lib/shared/widgets/settings/im_bridge_settings_section.dart
part of 'settings_dialog.dart';

class _ImSettingsSection extends StatelessWidget {
  const _ImSettingsSection();

  @override
  Widget build(BuildContext context) {
    return ImBridgeSettingsSection();
  }
}
