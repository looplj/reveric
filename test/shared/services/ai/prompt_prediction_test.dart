// 职责: 验证预测使用实际请求前缀、工具配对与思考配置，且不影响主对话。
// 关联文件:
//   lib/shared/agent/agent.dart
//   lib/shared/services/ai/chat.dart
//   lib/shared/widgets/ai/chat/prompt_prediction.dart
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/agent/agent_config.dart';
import 'package:reveric/shared/agent/agent_event.dart';
import 'package:reveric/shared/agent/agent_hook.dart';
import 'package:reveric/shared/agent/agent_tool_dispatcher.dart' show ToolDef;
import 'package:reveric/shared/agent/client.dart';
import 'package:reveric/shared/agent/client/anthropic_client.dart';
import 'package:reveric/shared/agent/fake_agent.dart';
import 'package:reveric/shared/agent/message.dart';
import 'package:reveric/shared/services/ai/chat.dart';
import 'package:reveric/shared/services/ai/prompt_template.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/heuristic/chat_next_action.dart';
import 'package:reveric/shared/widgets/ai/chat/prompt_prediction.dart';

class _RequestHook extends AgentHook {
  @override
  HookAction<BeforeLLMContext> beforeLLM(BeforeLLMContext ctx) =>
      HookAction.mutate(
        BeforeLLMContext(
          messages: [
            ctx.messages.first.copyWith(content: 'dynamic system'),
            ...ctx.messages.skip(1),
          ],
          tools: ctx.tools.reversed.toList(),
        ),
      );
}

