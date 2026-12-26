// 职责: 验证 active 延迟加载、空值、刷新、显式选择和作品切换的会话绑定。
// 关联文件:
//   lib/desktop/widgets/ai/chat/session_binding.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/desktop/widgets/ai/chat/session_binding.dart';
import 'package:reveric/desktop/widgets/ai/chat/state.dart';
import 'package:reveric/shared/models/queued_chat_message.dart';
import 'package:reveric/shared/models/work_ref.dart';

void main() {
  testWidgets(
    'loading never binds, null creates stable draft, refresh and late data preserve selection',
    (tester) async {
      Future<String> render({
        String work = 'a',
        String? selected,
        AsyncValue<String?> data = const AsyncLoading(),
        bool ready = true,
      }) async {
        await tester.pumpWidget(
          MaterialApp(
            home: _Binding(
              work: work,
              selected: selected,
              data: data,
              ready: ready,
            ),
          ),
        );
        return tester.widget<Text>(find.byType(Text)).data!;
      }

      expect(await render(), 'unresolved');
      expect(
        await render(
          data: AsyncError(StateError('read failed'), StackTrace.current),
        ),
        'unresolved',
      );
      expect(
        await render(data: const AsyncData('history_a'), ready: false),
        'unresolved',
      );
      expect(await render(data: const AsyncData('history_a')), 'history_a');
      expect(await render(), 'history_a');
      expect(await render(selected: 'history_b'), 'history_b');
      expect(
        await render(selected: 'history_b', data: const AsyncData('history_a')),
        'history_b',
      );
      expect(await render(work: 'b'), 'unresolved');
      final draft = await render(work: 'b', data: const AsyncData(null));
      expect(draft, startsWith('__new__'));
      expect(await render(work: 'b'), draft);
      expect(await render(work: 'b', data: const AsyncData('late_old')), draft);
      expect(
        await render(
          work: 'c',
          selected: 'explicit',
          data: const AsyncLoading(),
        ),
        'explicit',
      );
      // 换作品那一帧 selectedId 仍是上一部作品的会话（复位 effect 还没跑）：
      // 必须落到新作品的持久化 active，而不是被旧会话锁死。
      expect(
        await render(
          work: 'd',
          selected: 'explicit',
          data: const AsyncData('history_d'),
        ),
        'history_d',
      );
      expect(
        await render(work: 'd', data: const AsyncData('history_d')),
        'history_d',
      );
      expect(await render(work: 'd', selected: 'picked_d'), 'picked_d');
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  testWidgets(
    'switching sessions away and back replaces activePendingModelSelection without writing to disposed notifier',
    (tester) async {
      late AiChatPanelState captured;
      final sessionId = ValueNotifier<String?>('s1');
      addTearDown(sessionId.dispose);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: ValueListenableBuilder<String?>(
              valueListenable: sessionId,
              builder: (_, id, _) => _PanelStateHost(
                sessionId: id,
                onState: (state) => captured = state,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final initialNotifier = captured.pendingModelSelection;
      initialNotifier.value = const PendingChatModelSelection(
        providerId: 'p1',
        model: 'm2',
      );
      expect(
        identical(captured.activePendingModelSelection.value, initialNotifier),
        isTrue,
      );

      // Switch S1 -> S2 -> S1 on the same AiChatPanel Element.
      sessionId.value = 's2';
      await tester.pump();
      sessionId.value = 's1';
      await tester.pump();

      expect(captured.currentSession.value.sessionId, 's1');
      expect(
        identical(captured.activePendingModelSelection.value, initialNotifier),
        isFalse,
      );
      expect(captured.pendingModelSelection.value, isNull);
      captured.pendingModelSelection.value = const PendingChatModelSelection(
        providerId: 'p1',
        model: 'm3',
      );
      expect(captured.pendingModelSelection.value?.model, 'm3');
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}

class _PanelStateHost extends HookConsumerWidget {
  const _PanelStateHost({required this.sessionId, required this.onState});

  final String? sessionId;
  final ValueChanged<AiChatPanelState> onState;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = useAiChatPanelState(
      ref: ref,
      work: localWorkRef('w1'),
      activeSessionId: sessionId,
    );
    onState(state);
    return const SizedBox.shrink();
  }
}

class _Binding extends HookWidget {
  const _Binding({
    required this.work,
    required this.selected,
    required this.data,
    required this.ready,
  });
  final String work;
  final String? selected;
  final AsyncValue<String?> data;
  final bool ready;
  @override
  Widget build(BuildContext context) => Text(
    useResolvedChatSession(
          novelId: work,
          databasePath: '$work.sqlite',
          ready: ready,
          selectedId: selected,
          persisted: data,
        ) ??
        'unresolved',
  );
}
