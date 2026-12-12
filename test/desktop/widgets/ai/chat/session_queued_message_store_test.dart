// 职责: 验证聊天面板切换会话时，清理一个会话不会影响另一个会话的待发送输入。
// 关联文件:
//   lib/shared/providers/ai_providers.dart
//   lib/shared/models/queued_chat_message.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/shared/providers/ai_providers.dart';
import 'package:reveric/shared/models/queued_chat_message.dart';

void main() {
  test('queues stay isolated while the panel switches sessions', () {
    final container = ProviderContainer.test();
    for (final id in ['a', 'b']) {
      container
          .read(aiChatRuntimeProvider(id).notifier)
          .enqueueMessage(
            QueuedChatMessage(
              inputId: 'input_$id',
              originId: 'same_panel',
              text: id,
              agentText: id,
              references: const [],
              sessionId: id,
            ),
          );
    }
    final a = container.read(aiChatRuntimeProvider('a').notifier);
    a.stagePendingNextTurnMessage();
    expect(a.takePendingNextTurnMessage()?.inputId, 'input_a');
    expect(a.takeQueuedMessage(), isNull);
    expect(
      container.read(aiChatRuntimeProvider('b')).queuedMessage?.inputId,
      'input_b',
    );
  });
}
