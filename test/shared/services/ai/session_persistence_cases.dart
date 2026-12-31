// 职责: 测试 AI 会话持久化服务 — 验证消息快照落库规则。
// 关联文件:
//   lib/shared/services/ai/session_persistence.dart
//   lib/shared/database/novel_content_database.dart
//   lib/shared/models/ai_chat_models.dart
//   lib/shared/agent/agent_context_manager.dart
//   lib/shared/services/ai/context_message_matcher.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import 'package:reveric/shared/services/ai/files/session_files.dart';
import 'package:reveric/shared/services/ai/files/attachments.dart';
import 'package:reveric/shared/services/ai/media/audio.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:drift/drift.dart'
    show BatchedStatements, QueryExecutor, QueryInterceptor;
import 'package:drift/native.dart';
import 'package:reveric/shared/services/ai/tool_operations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/agent/agent_context_manager.dart';
import 'package:reveric/shared/agent/client.dart' show AiUsage;
import 'package:reveric/shared/agent/message.dart';
import 'package:reveric/shared/agent/token_estimator.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/ai_chat_models.dart';
import 'package:reveric/shared/models/ai_session_mode.dart';
import 'package:reveric/shared/models/ask_user_models.dart';
import 'package:reveric/shared/services/ai/agent_message_mapping.dart';
import 'package:reveric/shared/services/ai/context_message_matcher.dart';
import 'package:reveric/shared/services/ai/session_persistence.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase appDb;
  late NovelContentDatabase novelDb;
  late AiSessionPersistenceService service;

  setUp(() {
    appDb = AppDatabase.forTest(NativeDatabase.memory());
    novelDb = NovelContentDatabase.forTest(NativeDatabase.memory());
    service = AiSessionPersistenceService(appDb, 'novel_1');
  });

  tearDown(() async {
    await novelDb.close();
    await appDb.close();
  });

  group('feedback context', () {
    test(
      'exports descendants once with full tools and run references',
      () async {
        await service.upsertSession(id: 'root', title: 'Write chapters');
        await service.upsertSession(
          id: 'writer',
          title: 'Writer',
          parentId: 'root',
          model: 'writer-model',
          agentSlug: 'writer',
          metadata: {'spawn_run_id': 'run_2', 'spawn_run_status': 'completed'},
        );
        await service.upsertSession(
          id: 'review',
          title: 'Review',
          parentId: 'writer',
        );
        await service.saveMessages(
          sessionId: 'root',
          novelDatabase: novelDb,
          messages: [
            for (final run in ['run_1', 'run_2'])
              AiMessage.assistant(
                id: 'spawn_$run',
                content: '',
                blocks: [
                  AiToolCallBlock(
                    id: 'block_$run',
                    callId: 'call_$run',
                    toolName: 'SpawnAgent',
                    arguments: {'task': run, 'session_id': 'writer'},
                    status: AiToolCallStatus.success,
                    result: {'session_id': 'writer', 'run_id': run},
                  ),
                ],
              ),
          ],
        );
        await service.saveMessages(
          sessionId: 'writer',
          novelDatabase: novelDb,
          messages: [
            AiMessage.assistant(
              id: 'writer_read',
              content: '',
              blocks: const [
                AiToolCallBlock(
                  id: 'read_block',
                  callId: 'read_call',
                  toolName: 'Read',
                  arguments: {
                    'path': 'chapters/one/content',
                    'offset': 20,
                    'limit': 5,
                  },
                  status: AiToolCallStatus.success,
                  result: {
                    'value': '完整正文片段',
                    'has_more': true,
                    'next_offset': 25,
                  },
                ),
              ],
            ),
          ],
        );

        final payload =
            jsonDecode(
                  jsonEncode(
                    await service.loadFeedbackContext(
                      sessionId: 'root',
                      novelDatabase: novelDb,
                    ),
                  ),
                )
                as Map<String, dynamic>;
        expect(payload['session_count'], 3);
        expect(payload['total_message_count'], 3);
        final children = (payload['sub_sessions'] as List)
            .cast<Map<String, dynamic>>();
        expect(children.map((s) => s['session_id']), ['writer', 'review']);
        expect(children.last['parent_session_id'], 'writer');
        expect(children.first['model'], 'writer-model');
        expect(children.first['metadata']['spawn_run_id'], 'run_2');
        final tool = children.first['messages'][0]['blocks'][0];
        expect(tool['arguments'], {
          'path': 'chapters/one/content',
          'offset': 20,
          'limit': 5,
        });
        expect(tool['result']['value'], '完整正文片段');
        expect(tool['result']['next_offset'], 25);
        expect(
          (payload['messages'] as List).map(
            (m) => m['blocks'][0]['result']['run_id'],
          ),
          ['run_1', 'run_2'],
        );
      },
    );

    test(
      'finds paginated children without spawn messages and excludes unrelated data',
      () async {
        await service.upsertSession(id: 'root', title: 'Compacted parent');
        for (var i = 0; i < 23; i++) {
          await service.upsertSession(
            id: 'child_$i',
            title: '$i',
            parentId: 'root',
          );
        }
        await service.upsertSession(
          id: 'unrelated',
          title: 'Other conversation',
        );
        await service.upsertSession(
          id: 'deleted',
          title: 'Deleted',
          parentId: 'root',
        );
        await appDb.aiChatSessionDao.softDelete('deleted', novelId: 'novel_1');
        await appDb.aiChatSessionDao.upsert(
          id: 'other_work',
          novelId: 'novel_2',
          title: 'Other work',
          parentId: 'root',
        );
        final payload = await service.loadFeedbackContext(
          sessionId: 'root',
          novelDatabase: novelDb,
        );
        final children = (payload['sub_sessions'] as List)
            .cast<Map<String, dynamic>>();
        expect(children.map((s) => s['session_id']).toSet(), {
          for (var i = 0; i < 23; i++) 'child_$i',
        });
        expect(payload['session_count'], 24);
      },
    );

    test(
      'marks unfinished records and terminates malformed parent cycles',
      () async {
        await service.upsertSession(
          id: 'root',
          title: 'Root',
          parentId: 'child',
        );
        await service.upsertSession(
          id: 'child',
          title: 'Running',
          parentId: 'root',
          metadata: {'spawn_run_status': 'running'},
        );
        await service.upsertSession(
          id: 'failed_save',
          title: 'Failed save',
          parentId: 'root',
          metadata: {
            'spawn_run_status': 'completed',
            'spawn_persistence_error_code': 'spawn_message_persistence_failed',
          },
        );
        final payload = await service.loadFeedbackContext(
          sessionId: 'root',
          novelDatabase: novelDb,
        );
        expect(payload['session_count'], 3);
        expect(payload['message_source'], 'persisted');
        expect(
          payload['incomplete_session_ids'],
          unorderedEquals(['child', 'failed_save']),
        );
      },
    );

    test(
      'fails instead of returning a partial package when a child cannot be read',
      () async {
        await service.upsertSession(id: 'root', title: 'Root');
        await service.upsertSession(
          id: 'broken',
          title: 'Broken',
          parentId: 'root',
        );
        final failing = _FeedbackReadFailurePersistence(appDb, 'novel_1');
        await expectLater(
          failing.loadFeedbackContext(
            sessionId: 'root',
            novelDatabase: novelDb,
          ),
          throwsStateError,
        );
        await expectLater(
          service.loadFeedbackContext(
            sessionId: 'missing',
            novelDatabase: novelDb,
          ),
          throwsStateError,
        );
      },
    );
  });

  test(
    'explicit selection reactivates cached history and invalid active pointers stay empty',
    () async {
      final sessions = AiSessionPersistenceService(
        appDb,
        'novel_1',
        novelContentDatabase: novelDb,
      );
      expect(
        effectiveAiChatSessionId(novelId: 'novel_1', activeId: null),
        isNull,
      );
      await sessions.createActiveSession(id: 'a', title: 'A');
      await sessions.createActiveSession(id: 'b', title: 'B');
      await sessions.activateSession('a');
      expect((await sessions.getPreferredSession())?.id, 'a');
      await sessions.createActiveSession(
        id: 'child',
        title: 'Child',
        parentId: 'a',
      );
      await sessions.activateSession('child');
      expect((await sessions.getPreferredSession())?.id, 'a');
      await sessions.activateSession('b', isCurrent: () => false);
      expect((await sessions.getPreferredSession())?.id, 'a');
      for (final id in ['child', 'missing']) {
        await novelDb.novelStateDao.setActiveChatSessionId(id);
        expect(await sessions.getPreferredSession(), isNull);
        expect(await sessions.watchActiveSessionId().first, isNull);
      }
    },
  );

  test(
    'late child operation patches its original record and stale saves retain terminal summary',
    () async {
      final registry = ToolOperationRegistry();
      final operation = ToolOperationRecord(
        runId: 'run',
        ownerSessionId: 'parent',
        sourceSessionId: 'child',
        sourceTurnId: 'turn',
        callId: 'call',
        workId: 'novel_1',
        kind: 'editing.preview',
        targetPath: '/editings/one',
        background: true,
        createdAt: DateTime.now(),
        status: ToolOperationStatus.running,
      );
      registry.records[operation.runId] = operation;
      final persistence = AiSessionPersistenceService(
        appDb,
        'novel_1',
        novelContentDatabase: novelDb,
        operationRecords: registry.forSession,
      );
      final message = AiMessage.assistant(
        id: 'assistant',
        content: '',
        blocks: const [
          AiToolCallBlock(
            id: 'block',
            callId: 'call',
            toolName: 'Run',
            arguments: {},
            status: AiToolCallStatus.success,
            result: {'ok': true, 'run_id': 'run'},
          ),
        ],
      );
      await persistence.saveMessages(
        sessionId: 'child',
        messages: [message],
        novelDatabase: novelDb,
      );
      await persistence.saveMessages(
        sessionId: 'other',
        messages: [AiMessage.user(id: 'other', content: 'unrelated')],
        novelDatabase: novelDb,
      );
      operation.status = ToolOperationStatus.completed;
      operation.result = {
        'ok': true,
        'files': ['preview.mp4'],
      };
      await persistence.saveToolOperation(operation);
      Future<Map<String, dynamic>> snapshot() async {
        final row = (await novelDb.aiChatMessageDao.getBySession(
          'child',
        )).single;
        return ((row.blocks!.single as AiToolCallBlock).metadata!['operations']
                    as List)
                .single
            as Map<String, dynamic>;
      }

      expect((await snapshot())['status'], 'completed');
      expect((await snapshot())['result'], operation.result);
      await persistence.saveMessages(
        sessionId: 'child',
        messages: [message],
        novelDatabase: novelDb,
      );
      expect((await snapshot())['status'], 'completed');
      operation.status = ToolOperationStatus.running;
      await persistence.saveMessages(
        sessionId: 'child',
        messages: [message],
        novelDatabase: novelDb,
      );
      registry.records.clear();
      final recovered = await persistence.loadSessionMessages(
        sessionId: 'child',
        novelDatabase: novelDb,
      );
      final recoveredSnapshot =
          ((recovered.messages.single.blocks.single as AiToolCallBlock)
                          .metadata!['operations']
                      as List)
                  .single
              as Map;
      expect(recoveredSnapshot['status'], 'interrupted');
      expect((recoveredSnapshot['result'] as Map)['error_code'], 'interrupted');
      expect(
        (await novelDb.aiChatMessageDao.getBySession('other')).single.content,
        'unrelated',
      );
    },
  );

  test('a long live session sends only changed rows to the writer', () async {
    final counter = _MessageBatches();
    final history = [
      for (var i = 0; i < 200; i++)
        AiMessage.user(id: 'message_$i', content: 'Message $i'),
    ];
    Future<void> save() => service.upsertCompletedMessages(
      sessionId: 'long',
      messages: history,
      novelDatabase: novelDb,
    );
    await novelDb.runWithInterceptor(() async {
      await save();
      await save();
      history.add(AiMessage.assistant(id: 'new', content: 'answer'));
      await save();
      history[7] = history[7].copyWith(content: 'corrected');
      await save();
    }, interceptor: counter);
    expect(counter.sizes, [200, 1, 1]);
    final rows = await novelDb.aiChatMessageDao.getBySession('long');
    expect(rows, hasLength(201));
    expect(rows[7].content, 'corrected');
    expect(rows.last.sequence, 200);
  });

  test('an overlapping save can restore the previous message', () async {
    final original = AiMessage.user(id: 'question', content: 'original');
    Future<void> save(AiMessage message) => service.upsertCompletedMessages(
      sessionId: 'overlap',
      messages: [message],
      novelDatabase: novelDb,
    );
    await save(original);
    final entered = Completer<void>();
    final release = Completer<void>();
    final barrier = _MessageBatches()
      ..beforeWrite = () async {
        entered.complete();
        await release.future;
      };
    final first = novelDb.runWithInterceptor(
      () => save(original.copyWith(content: 'intermediate')),
      interceptor: barrier,
    );
    late final Future<void> second;
    try {
      await entered.future.timeout(const Duration(seconds: 5));
      second = save(original);
    } finally {
      release.complete();
    }
    await Future.wait([first, second]);
    final rows = await novelDb.aiChatMessageDao.getBySession('overlap');
    expect(rows.single.content, 'original');
  });

  test('rollback and deletion invalidate the last saved snapshot', () async {
    final message = AiMessage.user(id: 'question', content: 'draft');
    Future<void> save() => service.upsertCompletedMessages(
      sessionId: 'retry',
      messages: [message],
      novelDatabase: novelDb,
    );
    await expectLater(
      novelDb.transaction(() async {
        await save();
        throw StateError('abort outer transaction');
      }),
      throwsStateError,
    );
    final dao = novelDb.aiChatMessageDao;
    expect(await dao.getBySession('retry'), isEmpty);
    await save();
    expect((await dao.getBySession('retry')).single.content, 'draft');
    await dao.deleteBySession('retry');
    await save();
    expect((await dao.getBySession('retry')).single.content, 'draft');
  });

  for (final sync in [false, true]) {
    final method = sync ? 'saveMessages' : 'upsertCompletedMessages';
    test('$method writes only new, changed or reordered messages', () async {
      const sessionId = 'incremental';
      final save = sync
          ? service.saveMessages
          : service.upsertCompletedMessages;
      // 测试库使用单连接，total_changes() 可以区分无变化与重复覆盖同一行。
      Future<int> changes() async {
        final row = await novelDb
            .customSelect('SELECT total_changes() AS writes')
            .getSingle();
        return row.read<int>('writes');
      }

      Future<int> persist(List<AiMessage> messages) async {
        final before = await changes();
        await save(
          sessionId: sessionId,
          novelDatabase: novelDb,
          messages: messages,
        );
        return await changes() - before;
      }

      final question = AiMessage.user(id: 'user', content: 'outline');
      final answer = AiMessage.assistant(
        id: 'answer',
        content: 'first draft',
        blocks: const [AiTextBlock(id: 'text', text: 'first draft')],
        usage: const AiUsage(inputTokens: 12),
      );
      expect(await persist([question, answer]), 2);
      expect(await persist([question.copyWith(), answer.copyWith()]), 0);

      final followUp = AiMessage.user(id: 'next', content: 'continue');
      expect(await persist([question, answer, followUp]), 1);

      final updated = answer.copyWith(metadata: {'reviewed': true});
      expect(await persist([question, updated, followUp]), 1);
      final rows = await novelDb.aiChatMessageDao.getBySession(sessionId);
      expect(rows[1].metadata, {'reviewed': true});

      expect(await persist([question, followUp, updated]), 2);
      final reordered = await novelDb.aiChatMessageDao.getBySession(sessionId);
      expect(reordered.map((row) => (row.id, row.sequence)), [
        ('user', 0),
        ('next', 1),
        ('answer', 2),
      ]);

      expect(await persist([question, followUp]), sync ? 1 : 0);
      final remaining = await novelDb.aiChatMessageDao.getBySession(sessionId);
      expect(remaining.map((row) => row.id), [
        'user',
        'next',
        if (!sync) 'answer',
      ]);
    });
  }

  group('AiSessionPersistenceService.saveMessages', () {
    test('syncs completed messages and removes old rows', () async {
      await service.saveMessages(
        sessionId: 'session_1',
        novelDatabase: novelDb,
        messages: [
          AiMessage.user(id: 'user_1', content: 'plan today'),
          AiMessage.assistant(id: 'assistant_1', content: 'old answer'),
        ],
      );

      await service.saveMessages(
        sessionId: 'session_1',
        novelDatabase: novelDb,
        messages: [AiMessage.user(id: 'user_1', content: 'plan today')],
      );

      final rows = await novelDb.aiChatMessageDao.getBySession('session_1');

      expect(rows.map((row) => row.id), ['user_1']);
    });

    test(
      'does not insert a second compact_summary when UI already has the same id',
      () async {
        const sessionId = 'session_1';
        final summaryId = compactSummaryMessageId(sessionId, 1);
        await service.saveMessages(
          sessionId: sessionId,
          novelDatabase: novelDb,
          messages: [
            AiMessage.user(
              id: summaryId,
              content: '已完成：初始化引导',
              type: AiMessageType.compact_summary,
              metadata: buildCompactSummaryMetadata(
                compactionCount: 1,
                replayFromMessageId: 'continue_late',
              ),
            ),
            AiMessage.user(id: 'continue_late', content: '继续'),
            AiMessage.assistant(id: 'recent', content: '写第 15 章'),
          ],
          contextSnapshot: AgentContextSnapshot(
            messages: [
              AgentMessage.user(id: 'continue_late', content: '继续'),
              AgentMessage.assistant(id: 'asst_recent', content: '写第 15 章'),
            ],
            summary: '已完成：初始化引导',
            compactionCount: 1,
          ),
        );

        final rows = await novelDb.aiChatMessageDao.getBySession(sessionId);

        expect(rows.map((row) => row.id), [
          summaryId,
          'continue_late',
          'recent',
        ]);
        expect(rows.map((row) => row.sequence), [0, 1, 2]);
      },
    );

    test(
      'inserts compact_summary once when the UI list does not yet have it',
      () async {
        const sessionId = 'session_1';
        await service.saveMessages(
          sessionId: sessionId,
          novelDatabase: novelDb,
          messages: [
            AiMessage.user(id: 'continue_late', content: '继续'),
            AiMessage.assistant(id: 'recent', content: '写第 15 章'),
          ],
          contextSnapshot: AgentContextSnapshot(
            messages: [
              AgentMessage.user(id: 'continue_late', content: '继续'),
              AgentMessage.assistant(id: 'asst_recent', content: '写第 15 章'),
            ],
            summary: '已完成：初始化引导',
            compactionCount: 1,
          ),
        );

        final rows = await novelDb.aiChatMessageDao.getBySession(sessionId);
        final summaryId = compactSummaryMessageId(sessionId, 1);

        expect(rows.map((row) => row.id), [
          summaryId,
          'continue_late',
          'recent',
        ]);
        expect(rows.map((row) => row.sequence), [0, 1, 2]);
      },
    );
  });

  group('AiSessionPersistenceService.upsertCompletedMessages', () {
    for (final laterReplies in [true, false]) {
      test('restart after purge then compaction ignores pre-summary usage '
          '(laterReplies=$laterReplies)', () async {
        const sessionId = 'purge_then_compact';
        SmartAgentContextManager manager() =>
            SmartAgentContextManager(compactThreshold: 1200)
              ..summarizer =
                  ({
                    required messages,
                    previousSummary,
                    cancellationToken,
                  }) async => '摘要';
        AiMessage read(String id, String text, {AiUsage? usage}) =>
            AiMessage.assistant(
              id: id,
              content: '',
              usage: usage,
              blocks: [
                AiToolCallBlock(
                  id: 'block_$id',
                  callId: 'call_$id',
                  toolName: 'Read',
                  arguments: {'path': id},
                  status: AiToolCallStatus.success,
                  result: {'ok': true, 'content': text},
                ),
              ],
            );
        final history = [
          AiMessage.user(id: 'start', content: '阅读章节'),
          AiMessage.assistant(id: 'intro', content: '背景' * 400),
          read('old', '章' * 900),
          read('a1', '第二章', usage: const AiUsage(inputTokens: 1800)),
        ];
        final live = manager()
          ..setMessages(await restoreAgentMessages(history));
        expect(live.shouldCompact(systemPromptTokens: 0), isTrue);
        final purge = live.purgeOldToolResults();
        expect(live.shouldCompact(systemPromptTokens: 0), isFalse);
        expect(purge.purgedToolCallIds, {'call_old'});
        history.last = history.last.copyWith(
          metadata: toolResultPurgeMetadata(purge.purgedToolCallIds),
        );
        final later = [
          if (laterReplies) ...[
            read('a2', '第三章', usage: const AiUsage(inputTokens: 700)),
            AiMessage.assistant(
              id: 'a3',
              content: '读完了',
              usage: const AiUsage(inputTokens: 1199),
            ),
          ],
          // 清理后立即追加指令，或经过两轮回复再触发压缩。
          AiMessage.user(
            id: 'pending',
            content: laterReplies ? '继续' : '补充' * 220,
          ),
        ];
        live.addMessages(await restoreAgentMessages(later));
        expect(live.shouldCompact(systemPromptTokens: 0), isTrue);
        await live.compact(taskText: laterReplies ? '继续' : '阅读章节');
        await service.upsertCompletedMessages(
          sessionId: sessionId,
          novelDatabase: novelDb,
          messages: [...history, ...later],
          contextSnapshot: live.snapshot(),
        );

        // 摘要已落库，下一条 assistant 回复还没有产生。
        final saved = await service.loadSessionMessages(
          sessionId: sessionId,
          novelDatabase: novelDb,
        );
        final context = restorePersistedChatContext(saved.messages);
        expect(context.compactionCount, 1);
        expect(context.retainedMessages.map((m) => m.id), [
          laterReplies ? 'a3' : 'a1',
          'pending',
        ]);
        final retained = context.retainedMessages.first;
        expect(retained.usage?.inputTokens, laterReplies ? 1199 : 1800);
        expect(
          messagePurgedToolCallIds(retained),
          laterReplies ? isEmpty : equals({'call_old'}),
        );
        final restarted = manager()
          ..restoreSnapshot(
            AgentContextSnapshot(
              messages: await restoreAgentMessages(context.retainedMessages),
              summary: context.summary,
              compactionCount: context.compactionCount,
            ),
          );
        // 跨轮检查，避免命中同轮无增量的短路。
        restarted.roundIndex++;
        expect(
          restarted.currentTokensEstimate(systemPromptTokens: 0),
          estimateAgentMessagesTokens(await restarted.buildMessages()),
        );
        expect(restarted.shouldCompact(systemPromptTokens: 0), isFalse);
      });
    }

    test(
      'round-trips timeout source, automatic answers and unanswered IDs',
      () async {
        const block = AiAskUserBlock(
          id: 'ask',
          callId: 'call',
          questions: [
            {'id': 'choice', 'question': 'Choice'},
            {'id': 'text', 'question': 'Text'},
          ],
          status: AiAskUserStatus.timed_out,
          resolution: AskUserResolution.timeout,
          answers: [
            {
              'question_id': 'choice',
              'selected_options': ['Recommended'],
            },
          ],
          unansweredQuestionIds: ['text'],
        );
        await service.upsertCompletedMessages(
          sessionId: 'session_1',
          novelDatabase: novelDb,
          messages: [
            AiMessage.assistant(
              id: 'assistant',
              content: '',
              blocks: const [block],
            ),
          ],
        );
        final rows = await novelDb.aiChatMessageDao.getBySession('session_1');
        final restored = rows.single.blocks!.single as AiAskUserBlock;
        expect(restored.toJson(), block.toJson());
        expect(restored.isPending, false);
      },
    );

    test(
      'persists only completed messages while a later message is streaming',
      () async {
        await service.upsertCompletedMessages(
          sessionId: 'session_1',
          novelDatabase: novelDb,
          messages: [
            AiMessage.user(id: 'user_1', content: 'plan today'),
            AiMessage.assistant(
              id: 'assistant_1',
              content: 'completed answer',
              blocks: const [
                AiTextBlock(id: 'text_1', text: 'completed answer'),
              ],
            ),
            AiMessage.assistant(
              id: 'assistant_2',
              content: 'partial answer',
              isStreaming: true,
              blocks: const [AiTextBlock(id: 'text_2', text: 'partial answer')],
            ),
          ],
        );

        final rows = await novelDb.aiChatMessageDao.getBySession('session_1');

        expect(rows.map((row) => row.id), ['user_1', 'assistant_1']);
        expect(rows.last.role, AiMessageRole.assistant.name);
        expect(rows.last.content, 'completed answer');
        expect(rows.last.blocks, isNotEmpty);
      },
    );

    test('does not persist messages with active tool calls', () async {
      await service.upsertCompletedMessages(
        sessionId: 'session_1',
        novelDatabase: novelDb,
        messages: [
          AiMessage.user(id: 'user_1', content: 'plan today'),
          AiMessage.assistant(
            id: 'assistant_1',
            content: '',
            blocks: const [
              AiToolCallBlock(
                id: 'tool_1',
                callId: 'call_1',
                toolName: 'Read',
                arguments: {'path': 'chapters'},
                status: AiToolCallStatus.running,
              ),
            ],
          ),
        ],
      );

      final rows = await novelDb.aiChatMessageDao.getBySession('session_1');

      expect(rows.map((row) => row.id), ['user_1']);
    });

    test('does not delete existing rows outside the upsert batch', () async {
      await service.saveMessages(
        sessionId: 'session_1',
        novelDatabase: novelDb,
        messages: [AiMessage.user(id: 'user_1', content: 'plan today')],
      );

      await service.upsertCompletedMessages(
        sessionId: 'session_1',
        novelDatabase: novelDb,
        messages: [
          AiMessage.assistant(id: 'assistant_1', content: 'new answer'),
        ],
      );

      final rows = await novelDb.aiChatMessageDao.getBySession('session_1');

      expect(rows.map((row) => row.id), ['user_1', 'assistant_1']);
    });
  });

  group('AiSessionPersistenceService.forkSession', () {
    test(
      'fork owns its attachment copies after source session cleanup',
      () async {
        final root = await Directory.systemTemp.createTemp('chat_fork_');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const channel = MethodChannel('plugins.flutter.io/path_provider');
        messenger.setMockMethodCallHandler(channel, (call) async => root.path);
        addTearDown(() async {
          messenger.setMockMethodCallHandler(channel, null);
          await root.delete(recursive: true);
        });
        await RevericPaths.initialize();
        final files = SessionFiles(novelId: 'novel_1');
        final file = await files.allocate('source', '.txt');
        await file.writeAsString('durable source');
        await service.createActiveSession(id: 'source', title: 'Source');
        await service.saveMessages(
          sessionId: 'source',
          novelDatabase: novelDb,
          messages: [
            AiMessage.user(
              id: 'user_file',
              content: '[notes.txt]',
              blocks: [
                AiAttachmentBlock(
                  id: 'attached',
                  name: 'notes.txt',
                  path: files.reference(file),
                  mimeType: 'text/plain',
                ),
              ],
            ),
            AiMessage.assistant(id: 'answer', content: 'Read'),
          ],
        );
        final fork = await service.forkSession(
          sourceSessionId: 'source',
          cutAtSourceId: 'answer',
          titleSuffix: 'Copy',
          novelDatabase: novelDb,
        );
        final saved = await service.loadSessionMessages(
          sessionId: fork,
          novelDatabase: novelDb,
        );
        final attachment = saved.messages.first.blocks
            .whereType<AiAttachmentBlock>()
            .single;
        expect(
          attachment.path,
          startsWith('file_workspaces/novel_1/sessions/$fork/'),
        );
        await files.deleteSessions(['source']);
        expect(
          await (await files.resolve(attachment.path)).readAsString(),
          'durable source',
        );
      },
    );

    test(
      'fork replays one copy of each chart and audio after source cleanup',
      () async {
        final root = await Directory.systemTemp.createTemp('fork_audio_');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const channel = MethodChannel('plugins.flutter.io/path_provider');
        messenger.setMockMethodCallHandler(channel, (call) async => root.path);
        addTearDown(() async {
          messenger.setMockMethodCallHandler(channel, null);
          await root.delete(recursive: true);
        });
        await RevericPaths.initialize();
        final files = SessionFiles(novelId: 'novel_1');
        await service.createActiveSession(id: 'source', title: 'Source');
        final blocks = <AiMessageBlock>[];
        for (final command in ['listen', 'visualize']) {
          final payload = commandFileResult(
            await deliverAudioContent(
              files,
              'source',
              Uint8List(9600),
              0,
              100,
              MediaCancellation(),
              listen: command == 'listen',
            ),
            files,
          );
          final record = ToolOperationRecord(
            runId: 'run_$command',
            ownerSessionId: 'source',
            sourceSessionId: 'source',
            sourceTurnId: 'turn',
            callId: command,
            workId: 'novel_1',
            kind: 'audios.$command',
            targetPath: 'audios/$command',
            background: false,
            createdAt: DateTime.now(),
            result: payload,
            status: ToolOperationStatus.completed,
          );
          final operation = command == 'listen';
          blocks.add(
            AiToolCallBlock(
              id: 'tool_$command',
              callId: command,
              toolName: 'Run',
              arguments: {'command': 'audios', 'subcommand': command},
              status: AiToolCallStatus.success,
              result: operation ? record.response() : payload,
              metadata: operation
                  ? {
                      'operations': [record.toJson()],
                    }
                  : null,
            ),
          );
        }
        await service.saveMessages(
          sessionId: 'source',
          novelDatabase: novelDb,
          messages: [
            AiMessage.assistant(id: 'answer', content: '', blocks: blocks),
          ],
        );
        final fork = await service.forkSession(
          sourceSessionId: 'source',
          cutAtSourceId: 'answer',
          titleSuffix: 'Copy',
          novelDatabase: novelDb,
        );
        final saved = await service.loadSessionMessages(
          sessionId: fork,
          novelDatabase: novelDb,
        );
        expect(await (await files.directory(fork)).list().length, 2);
        for (final block
            in saved.messages.single.blocks.whereType<AiToolCallBlock>()) {
          final result = fileContentPayload(block.result!)!;
          expect(result['file_path'], startsWith('sessions/$fork/'));
          expect(
            result['snapshot_path'],
            startsWith('${files.sessionPath(fork)}/'),
          );
          expect(
            result['attachments'].single['snapshot_path'],
            result['snapshot_path'],
          );
        }
        await files.deleteSessions(['source']);
        final replay = await restoreAgentMessages(saved.messages);
        final media = replay
            .expand((m) => m.blocks)
            .whereType<ToolResultBlock>()
            .expand((b) => b.content);
        expect(media.whereType<AudioBlock>().single.durationMs, 100);
        expect(media.whereType<ImageBlock>().single.mimeType, 'image/jpeg');
      },
    );

    test(
      'fork and rollback apply only purges inside the retained prefix',
      () async {
        const sessionId = 'purge_source';
        AiMessage read(String id) => AiMessage.assistant(
          id: id,
          content: '',
          blocks: [
            AiToolCallBlock(
              id: 'block_$id',
              callId: id,
              toolName: 'Read',
              arguments: const {},
              status: AiToolCallStatus.success,
              result: {'ok': true, 'content': 'original $id'},
            ),
          ],
        );
        AiMessage mark(String id) => AiMessage.user(
          id: 'mark_$id',
          content: 'continue',
          metadata: toolResultPurgeMetadata({id}),
        );
        final messages = [read('a'), read('b'), mark('a'), mark('b')];
        await service.createActiveSession(id: sessionId, title: 'Source');
        Future<void> save(List<AiMessage> history) => service.saveMessages(
          sessionId: sessionId,
          messages: history,
          novelDatabase: novelDb,
        );
        Future<List<String>> replay(String session) async {
          final data = await service.loadSessionMessages(
            sessionId: session,
            novelDatabase: novelDb,
          );
          final history = restorePersistedChatContext(data.messages);
          final restored = await restoreAgentMessages(history.retainedMessages);
          return restored
              .expand((m) => m.blocks)
              .whereType<ToolResultBlock>()
              .map((b) => (b.content.single as TextBlock).text)
              .toList();
        }

        await save(messages);
        expect(await replay(sessionId), [
          purgedToolResultPlaceholder,
          purgedToolResultPlaceholder,
        ]);
        for (final cut in ['b', 'mark_a', 'mark_b']) {
          final fork = await service.forkSession(
            sourceSessionId: sessionId,
            cutAtSourceId: cut,
            titleSuffix: 'copy',
            novelDatabase: novelDb,
          );
          final texts = await replay(fork);
          expect(
            texts[0],
            cut == 'b'
                ? contains('original a')
                : equals(purgedToolResultPlaceholder),
          );
          expect(
            texts[1],
            cut == 'mark_b'
                ? equals(purgedToolResultPlaceholder)
                : contains('original b'),
          );
        }
        await save(messages.take(2).toList());
        expect(await replay(sessionId), [
          contains('original a'),
          contains('original b'),
        ]);

        // 完整压缩把旧工具移出回放窗口，保留下来的标记不影响新调用。
        await save([
          ...messages,
          AiMessage.user(
            id: 'summary',
            content: 'summary',
            type: AiMessageType.compact_summary,
            metadata: buildCompactSummaryMetadata(
              compactionCount: 1,
              replayFromMessageId: 'mark_b',
            ),
          ),
          read('b').copyWith(id: 'new_b'),
        ]);
        expect(await replay(sessionId), [contains('original b')]);
      },
    );

    for (final summaryBeforeRetained in [true, false]) {
      test('preserves compacted replay when summaryBeforeRetained='
          '$summaryBeforeRetained', () async {
        const sessionId = 'compacted_source';
        final summary = AiMessage.user(
          id: compactSummaryMessageId(sessionId, 1),
          content: '压缩摘要',
          type: AiMessageType.compact_summary,
          metadata: buildCompactSummaryMetadata(
            compactionCount: 1,
            replayFromMessageId: 'current_user',
            tokensBefore: 180000,
            tokensAfter: 48000,
          ),
        );
        final messages = [
          AiMessage.user(id: 'overflow', content: '已压缩的旧请求'),
          if (summaryBeforeRetained) summary,
          AiMessage.user(id: 'current_user', content: '当前请求'),
          AiMessage.assistant(id: 'step', content: '压缩前步骤'),
          if (!summaryBeforeRetained) summary,
          AiMessage.assistant(id: 'final', content: '压缩后回答'),
          AiMessage.user(id: 'future', content: '分叉点之后的请求'),
        ];
        await service.createActiveSession(id: sessionId, title: '原会话');
        await service.saveMessages(
          sessionId: sessionId,
          messages: messages,
          novelDatabase: novelDb,
        );
        final sourceBeforeFork = await service.loadSessionMessages(
          sessionId: sessionId,
          novelDatabase: novelDb,
        );

        final forkedId = await service.forkSession(
          sourceSessionId: sessionId,
          cutAtSourceId: 'final',
          titleSuffix: '副本',
          novelDatabase: novelDb,
        );
        final forked = await service.loadSessionMessages(
          sessionId: forkedId,
          novelDatabase: novelDb,
        );
        final restored = restorePersistedChatContext(forked.messages);
        expect(restored.summary, summary.content);
        expect(restored.compactionCount, 1);
        expect(restored.lastCompactionTokensBefore, 180000);
        expect(restored.lastCompactionTokensAfter, 48000);
        expect(restored.retainedMessages.map((message) => message.content), [
          '当前请求',
          '压缩前步骤',
          '压缩后回答',
        ]);
        final forkedSummary = forked.messages.singleWhere(
          (message) => message.type == AiMessageType.compact_summary,
        );
        expect(
          compactReplayFromMessageId(forkedSummary.metadata),
          restored.retainedMessages.first.id,
        );
        expect(
          forked.messages
              .map((message) => message.id)
              .toSet()
              .intersection(messages.map((message) => message.id).toSet()),
          isEmpty,
        );
        final source = await service.loadSessionMessages(
          sessionId: sessionId,
          novelDatabase: novelDb,
        );
        expect(
          source.messages.map((message) => message.toJson()),
          sourceBeforeFork.messages.map((message) => message.toJson()),
        );
      });
    }

    test(
      'copies messages up to and including the cut point with regenerated ids, '
      'leaving the source session untouched',
      () async {
        await service.createActiveSession(
          id: 'session_1',
          title: '原会话',
          mode: AiSessionMode.chat.value,
        );
        await service.saveMessages(
          sessionId: 'session_1',
          novelDatabase: novelDb,
          messages: [
            AiMessage.user(id: 'user_1', content: '问'),
            AiMessage.assistant(id: 'assistant_1', content: '答一'),
            AiMessage.user(id: 'user_2', content: '再问'),
            AiMessage.assistant(id: 'assistant_2', content: '答二'),
          ],
        );

        // 从 assistant_1 处分叉：应只保留它及之前的消息。
        final forkedId = await service.forkSession(
          sourceSessionId: 'session_1',
          cutAtSourceId: 'assistant_1',
          titleSuffix: '副本',
          novelDatabase: novelDb,
        );

        // 新会话继承标题并带后缀。
        final forkedSession = await service.getSession(forkedId);
        expect(forkedSession, isNotNull);
        expect(forkedSession!.title, '原会话 (副本)');

        // 截断点之后的消息不复制；id 全部重新生成，不与源会话冲突。
        final forkedRows = await novelDb.aiChatMessageDao.getBySession(
          forkedId,
        );
        expect(forkedRows.map((r) => r.role), ['user', 'assistant']);
        expect(forkedRows.map((r) => r.content), ['问', '答一']);
        expect(forkedRows.map((r) => r.id), isNot(contains('user_1')));
        expect(forkedRows.map((r) => r.id), isNot(contains('assistant_1')));

        // 源会话消息原样保留。
        final sourceRows = await novelDb.aiChatMessageDao.getBySession(
          'session_1',
        );
        expect(sourceRows.map((r) => r.id), [
          'user_1',
          'assistant_1',
          'user_2',
          'assistant_2',
        ]);
      },
    );
  });

  group('AiSessionPersistenceService.upsertSession', () {
    test('persists reasoning effort on session row', () async {
      await service.upsertSession(
        id: 'session_1',
        title: 'Test',
        provider: 'openai',
        model: 'gpt-5',
        reasoningEffort: 'high',
      );

      final session = await service.getSession('session_1');
      expect(session?.reasoningEffort, 'high');
      expect(reasoningEffortFromSession(session!), 'high');
    });
  });
}

class _MessageBatches extends QueryInterceptor {
  final sizes = <int>[];
  Future<void> Function()? beforeWrite;

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) async {
    sizes.add(statements.arguments.length);
    await beforeWrite?.call();
    return executor.runBatched(statements);
  }
}

class _FeedbackReadFailurePersistence extends AiSessionPersistenceService {
  _FeedbackReadFailurePersistence(super.appDatabase, super.novelId);

  @override
  Future<PersistedAiChatSessionData> loadSessionMessages({
    required String sessionId,
    required NovelContentDatabase novelDatabase,
  }) {
    if (sessionId == 'broken') {
      throw StateError('Cannot read child messages');
    }
    return super.loadSessionMessages(
      sessionId: sessionId,
      novelDatabase: novelDatabase,
    );
  }
}