class _UsageHook extends AgentHook {
  AiUsage? usage;
  @override
  HookAction<AgentRoundResult> afterLLM(AgentRoundResult round) {
    usage = round.usage;
    return const HookAction.proceed();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(PromptTemplateService.loadAll);
  const reply =
      '{"suggestions":[{"label":"续写","kind":"prompt","prompt":"继续"},'
      '{"label":"打开","kind":"work","work_id":"w"},'
      '{"label":"讨论","kind":"feature","feature":"ai_council","seed":"结局"}]}';
  const config = AgentConfig(
    reasoningEffort: 'high',
    reasoningBudget: 30000,
    maxTokens: 40000,
    sessionId: 'same-session',
  );
  test(
    'Anthropic serialized prediction retains cache, tools and thinking budget',
    () async {
      final bodies = <Map<String, dynamic>>[];
      AnthropicClient client() => AnthropicClient(
        apiKey: 'test',
        model: 'claude-test',
        cacheKeyUserId: 'user',
        streamHttpClientFactory: () => MockClient.streaming((
          request,
          stream,
        ) async {
          bodies.add(
            jsonDecode(await utf8.decodeStream(stream)) as Map<String, dynamic>,
          );
          final events =
              'event: content_block_delta\n'
              'data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":${jsonEncode(reply)}}}\n\n'
              'event: message_stop\ndata: {"type":"message_stop"}\n\n';
          return http.StreamedResponse(
            Stream.value(utf8.encode(events)),
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }),
      );
      final messages = [
        AgentMessage.system(id: 'sys', content: 'System'),
        AgentMessage.user(id: 'u', content: 'Write'),
      ];
      const tools = [
        ToolDef(
          name: 'Read',
          description: 'Read',
          inputSchema: {'type': 'object'},
        ),
      ];
      await client()
          .chatStream(messages: messages, tools: tools, options: config)
          .drain<void>();
      final snapshot = AgentRequestSnapshot(
        messages: [
          ...messages,
          AgentMessage.assistant(id: 'a', content: 'Next'),
        ],
        tools: tools,
        options: config,
      );
      expect(
        await AiClient.sampleNextActions(client(), snapshot, []),
        hasLength(3),
      );
      expect(bodies, hasLength(2));
      final main = bodies.first;
      final predicted = bodies.last;
      expect(main['thinking']['budget_tokens'], 30000);
      expect(main['cache_control'], {'type': 'ephemeral'});
      expect(main['tools'], isNotEmpty);
      final prefix = main.remove('messages') as List;
      final extended = predicted.remove('messages') as List;
      expect(extended, hasLength(prefix.length + 2));
      // 逐字比较 JSON，连工具与字段的排列顺序也要保持一致。
      expect(
        jsonEncode(extended.sublist(0, prefix.length)),
        jsonEncode(prefix),
      );
      expect(jsonEncode(predicted), jsonEncode(main));
    },
  );

  test(
    'prediction keeps final request prefix and signed tool exchange isolated',
    () async {
      final main = FakeProviderClient(
        responses: const [
          FakeProviderClientResponse.toolCalls([
            ToolCall(callId: 'r', toolName: 'Read', arguments: {}),
          ]),
          FakeProviderClientResponse.text(
            'Answer',
            thinking: 'thought',
            signature: 'signed',
          ),
          FakeProviderClientResponse.text('Next'),
        ],
      );
      final tools = FakeAgentToolDispatcher.withResults(
        results: {
          'Read': {'ok': true},
          'Write': {'ok': true},
        },
      );
      final agent = FakeAgent.create(
        client: main,
        config: config,
        toolManager: tools,
        hooks: [_RequestHook()],
      );
      final snapshots = <AgentRequestSnapshot>[];
      await agent.process('Start', onFinalRequest: snapshots.add).drain<void>();
      expect(main.streamCallCount, 2);
      final prefix = main.capturedStreamRequests.last;
      final history = agent.conversation;
      const usage = AiUsage(
        inputTokens: 10000,
        cacheReadTokens: 9500,
        reasoningTokens: 12,
      );
      final hook = _UsageHook();
      final sample = FakeProviderClient(
        responses: const [FakeProviderClientResponse.text(reply, usage: usage)],
      );
      final actions = await AiClient.sampleNextActions(
        sample,
        snapshots.single,
        [hook],
      );
      expect(actions, hasLength(3));
      expect((actions.first.target as PromptActionTarget).prompt, '继续');
      expect((actions[1].target as WorkActionTarget).workId, 'w');
      expect((actions.last.target as FeatureActionTarget).seedText, '结局');
      final canvas = await AiClient.sampleNextActions(
        FakeProviderClient(
          responses: const [FakeProviderClientResponse.text(reply)],
        ),
        snapshots.single,
        [],
        contentKind: contentKindCanvas,
      );
      expect(canvas, hasLength(2));
      expect(hook.usage, same(usage));
      final request = sample.capturedStreamRequests.single;
      expect(request.options, same(prefix.options));
      expect(request.tools, orderedEquals(prefix.tools!));
      expect(
        request.messages.take(prefix.messages.length),
        orderedEquals(prefix.messages),
      );
      expect(request.messages.first.content, 'dynamic system');
      final suffix = request.messages.skip(prefix.messages.length).toList();
      expect(suffix, hasLength(2));
      expect(suffix.first.content, 'Answer');
      expect(
        suffix.first.blocks.whereType<ThinkingBlock>().single.signature,
        'signed',
      );
      expect(
        (prefix.messages.last.blocks.single as ToolResultBlock).toolCallId,
        'r',
      );
      expect(suffix.last.role, AgentMessageRole.user);
      expect(agent.conversation, orderedEquals(history));
      await agent.process('Real reply').drain<void>();
      expect(
        main.capturedStreamRequests.last.messages.map((m) => m.content),
        isNot(contains(anyOf(suffix.last.content, '继续'))),
      );
      expect(tools.capturedCalls, hasLength(1));
    },
  );

  test(
    'non-text, truncated, empty and incomplete predictions are ignored without retry',
    () async {
      final snapshot = AgentRequestSnapshot(
        messages: const [],
        tools: const [],
        options: config,
      );
      for (final events in [
        [
          TextDelta(reply),
          ToolCallDelta(callId: '1', toolName: 'Edit', arguments: {}),
          StreamComplete(),
        ],
        [
          TextDelta(reply),
          StreamComplete(finishReason: StreamFinishReason.length),
        ],
        [TextDelta('...'), StreamComplete()],
        [TextDelta('{invalid}'), StreamComplete()],
        [TextDelta('{"suggestions":[]}'), StreamComplete()],
        [StreamComplete()],
        [TextDelta(reply)],
        [TextDelta(reply), StreamCancelled()],
      ]) {
        final client = FakeProviderClient(
          responses: [FakeProviderClientResponse.events(events)],
        );
        expect(await AiClient.sampleNextActions(client, snapshot, []), isEmpty);
        expect(client.streamCallCount, 1);
      }
    },
  );

  test(
    'Tab inserts only into an empty draft and Escape consumes without insertion',
    () {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      var current = true;
      final prediction = ComposerPrediction(
        'Continue',
        isCurrent: () => current,
        dismiss: () {
          current = false;
          return true;
        },
      );
      const tab = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.tab,
        logicalKey: LogicalKeyboardKey.tab,
        timeStamp: Duration.zero,
      );
      const escape = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.escape,
        logicalKey: LogicalKeyboardKey.escape,
        timeStamp: Duration.zero,
      );
      controller.value = const TextEditingValue(
        text: 'zh',
        composing: TextRange(start: 0, end: 2),
      );
      expect(prediction.handleKey(tab, controller), isFalse);
      expect(controller.value.composing.isCollapsed, isFalse);
      controller.clear();
      expect(prediction.handleKey(tab, controller), isTrue);
      expect(controller.text, 'Continue');
      controller.clear();
      expect(prediction.handleKey(tab, controller), isTrue);
      controller.clear();
      expect(prediction.handleKey(escape, controller), isTrue);
      expect(prediction.handleKey(tab, controller), isFalse);
      expect(controller.text, isEmpty);
    },
  );
}
