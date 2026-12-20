// 职责: 在聊天发送与回退完成后核对宿主生命周期，避免向其他会话写入草稿。
// 关联文件:
//   lib/mobile/pages/novel_chat_page.dart
//   lib/desktop/widgets/ai/chat/runtime.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md

import 'package:flutter/widgets.dart';

import '../../../services/ai/session_commands.dart';
import '../../../utils/text_input_composing.dart';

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

/// 回退完成与 IME 上屏之间也可能切换会话，必须在真正写入前再次核对。
void appendRolledBackPrompt({
  required TextEditingController controller,
  required String prompt,
  required bool Function() isCurrent,
  required VoidCallback focus,
}) {
  if (!isCurrent()) {
    return;
  }
  runAfterComposing(controller, () {
    if (!isCurrent()) {
      return;
    }
    final current = controller.text;
    final text = current.isEmpty ? prompt : '$current\n$prompt';
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    focus();
  });
}
