// 职责: 桌面聊天面板在没有可用聊天模型时占满内容区，并打开供应商设置。
// 关联文件:
//   lib/desktop/widgets/ai/chat/panel.dart
//   lib/desktop/widgets/agent_management/ai_providers_page.dart
//   lib/shared/widgets/ai/chat_model_config_hint.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
import 'package:material_ui/material_ui.dart';

import '../../../../shared/widgets/ai/chat_model_config_hint.dart';
import '../../agent_management/ai_providers_page.dart';

class ChatConfigHint extends StatelessWidget {
  const ChatConfigHint({super.key});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Center(
        child: ChatModelConfigHint(
          onConfigure: () => showAiProviderSettingsDialog(context),
        ),
      ),
    );
  }
}
