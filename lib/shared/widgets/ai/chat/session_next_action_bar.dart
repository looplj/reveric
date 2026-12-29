// 职责: 为双端选择当前回合的建议并回传用户选择。
// 关联文件:
//   lib/shared/heuristic/chat_next_action.dart
//   lib/shared/providers/ai_providers.dart
//   lib/shared/widgets/ai/chat/next_action_bar.dart

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../heuristic/chat_next_action.dart';
import '../../../providers/ai_providers.dart';
import '../../../services/ai/session_queries.dart';
import 'next_action_bar.dart';

class SessionNextActionBar extends ConsumerWidget {
  const SessionNextActionBar({
    super.key,
    required this.session,
    required this.enabled,
    required this.onPick,
    this.showFeatureActions = true,
    this.nextActions,
  });

  final ProviderListenable<AiChatSessionState?> session;
  final SessionNextActions? nextActions;
  final bool enabled;
  final bool showFeatureActions;
  final ValueChanged<ChatNextAction> onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!enabled) {
      return const SizedBox.shrink();
    }
    if (nextActions case final actions?) {
      return NextActionBar(
        actions: [
          for (final action in actions.buttons)
            if (showFeatureActions || !action.isFeatureTarget) action,
        ],
        onPick: onPick,
      );
    }
    // 旧会话仍可显示已保存的建议块。
    final selection = ref.watch(
      session.select(
        (session) => (
          sessionId: session?.sessionId,
          turn: session == null
              ? null
              : latestSuggestNextActionTurn(session.messages),
        ),
      ),
    );
    final turn = selection.turn;
    if (turn == null) {
      return const SizedBox.shrink();
    }
    return NextActionBar(
      key: ValueKey((
        selection.sessionId,
        turn.userMessageId,
        turn.block.callId,
      )),
      actions: [
        for (final raw in turn.block.suggestions)
          if (showFeatureActions || raw['kind'] != 'feature')
            ?deserializeChatNextAction(raw),
      ],
      onPick: onPick,
    );
  }
}
