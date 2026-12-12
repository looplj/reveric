// 职责: 聊天发送完成生命周期守卫 — 仅在输入已接收且宿主 Widget 仍挂载时执行 UI 收尾。
// 关联文件:
//   lib/mobile/pages/novel_chat_page.dart
//   lib/desktop/widgets/ai/chat/runtime.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md

import 'package:flutter/widgets.dart';

import '../../../services/ai/session_commands.dart';

Future<void> runChatSendWithMountedCompletion({
  required BuildContext context,
  required Future<SubmitOutcome> Function() send,
  required VoidCallback onMounted,
}) async {
  final outcome = await send();
  if (outcome is SubmitQueueFull ||
      outcome is SubmitRejected ||
      !context.mounted) {
    return;
  }
  onMounted();
}
