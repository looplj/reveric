// 职责: 没有可用聊天模型时的空态 — 说明需要配置聊天模型，并交给调用方打开设置。
// 关联文件:
//   lib/desktop/widgets/ai/chat/config_hint.dart
//   lib/shared/components/reveric_placeholder.dart
//   lib/shared/components/reveric_button.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_button.dart';
import '../../components/reveric_placeholder.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../theme/theme.dart';

/// 聊天、小剧场、独白、圆桌等入口共用。居中和滚动由调用方负责。
class ChatModelConfigHint extends StatelessWidget {
  const ChatModelConfigHint({super.key, required this.onConfigure});

  final VoidCallback onConfigure;

  @override
  Widget build(BuildContext context) {
    return RevericPlaceholder.empty(
      icon: RevericIcons.psychology_outlined,
      title: context.t(LocaleKeys.aiNotConfigured),
      description: context.t(LocaleKeys.aiPleaseConfigure),
      action: RevericButton.primary(
        label: context.t(LocaleKeys.aiConfigureChatModel),
        icon: RevericIcons.settings_outlined,
        onPressed: onConfigure,
      ),
    );
  }
}
