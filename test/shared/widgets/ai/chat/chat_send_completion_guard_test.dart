// 职责: 验证聊天发送期间宿主卸载后，不执行依赖 Widget 生命周期的发送收尾。
// 关联文件:
//   lib/shared/widgets/ai/chat/chat_send_completion_guard.dart
//   lib/mobile/pages/novel_chat_page.dart
//   lib/desktop/widgets/ai/chat/runtime.dart

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/ai/session_commands.dart';
import 'package:reveric/shared/widgets/ai/chat/chat_send_completion_guard.dart';

void main() {
  testWidgets('发送期间宿主卸载后跳过 UI 收尾', (tester) async {
    final sendCompleter = Completer<SubmitOutcome>();
    late BuildContext hostContext;
    var mountedCompletionCalled = false;
    var unmountedCompletionCalled = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            hostContext = context;
            return const SizedBox();
          },
        ),
      ),
    );

    await runChatSendWithMountedCompletion(
      context: hostContext,
      send: () async => const SubmitStarted('turn'),
      onMounted: () => mountedCompletionCalled = true,
    );
    expect(mountedCompletionCalled, isTrue, reason: '宿主存活时仍须执行模型选择等发送收尾');

    for (final outcome in const [
      SubmitQueueFull(),
      SubmitRejected('model_unavailable'),
    ]) {
      await runChatSendWithMountedCompletion(
        context: hostContext,
        send: () async => outcome,
        onMounted: () => fail('未接收输入时应保留暂存的模型选择'),
      );
    }

    final completion = runChatSendWithMountedCompletion(
      context: hostContext,
      send: () => sendCompleter.future,
      onMounted: () => unmountedCompletionCalled = true,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    sendCompleter.complete(const SubmitQueued('queued'));
    await completion;

    expect(
      unmountedCompletionCalled,
      isFalse,
      reason: '宿主卸载后不得继续读取 WidgetRef 或更新 Hook 状态',
    );
  });
}
