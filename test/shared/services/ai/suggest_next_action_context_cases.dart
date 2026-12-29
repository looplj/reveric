// 职责: 验证下一步建议的收尾条件、消息交付和工具历史回放。
// 关联文件:
//   lib/shared/services/ai/chat_turn_completion_hook.dart
//   lib/shared/services/ai/agent_message_mapping.dart
//   lib/shared/models/ai_message_block.dart
//   lib/shared/services/ai/tools.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/agent/agent.dart';
import 'package:reveric/shared/agent/agent_event.dart';
import 'package:reveric/shared/agent/client.dart';
import 'package:reveric/shared/agent/fake_agent.dart';
import 'package:reveric/shared/agent/message.dart';
import 'package:reveric/shared/models/ai_chat_models.dart';
import 'package:reveric/shared/services/ai/agent_message_mapping.dart';
import 'package:reveric/shared/services/ai/chat_turn_completion_hook.dart';
import 'package:reveric/shared/services/ai/tools.dart'
    show suggestNextActionToolName;

void main() {
  group('SuggestNextAction 收尾', () {
    const suggestion = ToolCall(
      callId: 's',
      toolName: suggestNextActionToolName,
      arguments: {},
    );
    const read = ToolCall(callId: 'r', toolName: 'Read', arguments: {});
    const answer = FakeProviderClientResponse.toolCalls([
      suggestion,
    ], text: 'Answer');

    for (final (scenario, first) in [
      ('no text', const FakeProviderClientResponse.toolCalls([suggestion])),
      ('failed', answer),
      ('without chat hook', answer),
      (
        'incomplete sibling call',
        FakeProviderClientResponse.events([
          TextDelta('Answer'),
          ToolCallDelta(
            callId: 's',
            toolName: suggestNextActionToolName,
            arguments: {},
          ),
          ToolCallDelta(
            callId: 'r',
            toolName: 'Read',
            arguments: {},
            isPartial: true,
          ),
          StreamComplete(finishReason: StreamFinishReason.stop),
        ]),
      ),
      (
        'mixed',
        const FakeProviderClientResponse.toolCalls([
          read,
          suggestion,
        ], text: 'Answer'),
      ),
      (
        'ordinary tool',
        const FakeProviderClientResponse.toolCalls([read], text: 'Answer'),
      ),
      (
        'truncated',
        FakeProviderClientResponse.events([
          TextDelta('Partial'),
          ToolCallDelta(
            callId: 's',
            toolName: suggestNextActionToolName,
            arguments: {},
          ),
          StreamComplete(finishReason: StreamFinishReason.length),
        ]),
      ),
    ]) {
      test('continues for $scenario', () async {
        final client = FakeProviderClient(
          responses: [
            first,
            const FakeProviderClientResponse.text('Final answer'),
          ],
        );
        final dispatcher = FakeAgentToolDispatcher.withResults(
          results: {
            suggestNextActionToolName: {'ok': scenario != 'failed'},
            'Read': {'ok': true},
          },
        );
        final agent = FakeAgent.create(
          client: client,
          toolManager: dispatcher,
          hooks: [
            if (scenario != 'without chat hook') const ChatTurnCompletionHook(),
          ],
        );
        final events = await agent.process('Start').toList();
        expect(client.streamCallCount, 2);
        expect(events.whereType<AgentDone>().single.finalText, 'Final answer');
      });
    }

    for (final source in [
      'queued user',
      'completion',
      'inbox',
      'steering',
      'cancel',
    ]) {
      test('respects $source during suggestion delivery', () async {
        final client = FakeProviderClient(
          responses: const [answer, FakeProviderClientResponse.text('Handled')],
        );
        final agent = FakeAgent.create(
          client: client,
          hooks: const [ChatTurnCompletionHook()],
        );
        final inbox = AgentMessageInbox();
        final pending = <AgentMessage>[];
        final input = AgentMessage.user(id: 'next', content: 'next');
        final events = <AgentEvent>[];
        await for (final event in agent.process(
          'Start',
          inbox: inbox,
          takeCompletionMessages: () {
            final messages = pending.toList();
            pending.clear();
            return messages;
          },
        )) {
          events.add(event);
          if (event is AgentToolCallResult) {
            switch (source) {
              case 'queued user':
                agent.stageNextTurn(input.id, input, taskText: input.content);
              case 'completion':
                pending.add(input);
              case 'inbox':
                expect(inbox.add(input), isTrue);
              case 'steering':
                agent.steer(input);
              case 'cancel':
                agent.cancel();
            }
          }
        }
        expect(events.whereType<AgentEnd>(), hasLength(1));
        if (source == 'cancel') {
          expect(events.whereType<AgentCancelled>(), hasLength(1));
          expect(events.whereType<AgentDone>(), isEmpty);
          expect(client.streamCallCount, 1);
        } else {
          expect(events.whereType<AgentDone>().single.finalText, 'Handled');
          expect(client.streamCallCount, 2);
          expect(
            client.capturedStreamRequests.last.messages.where(
              (m) => m.id == input.id,
            ),
            hasLength(1),
          );
        }
      });
    }
  });

  group('SuggestNextAction 上下文', () {
    test('tool_use 与 tool_result 成对保留，模型看得见自己挂过什么', () {
      final message = AiMessage.assistant(
        id: 'assistant_1',
        content: '这一章写完了。',
        blocks: const [
          AiToolCallBlock(
            id: 'block_suggest_1',
            callId: 'call_suggest_1',
            toolName: suggestNextActionToolName,
            arguments: {
              'suggestions': [
                {'kind': 'prompt', 'label': '核对时间线', 'prompt': '核对第 3 章'},
              ],
            },
            status: AiToolCallStatus.success,
            result: {'ok': true},
          ),
          AiSuggestNextActionBlock(
            id: 'suggest_call_suggest_1',
            callId: 'call_suggest_1',
            suggestions: [
              {
                'id': 's0',
                'kind': 'prompt',
                'label': '核对时间线',
                'prompt': '核对第 3 章',
              },
            ],
          ),
        ],
      );

      final converted = convertAiMessageToAgentMessagesForModel(message);

      final toolCalls = converted
          .expand((m) => m.blocks)
          .whereType<ToolCallBlock>()
          .toList();
      final toolResultIds = converted
          .expand((m) => m.blocks)
          .whereType<ToolResultBlock>()
          .map((b) => b.toolCallId)
          .toList();

      expect(toolCalls.map((b) => b.callId), ['call_suggest_1']);
      expect(
        toolCalls.single.toolName,
        suggestNextActionToolName,
        reason: '与其他工具一视同仁地进上下文',
      );
      expect(toolResultIds, [
        'call_suggest_1',
      ], reason: 'tool_result 必须与 tool_use 成对，否则 API 报孤儿 tool_use');
      // 正文仍然进上下文。
      expect(converted.first.content, '这一章写完了。');
    });

    test('AiSuggestNextActionBlock 是 UI 投影，不重复进上下文', () {
      final message = AiMessage.assistant(
        id: 'assistant_2',
        content: '',
        blocks: const [
          AiSuggestNextActionBlock(
            id: 'suggest_orphan',
            callId: 'call_orphan',
            suggestions: [
              {
                'id': 's0',
                'kind': 'prompt',
                'label': '核对时间线',
                'prompt': '核对第 3 章',
              },
            ],
          ),
        ],
      );

      final converted = convertAiMessageToAgentMessagesForModel(message);

      expect(
        converted.expand((m) => m.blocks),
        isEmpty,
        reason: '裁决后的展示块与 tool_use 内容重复，只留 tool_use 一份',
      );
    });
  });
}
