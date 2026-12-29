// 职责: 验证上下文压缩在模型窗口使用到 80% 时触发，避免请求体先超过网关上限
// 关联文件:
//   lib/shared/agent/agent_context_manager.dart
//   lib/shared/models/models_catalog.dart
//   lib/shared/services/ai/chat_turn_runner.dart
//   lib/shared/services/ai/spawn_agent_handler.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/agent/agent_context_manager.dart';
import 'package:reveric/shared/agent/client.dart';
import 'package:reveric/shared/agent/message.dart';
import 'package:reveric/shared/agent/token_estimator.dart';
import 'package:reveric/shared/models/models_catalog.dart';

void main() {
  test('unknown models use a 200K default context window', () {
    expect(defaultContextTokenLimit, 200000);
    expect(compactThresholdForContextLimit(defaultContextTokenLimit), 160000);
  });

  test('caps large context windows at 400K while keeping 80% below 500K', () {
    expect(compactThresholdForContextLimit(128000), 102400);
    expect(compactThresholdForContextLimit(200000), 160000);
    expect(compactThresholdForContextLimit(256000), 204800);
    expect(compactThresholdForContextLimit(500000), 400000);
    expect(compactThresholdForContextLimit(640000), 400000);

    final deepseekContext = lookupCatalogLimit('deepseek-v4-flash')!.context!;
    expect(
      compactThresholdForContextLimit(deepseekContext),
      maxCompactThresholdTokens,
    );
  });

  test(
    'blank compaction result preserves the complete context snapshot',
    () async {
      final manager = SmartAgentContextManager(compactThreshold: 1)
        ..setMessages([
          AgentMessage.user(id: 'old_user', content: 'old request'),
          AgentMessage.assistant(id: 'old_assistant', content: 'old answer'),
          AgentMessage.user(id: 'current_user', content: 'current request'),
        ])
        ..summarizer =
            ({required messages, previousSummary, cancellationToken}) async =>
                '   ';
      final before = manager.snapshot();

      await expectLater(
        manager.compact(taskText: 'current request'),
        throwsA(isA<StateError>()),
      );

      final after = manager.snapshot();
      expect(after.messages, before.messages);
      expect(after.summary, before.summary);
      expect(after.compactionCount, before.compactionCount);
      expect(manager.shouldCompact(systemPromptTokens: 0), isFalse);

      manager.resetTurnState();
      expect(manager.shouldCompact(systemPromptTokens: 0), isTrue);
    },
  );

  test(
    'summarizer exception preserves messages and compaction count',
    () async {
      final manager = SmartAgentContextManager(compactThreshold: 1)
        ..setMessages([
          AgentMessage.user(id: 'old_user', content: 'old request'),
          AgentMessage.assistant(id: 'old_assistant', content: 'old answer'),
          AgentMessage.user(id: 'current_user', content: 'current request'),
        ])
        ..summarizer =
            ({required messages, previousSummary, cancellationToken}) async {
              throw StateError('provider failed');
            };
      final before = manager.snapshot();

      await expectLater(
        manager.compact(taskText: 'current request'),
        throwsA(isA<StateError>()),
      );

      expect(manager.snapshot().messages, before.messages);
      expect(manager.snapshot().compactionCount, 0);
    },
  );

  test(
    'summarizer receives the full history including retained messages',
    () async {
      final history = [
        AgentMessage.user(
          id: 'very_old_user',
          content: List.filled(30, '旧').join(),
        ),
        AgentMessage.assistant(
          id: 'old_assistant',
          content: List.filled(30, '答').join(),
        ),
        AgentMessage.user(id: 'previous_user', content: '请保留这条用户原文'),
        AgentMessage.assistant(id: 'recent_assistant', content: '回应'),
        AgentMessage.user(id: 'current_user', content: '当前请求'),
      ];
      List<AgentMessage>? seenBySummarizer;
      final manager = SmartAgentContextManager(compactThreshold: 40)
        ..setMessages(history)
        ..summarizer =
            ({required messages, previousSummary, cancellationToken}) async {
              seenBySummarizer = messages;
              return '模型摘要';
            };

      await manager.compact(taskText: '当前请求');

      // Codex 式全量交接：摘要模型看到含保留段在内的完整历史。
      expect(
        seenBySummarizer!.map((message) => message.id),
        history.map((message) => message.id),
      );
      // 落回上下文的仍是摘要 + 保留段，历史总量确实被压缩。
      final rebuilt = await manager.buildMessages();
      expect(rebuilt.first.id, 'ctx_summary');
      expect(rebuilt.last.id, 'current_user');
      expect(rebuilt.length, lessThan(history.length + 1));
    },
  );

  test(
    'loaded supplement does not enter normal messages before compaction',
    () async {
      final manager = SmartAgentContextManager.fromSnapshot(
        snapshot: AgentContextSnapshot(
          summary: 'narrative summary',
          messages: [
            AgentMessage.user(id: 'retained_user', content: 'latest request'),
          ],
        ),
        summaryMaxChars: 8,
        contextSupplementProvider: () async => [
          AgentMessage.user(
            id: 'ctx_todos',
            content: '[当前结构化 Todo 真源]\n${List.filled(9000, 'x').join()}',
          ),
        ],
      );

      await manager.refreshContextSupplement();
      final supplement = manager.contextSupplementMessages;
      final messages = await manager.buildMessages();

      expect(identical(supplement, manager.contextSupplementMessages), isTrue);
      expect(messages.map((message) => message.id), [
        'ctx_summary',
        'retained_user',
      ]);
      expect(
        messages.map((message) => message.content).join('\n'),
        isNot(contains('[当前结构化 Todo 真源]')),
      );
      expect(
        manager.currentTokensEstimate(systemPromptTokens: 0),
        lessThan(2000),
      );
    },
  );

  test(
    'compaction appends compressed user messages before Todo context',
    () async {
      final manager =
          SmartAgentContextManager(
              compactThreshold: 40,
              contextSupplementProvider: () async => [
                AgentMessage.user(
                  id: 'ctx_todos',
                  content: '[当前结构化 Todo 真源]\n[]',
                ),
              ],
            )
            ..setMessages([
              AgentMessage.user(
                id: 'very_old_user',
                content: List.filled(30, '旧').join(),
              ),
              AgentMessage.assistant(
                id: 'old_assistant',
                content: List.filled(30, '答').join(),
              ),
              AgentMessage.user(id: 'previous_user', content: '请保留这条用户原文'),
              AgentMessage.user(
                id: 'runtime_remind',
                content: "<system-remind type='current_workspace_context' />",
                type: AgentMessageType.system_remind,
              ),
              AgentMessage.user(
                id: 'loop_hint_1',
                content: '[system] You are repeating the same tool call.',
                type: AgentMessageType.continuation,
              ),
              AgentMessage.assistant(id: 'recent_assistant', content: '回应'),
              AgentMessage.user(id: 'current_user', content: '当前请求'),
            ])
            ..summarizer =
                ({
                  required messages,
                  previousSummary,
                  cancellationToken,
                }) async =>
                    '模型摘要\n\n'
                    '[原始用户消息]\n'
                    '[{"id":"stale","content":"旧原文"}]\n\n'
                    '[当前结构化 Todo 真源]\n[]';

      await manager.compact(taskText: '当前请求');

      final messages = await manager.buildMessages();
      final summary = messages.first.content;
      final narrativeIndex = summary.indexOf('模型摘要');
      final originalIndex = summary.indexOf('[原始用户消息]');
      final todoIndex = summary.indexOf('[当前结构化 Todo 真源]');
      expect(narrativeIndex, greaterThanOrEqualTo(0));
      expect(originalIndex, greaterThan(narrativeIndex));
      expect(todoIndex, greaterThan(originalIndex));
      expect(summary, contains('请保留这条用户原文'));
      expect(summary, isNot(contains('旧原文')));
      expect(summary, isNot(contains("<system-remind type='")));
      expect(summary, isNot(contains('[system] You are repeating')));
      expect(summary, isNot(contains('当前请求')));
      expect(messages.map((message) => message.id), [
        'ctx_summary',
        'recent_assistant',
        'current_user',
      ]);
    },
  );

  test(
    'keeps complete recent user messages within a 2048 token budget',
    () async {
      final excludedFourth = List.filled(3, '甲').join();
      final includedFirst = List.filled(682, '乙').join();
      final includedSecond = List.filled(682, '丙').join();
      final includedThird = List.filled(682, '丁').join();
      final manager = SmartAgentContextManager(compactThreshold: 1000)
        ..setMessages([
          AgentMessage.user(id: 'excluded_fourth', content: excludedFourth),
          AgentMessage.assistant(id: 'answer_0', content: ''),
          AgentMessage.user(id: 'included_first', content: includedFirst),
          AgentMessage.assistant(id: 'answer_1', content: ''),
          AgentMessage.user(id: 'included_second', content: includedSecond),
          AgentMessage.assistant(id: 'answer_2', content: ''),
          AgentMessage.user(id: 'included_third', content: includedThird),
          AgentMessage.assistant(id: 'answer_3', content: ''),
          AgentMessage.user(id: 'current_user', content: '当'),
        ])
        ..summarizer =
            ({required messages, previousSummary, cancellationToken}) async =>
                '模型摘要';

      await manager.compact(taskText: '当');

      final summary = (await manager.buildMessages()).first.content;
      expect(summary, isNot(contains(excludedFourth)));
      expect(summary, contains(includedFirst));
      expect(summary, contains(includedSecond));
      expect(summary, contains(includedThird));
      expect(summary, isNot(contains('已截断')));
      expect(
        summary.indexOf(includedFirst),
        lessThan(summary.indexOf(includedSecond)),
      );
      expect(
        summary.indexOf(includedSecond),
        lessThan(summary.indexOf(includedThird)),
      );
      expect(
        estimateTextTokens(includedFirst) +
            estimateTextTokens(includedSecond) +
            estimateTextTokens(includedThird),
        2046,
      );
    },
  );

  test('usage baseline stays active with supplement provider and includes '
      'the generated assistant message', () {
    const usage = AiUsage(inputTokens: 120);
    const assistant = AgentMessage(
      id: 'assistant_with_usage',
      role: AgentMessageRole.assistant,
      content: '回答正文',
      blocks: [
        ThinkingBlock('思考内容'),
        ToolCallBlock(
          callId: 'call_1',
          toolName: 'TodoWrite',
          arguments: {'todos': '更新任务'},
        ),
      ],
      usage: usage,
    );
    const toolResult = AgentMessage(
      id: 'tool_result',
      role: AgentMessageRole.user,
      type: AgentMessageType.tool_result,
      blocks: [
        ToolResultBlock(
          toolCallId: 'call_1',
          toolName: 'TodoWrite',
          content: [TextBlock('任务已更新')],
        ),
      ],
    );
    final manager = SmartAgentContextManager.fromSnapshot(
      snapshot: const AgentContextSnapshot(
        summary: '压缩摘要',
        messages: [
          AgentMessage(
            id: 'user_before_usage',
            role: AgentMessageRole.user,
            content: '此前输入',
          ),
          assistant,
          toolResult,
        ],
      ),
      contextSupplementProvider: () async => const [],
    );

    expect(
      manager.currentTokensEstimate(systemPromptTokens: 999),
      usage.inputTokens + estimateAgentMessagesTokens([assistant, toolResult]),
    );
  });

  test('compaction reports tokens on the same basis as the trigger and '
      'records where it happened', () async {
    final history = [
      AgentMessage.user(id: 'old_user', content: List.filled(60, '旧').join()),
      AgentMessage.assistant(
        id: 'old_assistant',
        content: List.filled(60, '答').join(),
      ),
      AgentMessage.user(id: 'current_user', content: '当前请求'),
      AgentMessage.assistant(
        id: 'current_step',
        content: '第一步',
        usage: const AiUsage(inputTokens: 5000),
      ),
    ];
    final manager = SmartAgentContextManager(compactThreshold: 100)
      ..setMessages(history)
      ..summarizer =
          ({required messages, previousSummary, cancellationToken}) async =>
              '摘要';
    final triggerTokens = manager.currentTokensEstimate(
      systemPromptTokens: 300,
    );

    final outcome = await manager.compact(
      taskText: '当前请求',
      systemPromptTokens: 300,
    );

    // 触发基线来自上次真实 usage（含 system prompt 与工具定义），卡片要用同一口径。
    expect(outcome.tokensBefore, triggerTokens);
    final retained = manager.messages;
    final summary = manager.snapshot().summary!;
    expect(
      outcome.tokensBefore - outcome.tokensAfterEstimate,
      estimateAgentMessagesTokens(history) -
          estimateAgentMessagesTokens(retained) -
          estimateTextTokens(summary),
    );

    manager.addMessages([
      AgentMessage.assistant(id: 'after_compaction', content: '第二步'),
    ]);
    expect(manager.snapshot().lastCompactionMessageCount, retained.length);
  });

  test(
    'turn-start compaction drops completed history and keeps only last plain-text assistant plus pending user',
    () async {
      // 旧策略会按 35% 阈值把更早轮次也留作原文；
      // 新策略全量压缩已完成历史，只保留紧邻的 1 条纯文本 assistant（≤8K）+ 待回复 user。
      final history = [
        AgentMessage.user(id: 'old_user', content: '旧' * 20),
        AgentMessage.assistant(id: 'old_assistant', content: '答' * 20),
        AgentMessage.user(id: 'recent_user', content: '近' * 5),
        AgentMessage.assistant(id: 'recent_assistant', content: '回' * 5),
        AgentMessage.user(id: 'current_user', content: '当前请求'),
      ];
      final manager = SmartAgentContextManager(compactThreshold: 10000)
        ..setMessages(history)
        ..summarizer =
            ({required messages, previousSummary, cancellationToken}) async =>
                '全量摘要';

      final outcome = await manager.compact(taskText: '当前请求');

      expect(outcome.cutKind, CompactionCutKind.turnBoundary);
      expect(outcome.overflowCount, 3);
      expect(manager.messages.map((m) => m.id), [
        'recent_assistant',
        'current_user',
      ]);
      final rebuilt = await manager.buildMessages();
      expect(rebuilt.map((m) => m.id), [
        'ctx_summary',
        'recent_assistant',
        'current_user',
      ]);
      // 上一轮用户消息已进入 overflow，被 Codex 式原话保底收录进摘要。
      expect(rebuilt.first.content, contains('近' * 5));
    },
  );

  test(
    'turn-start compaction omits previous assistant when it exceeds 8K cap or has tool calls',
    () async {
      final oversized = SmartAgentContextManager(compactThreshold: 100000)
        ..setMessages([
          AgentMessage.user(id: 'u1', content: '写一章'),
          AgentMessage.assistant(
            id: 'a_huge',
            content: '字' * (maxRetainedLastAssistantTokens + 50),
          ),
          AgentMessage.user(id: 'u2', content: '把刚才那段改短'),
        ])
        ..summarizer =
            ({required messages, previousSummary, cancellationToken}) async =>
                '摘要';

      await oversized.compact(taskText: '把刚才那段改短');
      expect(oversized.messages.map((m) => m.id), ['u2']);

      final withToolCall = SmartAgentContextManager(compactThreshold: 100000)
        ..setMessages([
          AgentMessage.user(id: 'u1', content: '读第一章'),
          const AgentMessage(
            id: 'a_tool',
            role: AgentMessageRole.assistant,
            content: '我去读一下',
            blocks: [
              ToolCallBlock(
                callId: 'c1',
                toolName: 'Read',
                arguments: {'path': '/ch1'},
              ),
            ],
          ),
          AgentMessage.user(id: 'u2', content: '继续'),
        ])
        ..summarizer =
            ({required messages, previousSummary, cancellationToken}) async =>
                '摘要';

      await withToolCall.compact(taskText: '继续');
      expect(withToolCall.messages.map((m) => m.id), ['u2']);
    },
  );

  test(
    'mid-turn compaction keeps last assistant and unconsumed tool results with restate',
    () async {
      final history = [
        AgentMessage.user(id: 'u1', content: '请修改第 5 章'),
        const AgentMessage(
          id: 'a1',
          role: AgentMessageRole.assistant,
          blocks: [
            ToolCallBlock(
              callId: 'call_read',
              toolName: 'Read',
              arguments: {'path': '/chapters/ch_05'},
            ),
          ],
        ),
        const AgentMessage(
          id: 't1',
          role: AgentMessageRole.user,
          type: AgentMessageType.tool_result,
          blocks: [
            ToolResultBlock(
              toolCallId: 'call_read',
              toolName: 'Read',
              content: [TextBlock('第五章正文')],
            ),
          ],
        ),
      ];
      final manager = SmartAgentContextManager(compactThreshold: 1000)
        ..setMessages(history)
        ..summarizer =
            ({required messages, previousSummary, cancellationToken}) async =>
                '中途摘要';

      final outcome = await manager.compact(taskText: '请修改第 5 章');

      expect(outcome.cutKind, CompactionCutKind.intraTurn);
      expect(outcome.overflowCount, 1);
      expect(manager.messages.map((m) => m.id), ['ctx_restate_1', 'a1', 't1']);
      expect(manager.messages.first.content, contains('请修改第 5 章'));
    },
  );

  test(
    'continuation compaction keeps truncated assistant even above 8K plus continue remind',
    () async {
      final longPartial = '正' * (maxRetainedLastAssistantTokens + 200);
      final history = [
        AgentMessage.user(id: 'u1', content: '续写下一章'),
        AgentMessage.assistant(id: 'a_partial', content: longPartial),
        AgentMessage.user(
          id: 'auto_incomplete_continue_agent_run_1',
          type: AgentMessageType.continuation,
          content:
              "<system-remind type='incomplete_continue'>"
              '上一轮回复被截断了。请从断开的地方接着写，不要重复已经写过的内容。'
              '</system-remind>',
        ),
      ];
      final manager = SmartAgentContextManager(compactThreshold: 1000)
        ..setMessages(history)
        ..summarizer =
            ({required messages, previousSummary, cancellationToken}) async =>
                '续写摘要';

      final outcome = await manager.compact(taskText: '续写下一章');

      expect(outcome.cutKind, CompactionCutKind.intraTurn);
      expect(outcome.overflowCount, 1);
      expect(manager.messages.map((m) => m.id), [
        'ctx_restate_1',
        'a_partial',
        'auto_incomplete_continue_agent_run_1',
      ]);
      expect(manager.messages.first.type, AgentMessageType.restate);
      expect(manager.messages[1].content, longPartial);
    },
  );

  test(
    'new user turn compacts stale continuation remind while retaining pre-turn system reminds',
    () async {
      final history = [
        AgentMessage.user(id: 'u1', content: '旧任务'),
        AgentMessage.assistant(id: 'a_partial', content: '未完成的上一轮回复'),
        AgentMessage.user(
          id: 'loop_hint_1',
          content: '[system] Stop repeating the same tool call.',
          type: AgentMessageType.continuation,
        ),
        AgentMessage.user(
          id: 'workspace_remind',
          content: "<system-remind type='current_workspace_context' />",
          type: AgentMessageType.system_remind,
        ),
        AgentMessage.user(
          id: 'slash_skill',
          content: "<system-remind type='slash_skill_load' />",
          type: AgentMessageType.system_remind,
        ),
        AgentMessage.user(id: 'u2', content: '新回合指令'),
      ];
      final manager = SmartAgentContextManager(compactThreshold: 1000)
        ..setMessages(history)
        ..summarizer =
            ({required messages, previousSummary, cancellationToken}) async =>
                '新回合摘要';

      final outcome = await manager.compact(
        startsUserTurn: true,
        taskText: '新回合指令',
      );

      expect(outcome.cutKind, CompactionCutKind.turnBoundary);
      expect(outcome.overflowCount, 3);
      expect(manager.messages.map((m) => m.id), [
        'workspace_remind',
        'slash_skill',
        'u2',
      ]);
      final built = await manager.buildMessages();
      expect(built.first.content, contains('旧任务'));
      expect(built.first.content, isNot(contains('Stop repeating')));
      expect(
        built.any((m) => m.type == AgentMessageType.restate),
        isFalse,
      );
    },
  );

  group('purgeOldToolResults', () {
    test(
      'purges stale large tool results, preserves metadata, and resets usage baseline',
      () {
        final largeChapter = '章' * 1200;
        final recentChapter = '新' * 600;
        final manager =
            SmartAgentContextManager(
                compactThreshold: 2000,
                toolResultPurgeProtectTokens: 500,
                toolResultPurgeMinBlockTokens: 400,
                toolResultPurgeMinReclaimTokens: 300,
              )
              ..setMessages([
                AgentMessage.user(id: 'u1', content: '读第一章'),
                const AgentMessage(
                  id: 'a1',
                  role: AgentMessageRole.assistant,
                  blocks: [
                    ToolCallBlock(
                      callId: 'call_old',
                      toolName: 'Read',
                      arguments: {'path': '/chapters/ch_01'},
                    ),
                  ],
                ),
                AgentMessage(
                  id: 't1',
                  role: AgentMessageRole.user,
                  type: AgentMessageType.tool_result,
                  blocks: [
                    ToolResultBlock(
                      toolCallId: 'call_old',
                      toolName: 'Read',
                      isError: false,
                      payload: const {'ok': true, 'path': '/chapters/ch_01'},
                      content: [TextBlock(largeChapter)],
                    ),
                  ],
                ),
                AgentMessage.assistant(
                  id: 'a2',
                  content: '已阅读第一章',
                  usage: const AiUsage(inputTokens: 2400),
                ),
                AgentMessage.user(id: 'u2', content: '再读第二章'),
                const AgentMessage(
                  id: 'a3',
                  role: AgentMessageRole.assistant,
                  blocks: [
                    ToolCallBlock(
                      callId: 'call_recent',
                      toolName: 'Read',
                      arguments: {'path': '/chapters/ch_02'},
                    ),
                  ],
                ),
                AgentMessage(
                  id: 't2',
                  role: AgentMessageRole.user,
                  type: AgentMessageType.tool_result,
                  blocks: [
                    ToolResultBlock(
                      toolCallId: 'call_recent',
                      toolName: 'Read',
                      content: [TextBlock(recentChapter)],
                    ),
                  ],
                ),
              ])
              ..summarizer =
                  ({
                    required messages,
                    previousSummary,
                    cancellationToken,
                  }) async => 'summary';

        expect(manager.shouldCompact(systemPromptTokens: 100), isTrue);

        final outcome = manager.purgeOldToolResults(systemPromptTokens: 100);

        expect(outcome.purged, isTrue);
        expect(outcome.purgedCount, 1);
        expect(outcome.tokensAfterEstimate, lessThanOrEqualTo(2000));
        // 清理后旧 usage 基线失效，不再重复触发全量压缩。
        expect(manager.shouldCompact(systemPromptTokens: 100), isFalse);

        final oldBlock = manager.messages[2].blocks.single as ToolResultBlock;
        expect(oldBlock.toolCallId, 'call_old');
        expect(oldBlock.toolName, 'Read');
        expect(oldBlock.payload, const {'ok': true, 'path': '/chapters/ch_01'});
        final placeholder = (oldBlock.content.single as TextBlock).text;
        expect(placeholder, '[历史工具输出已清理]');
        expect(outcome.purgedToolCallIds, {'call_old'});

        // 当前未回应步骤的 tool_result 必须完整保留。
        final recentBlock =
            manager.messages[6].blocks.single as ToolResultBlock;
        expect((recentBlock.content.single as TextBlock).text, recentChapter);

        // 再次调用不会重复清理已替换的占位块。
        final second = manager.purgeOldToolResults(systemPromptTokens: 100);
        expect(second.purged, isFalse);
      },
    );

    test(
      'leaves history untouched when purging cannot bring tokens under threshold',
      () {
        final history = [
          AgentMessage.user(id: 'u1', content: '正' * 1500),
          const AgentMessage(
            id: 'a1',
            role: AgentMessageRole.assistant,
            blocks: [
              ToolCallBlock(
                callId: 'call_old',
                toolName: 'Read',
                arguments: {'path': '/chapters/ch_01'},
              ),
            ],
          ),
          AgentMessage(
            id: 't1',
            role: AgentMessageRole.user,
            type: AgentMessageType.tool_result,
            blocks: [
              ToolResultBlock(
                toolCallId: 'call_old',
                toolName: 'Read',
                content: [TextBlock('旧' * 600)],
              ),
            ],
          ),
          AgentMessage.assistant(id: 'a2', content: '答' * 800),
          AgentMessage.user(id: 'u2', content: '继续'),
        ];
        final manager = SmartAgentContextManager(
          compactThreshold: 2000,
          toolResultPurgeProtectTokens: 200,
          toolResultPurgeMinBlockTokens: 400,
          toolResultPurgeMinReclaimTokens: 300,
        )..setMessages(history);

        final outcome = manager.purgeOldToolResults(systemPromptTokens: 0);

        expect(outcome.purged, isFalse);
        expect(outcome.purgedCount, 0);
        // 清理不足以落回阈值时保持原历史不变，让后续摘要能读到完整内容并复用缓存。
        final block = manager.messages[2].blocks.single as ToolResultBlock;
        expect((block.content.single as TextBlock).text, '旧' * 600);
      },
    );
  });
}
