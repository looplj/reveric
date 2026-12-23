// 职责: 在移动端本机聊天面板挂载期间初始化草稿、记住打开的会话并保存标题。
// 关联文件:
//   lib/mobile/pages/novel_chat_page.dart
//   lib/shared/providers/session_access.dart
//   lib/shared/services/ai/session_history_actions.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md

import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../shared/models/work_ref.dart';
import '../../shared/models/ai_chat_session_id.dart';
import '../../shared/providers/session_access.dart';
import '../../shared/services/ai/chat_panel_commands.dart';

/// 首发后目标 ID 会变化，只有输入框真正卸载时才交接尚未发送的排队消息。
void useChatPanelDetach(ChatPanelCommands commands, ChatComposerOrigin origin) {
  final latest = useRef(commands)..value = commands;
  useEffect(() {
    return () => latest.value.detach(origin);
  }, [origin]);
}

/// 打开面板才改变本机首选会话，单独订阅消息不会切换桌面正在看的会话。
void useChatSessionBinding(
  WidgetRef ref,
  SessionRef target, {
  required bool loadFromHistory,
  required PendingChatHandoff? handoff,
}) {
  final id = target.sessionId;
  useEffect(
    () {
      var cancelled = false;
      if (isTemporaryAiChatSessionId(id)) {
        // 延后到 build 结束，避免在挂载期间修改 Provider。
        Future<void>(() {
          if (!cancelled) {
            ref
                .read(chatPanelCommandsProvider(target))
                .initializeDraft(handoff);
          }
        });
        return () => cancelled = true;
      }

      return ref
          .read(sessionHistoryActionsProvider(target.work))
          .bind(id, activate: loadFromHistory);
    },
    [target, loadFromHistory, isTemporaryAiChatSessionId(id) ? handoff : null],
  );
}
