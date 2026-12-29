// 职责: 验证未完成 Todo 的续跑、停止条件与每次 process 的快照。
// 关联文件:
//   lib/shared/agent/hooks/todo_continuation_hook.dart
//   lib/shared/agent/agent.dart
//   lib/shared/agent/fake_agent.dart
//   test/helpers/todo_fixture.dart

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/agent/agent_event.dart';
import 'package:reveric/shared/agent/agent_tool_dispatcher.dart';
import 'package:reveric/shared/agent/fake_agent.dart';
import 'package:reveric/shared/agent/hooks/todo_continuation_hook.dart';
import 'package:reveric/shared/agent/message.dart';
import 'package:reveric/shared/models/ask_user_models.dart';

import '../../../helpers/todo_fixture.dart';

void main() {
  group('TodoContinuationHook', () {
    late List<UnfinishedTodoSnapshot> snapshots;
    late TodoContinuationHook hook;

    setUp(() {
      snapshots = [];
      final todo = createTodo(
        content: 'Create the nodes',
        status: 'in_progress',
      );
      hook = TodoContinuationHook(
        loadTodos: () => [todo],
        onUnfinishedAtDone: snapshots.add,
      );
    });

    test(
      'allows two tool-free retries per process, even after a question',
      () async {
        final client = FakeProviderClient(
          responses: const [FakeProviderClientResponse.text('要先确认主角的名字吗？')],
        );
        final agent = FakeAgent.create(client: client, hooks: [hook]);

        for (var run = 1; run <= 2; run++) {
          snapshots.clear();
          final events = await agent.process('start task').toList();

          expect(events.whereType<AgentFollowUpApplied>(), hasLength(2));
          expect(events.whereType<AgentDone>(), hasLength(1));
          expect(client.streamCallCount, 3 * run);
          final remind =
              client.capturedStreamRequests.last.messages.last.content;
          expect(
            remind,
            startsWith("<system-remind type='todo_continuation'>"),
          );
          expect(remind, contains('Create the nodes'));
          expect(remind, contains('AskUser'));
          expect(snapshots.map((s) => s.decision), [
            TodoContinuationDecision.continued,
            TodoContinuationDecision.continued,
            TodoContinuationDecision.no_progress_limit_reached,
          ]);
          expect(snapshots.map((s) => s.consecutiveNoProgress), [0, 1, 2]);
          expect(snapshots.last.requestCount, 3);
          expect(snapshots.last.continuationCount, 2);
        }
      },
    );

    test(
      'user stop prevents a queued reminder from making another request',
      () async {
        final client = FakeProviderClient();
        final agent = FakeAgent.create(client: client, hooks: [hook]);
        final events = <AgentEvent>[];
        await for (final event in agent.process('start task')) {
          events.add(event);
          if (event is AgentFollowUpApplied) {
            agent.cancel();
          }
        }

        expect(events.whereType<AgentCancelled>(), hasLength(1));
        expect(events.whereType<AgentDone>(), isEmpty);
        expect(client.streamCallCount, 1);
      },
    );

    test('a tool between stops resets only the consecutive count', () async {
      final agent = FakeAgent.create(
        hooks: [hook],
        toolManager: FakeAgentToolDispatcher.withResults(
          results: {
            'Create': {'ok': true},
          },
        ),
        responses: const [
          FakeProviderClientResponse.text('我先创建节点。'),
          FakeProviderClientResponse.text('现在开始。'),
          FakeProviderClientResponse.toolCalls([
            ToolCall(callId: 'create', toolName: 'Create', arguments: {}),
          ]),
          FakeProviderClientResponse.text('我再创建下一个。'),
        ],
      );

      final events = await agent.process('start task').toList();

      expect(events.whereType<AgentFollowUpApplied>(), hasLength(4));
      expect(snapshots.map((s) => s.consecutiveNoProgress), [0, 1, 0, 1, 2]);
      expect(snapshots.last.continuationCount, 4);
      expect(snapshots.last.toolCallCount, 1);
    });

    test('tool activity cannot bypass the eight-continuation cap', () async {
      final agent = FakeAgent.create(
        hooks: [hook],
        toolManager: FakeAgentToolDispatcher.withResults(
          results: {
            'Read': {'ok': true},
          },
        ),
        responder: (request) {
          final index = request.callIndex;
          if (index.isEven) {
            return const FakeProviderClientResponse.text('Next step.');
          }
          return FakeProviderClientResponse.toolCalls([
            ToolCall(
              callId: 'read_$index',
              toolName: 'Read',
              arguments: {'path': 'node_$index'},
            ),
          ]);
        },
      );

      final events = await agent.process('start task').toList();

      expect(events.whereType<AgentFollowUpApplied>(), hasLength(8));
      expect(events.whereType<AgentDone>(), hasLength(1));
      expect(snapshots.last.decision, TodoContinuationDecision.limit_reached);
      expect(snapshots.last.continuationCount, 8);
      expect(snapshots.last.consecutiveNoProgress, 0);
      expect(snapshots.last.toolCallCount, 8);
    });

    test('waits for AskUser and stops when the work is complete', () async {
      final asked = Completer<void>();
      final answer = Completer<Map<String, dynamic>>();
      var finished = false;
      final client = FakeProviderClient(
        responses: const [
          FakeProviderClientResponse.text('要创建哪个节点？'),
          FakeProviderClientResponse.toolCalls([
            ToolCall(callId: 'ask', toolName: 'AskUser', arguments: {}),
          ]),
          FakeProviderClientResponse.text('我先创建节点。'),
          FakeProviderClientResponse.toolCalls([
            ToolCall(callId: 'create', toolName: 'Create', arguments: {}),
          ]),
          FakeProviderClientResponse.text('Done.'),
        ],
      );
      final agent = FakeAgent.create(
        client: client,
        toolManager: FakeAgentToolDispatcher(
          tools: {
            'AskUser': FakeAgentTool(
              def: const ToolDef(
                name: 'AskUser',
                description: '',
                inputSchema: {},
              ),
              handler: (_, _) {
                asked.complete();
                return answer.future;
              },
            ),
            'Create': FakeAgentTool(
              def: const ToolDef(
                name: 'Create',
                description: '',
                inputSchema: {},
              ),
              handler: (_, _) {
                finished = true;
                return {'ok': true};
              },
            ),
          },
        ),
        hooks: [
          TodoContinuationHook(
            loadTodos: () => [
              createTodo(
                content: 'Create',
                status: finished ? 'completed' : 'pending',
              ),
            ],
            onUnfinishedAtDone: snapshots.add,
          ),
        ],
      );
      final result = agent.process('start task').toList();
      await asked.future;
      expect(client.streamCallCount, 2);
      expect(snapshots, hasLength(1));
      answer.complete({
        'ok': true,
        'answers': [
          {'answer': '第一项'},
        ],
      });

      final events = await result;
      expect(events.whereType<AgentDone>().single.finalText, 'Done.');
      expect(events.whereType<AgentFollowUpApplied>(), hasLength(2));
      expect(client.streamCallCount, 5);
      expect(finished, isTrue);
    });

    for (final result in [
      const AskUserResult(ok: false, cancelled: true),
      AskUserResult.timeout(const [
        AskUserQuestion(
          id: 'q',
          question: 'Choose',
          options: [AskUserOption(label: 'wait', recommended: true)],
        ),
      ]),
    ]) {
      test(
        'no extra reminder after AskUser ${result.resolution?.name ?? 'cancel'}',
        () async {
          final agent = FakeAgent.create(
            hooks: [hook],
            toolManager: FakeAgentToolDispatcher.withResults(
              results: {'AskUser': result.toJson()},
            ),
            responses: const [
              FakeProviderClientResponse.toolCalls([
                ToolCall(callId: 'ask', toolName: 'AskUser', arguments: {}),
              ]),
              FakeProviderClientResponse.text('Waiting.'),
            ],
          );

          final events = await agent.process('start task').toList();

          expect(events.whereType<AgentFollowUpApplied>(), isEmpty);
          expect(events.whereType<AgentDone>().single.finalText, 'Waiting.');
          expect(
            snapshots.single.decision,
            TodoContinuationDecision.ask_user_unanswered,
          );
        },
      );
    }

    test('reports a snapshot without continuing when disabled', () async {
      final client = FakeProviderClient();
      final agent = FakeAgent.create(
        client: client,
        hooks: [
          TodoContinuationHook(
            enabled: false,
            loadTodos: () => [
              createTodo(content: 'Draft', status: 'in_progress'),
              createTodo(content: 'Review', status: 'pending'),
              createTodo(content: 'Outline', status: 'completed'),
              createTodo(content: 'Skipped', status: 'cancelled'),
            ],
            onUnfinishedAtDone: snapshots.add,
          ),
        ],
      );

      final events = await agent.process('start task').toList();

      expect(events.whereType<AgentFollowUpApplied>(), isEmpty);
      expect(client.streamCallCount, 1);
      expect(snapshots.single.toTraceJson(), {
        'total': 4,
        'unfinished': 2,
        'pending': 1,
        'in_progress': 1,
        'ends_with_question': false,
        'continuation_count': 0,
        'consecutive_no_progress': 0,
        'decision': 'disabled',
      });
      expect(snapshots.single.requestCount, 1);
    });

    test('does nothing when all todos are completed or cancelled', () async {
      final agent = FakeAgent.create(
        hooks: [
          TodoContinuationHook(
            loadTodos: () => [
              createTodo(content: 'Finished', status: 'completed'),
              createTodo(content: 'Skipped', status: 'cancelled'),
            ],
            onUnfinishedAtDone: snapshots.add,
          ),
        ],
      );

      final events = await agent.process('start task').toList();

      expect(events.whereType<AgentFollowUpApplied>(), isEmpty);
      expect(events.whereType<AgentDone>(), hasLength(1));
      expect(snapshots, isEmpty);
    });
  });
}
