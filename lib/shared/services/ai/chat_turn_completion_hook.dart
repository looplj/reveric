// 职责: 主聊天已交付正文并成功挂载下一步建议时结束当前回合。
// 关联文件:
//   lib/shared/agent/agent_hook.dart
//   lib/shared/services/ai/chat_turn_runner.dart
//   lib/shared/services/ai/tools_suggest_next_action.dart

import '../../agent/agent_hook.dart';
import '../../agent/client.dart' show StreamFinishReason;
import '../../agent/message.dart';
import 'tools.dart' show suggestNextActionToolName;

class ChatTurnCompletionHook extends AgentHook {
  const ChatTurnCompletionHook();

  @override
  void afterRound(AfterRoundContext ctx) {
    final round = ctx.roundResult;
    final call = round.toolCalls.singleOrNull;
    if (call == null ||
        call.toolName != suggestNextActionToolName ||
        round.text.trim().isEmpty ||
        round.finishReason == StreamFinishReason.length ||
        round.finishReason == StreamFinishReason.contentFilter) {
      return;
    }

    // 建议只供用户选择。匹配本轮刚写入的回执，失败时仍让模型处理错误。
    final result = ctx.currentMessages.lastOrNull?.blocks.singleOrNull;
    if (result is ToolResultBlock &&
        result.toolCallId == call.callId &&
        result.toolName == call.toolName &&
        !result.isError &&
        result.payload?['ok'] == true) {
      ctx.finishTurn();
    }
  }
}
