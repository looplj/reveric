// 职责: 测量同一作品多个 Agent 读写不同章节和追加会话消息的成本，重开后核对归属与顺序。
// 关联文件:
//   lib/shared/database/pooled_database.dart
//   lib/shared/database/novel_content_daos/ai_chat_message_dao.dart
//   lib/shared/services/ai/session_persistence.dart
//   lib/shared/services/working_overlay.dart

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart'
    show
        ApplyInterceptorConnection,
        BatchedStatements,
        DatabaseConnection,
        QueryExecutor,
        QueryInterceptor;
import 'package:drift/native.dart' show NativeDatabase;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/agent/agent_config.dart';
import 'package:reveric/shared/agent/agent_tool_dispatcher.dart';
import 'package:reveric/shared/agent/fake_agent.dart';
import 'package:reveric/shared/agent/message.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/database/pooled_database.dart';
import 'package:reveric/shared/models/ai_chat_models.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/services/ai/session_persistence.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/working_overlay.dart';

import '../../helpers/novel_write_fixture.dart';

class _MessageCounter extends QueryInterceptor {
  int submitted = 0;

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) {
    for (final args in statements.arguments) {
      final sql = statements.statements[args.statementIndex];
      if (sql.startsWith('INSERT') && sql.contains('ai_chat_messages')) {
        submitted++;
      }
    }
    return executor.runBatched(statements);
  }
}

class _Samples {
  final _us = <int>[];

  Future<T> measure<T>(Future<T> Function() action) async {
    final clock = Stopwatch()..start();
    final value = await action();
    _us.add(clock.elapsedMicroseconds);
    return value;
  }

  List<double> get milliseconds {
    _us.sort();
    return [
      for (final p in [0.5, 0.95, 1.0]) _us[(_us.length * p).ceil() - 1] / 1000,
    ];
  }
}

void main() {
  // 日常测试保留并发正确性检查，完整负载使用 --dart-define=SESSION_LOAD=true。
  const load = bool.fromEnvironment('SESSION_LOAD');
  // 对照组保留 WAL 和相同的业务代码，仅移除两个独立读连接。
  const single = load && bool.fromEnvironment('SESSION_SINGLE');
  DatabaseConnection open(File file) {
    if (!single) {
      return openPooledDatabase(file);
    }
    return NativeDatabase.createBackgroundConnection(
      file,
      setup: (db) {
        db.execute('PRAGMA busy_timeout = 3000');
        db.execute('PRAGMA journal_mode = WAL');
      },
    );
  }

  const history = load ? 200 : 8;
  const rounds = load ? 40 : 3;
  for (final count in load ? [1, 5, 10, 20] : [20]) {
    test(
      'concurrent chapter and message writes from $count sessions',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'reveric_session_load_',
        );
        addTearDown(() => root.delete(recursive: true));
        final appFile = File(p.join(root.path, 'app.sqlite'));
        final file = File(p.join(root.path, 'work.sqlite'));
        final counter = _MessageCounter();
        AppDatabase openApp() => AppDatabase.forTest(open(appFile));
        NovelContentDatabase openWork() =>
            NovelContentDatabase.forTest(open(file).interceptWith(counter));
        var app = openApp();
        var db = openWork();
        addTearDown(() => app.close());
        addTearDown(() => db.close());
        await app.novelDao.create(
          id: 'work',
          title: 'Test',
          description: '',
          contentDatabasePath: file.path,
        );
        final writer = buildNovelWriteService(app);
        final content = NovelContentService(
          db,
          novelId: 'work',
          novelWriteService: writer,
        );
        final overlay = WorkingOverlayService(
          db,
          content,
          novelWriteService: writer,
          readNovel: app.novelDao.get,
          novelId: 'work',
        );
        final persistence = AiSessionPersistenceService(
          app,
          'work',
          novelContentDatabase: db,
        );
        final read = _Samples();
        final save = _Samples();
        final edit = _Samples();
        final cycle = _Samples();
        final chapters = <String, String>{};
        final histories = <String, List<AiMessage>>{};
        final body = '雨落在河岸，屋檐下有人等船。' * 100;
        String text(String sid, int index) => '$sid/$index $body';
        for (var i = 0; i < count; i++) {
          final sid = 's$i';
          chapters[sid] = await content.createChapter(
            title: sid,
            content: text(sid, -1),
          );
          await persistence.upsertSession(id: sid, title: sid);
          final messages = histories[sid] = [
            for (var j = 0; j < history; j++)
              AiMessage.assistant(
                id: '${sid}_old_$j',
                content: '$sid/$j',
                blocks: [AiTextBlock(id: 'b$j', text: body.substring(0, 256))],
              ),
          ];
          await persistence.saveMessages(
            sessionId: sid,
            messages: messages,
            novelDatabase: db,
          );
        }
        expect(counter.submitted, count * history);
        counter.submitted = 0;

        Future<void> run(String sid, String chapter) async {
          final messages = histories[sid]!;
          final agent = FakeAgent.create(
            id: sid,
            config: AgentConfig(sessionId: sid),
            allowedTools: ['Revise'],
            responder: (request) {
              final i = request.callIndex;
              if (i == rounds) {
                return FakeProviderClientResponse.text(sid);
              }
              return FakeProviderClientResponse.toolCalls([
                ToolCall(
                  callId: '${sid}_$i',
                  toolName: 'Revise',
                  arguments: {'revision': i},
                ),
              ]);
            },
            toolManager: FakeAgentToolDispatcher(
              tools: {
                'Revise': FakeAgentTool(
                  def: const ToolDef(
                    name: 'Revise',
                    description: 'Test',
                    inputSchema: {'type': 'object'},
                  ),
                  handler: (input, call) => cycle.measure(() async {
                    final i = input['revision'] as int;
                    final old = await read.measure(
                      () => db.chapterDao.getContentById(chapter),
                    );
                    expect(old!.content, text(sid, i - 1));
                    await edit.measure(() async {
                      final changes = await overlay.saveChapterChanges(
                        chapter,
                        owner: content,
                        content: Optional.present(text(sid, i)),
                        expectedText: old.content,
                        agent: (sessionId: sid, turnId: call, toolName: 'Edit'),
                      );
                      expect(changes.single.sourceSessionId, sid);
                      final commit = await overlay
                          .commitActiveAiChangesForSession(
                            sid,
                            message: 'revision $i',
                          );
                      expect(commit, isNotNull);
                    });
                    messages.add(
                      AiMessage.assistant(
                        id: call!,
                        content: '$sid/$i',
                        blocks: [
                          AiToolCallBlock(
                            id: 'b$i',
                            callId: call,
                            toolName: 'Revise',
                            arguments: input,
                            status: AiToolCallStatus.success,
                            result: {'chapter': chapter, 'revision': i},
                          ),
                        ],
                      ),
                    );
                    await save.measure(
                      () => persistence.upsertCompletedMessages(
                        sessionId: sid,
                        messages: messages,
                        novelDatabase: db,
                      ),
                    );
                    await persistence.touch(sid);
                    return {'ok': true, 'revision': i};
                  }),
                ),
              },
            ),
          );
          expect(await agent.processText('Revise $sid'), sid);
        }

        final clock = Stopwatch()..start();
        await Future.wait([
          for (final entry in chapters.entries) run(entry.key, entry.value),
        ]);
        clock.stop();
        final submitted = counter.submitted;
        await db.close();
        await app.close();
        app = openApp();
        db = openWork();
        for (final MapEntry(key: sid, value: chapter) in chapters.entries) {
          expect(
            (await app.aiChatSessionDao.getById(sid, novelId: 'work'))!.title,
            sid,
          );
          expect(
            (await db.chapterDao.getContentById(chapter))!.content,
            text(sid, rounds - 1),
          );
          final rows = await db.aiChatMessageDao.getBySession(sid);
          expect(rows.map((m) => m.id), histories[sid]!.map((m) => m.id));
          expect(
            rows.map((m) => m.sequence),
            List.generate(history + rounds, (i) => i),
          );
          for (final row in rows.skip(history)) {
            expect(
              (row.blocks!.single as AiToolCallBlock).result!['chapter'],
              chapter,
            );
          }
        }
        expect((await db.changeCommitDao.getAll()).length, count * rounds);
        expect(submitted, count * rounds, reason: '每轮只应向写连接提交一条新增消息');
        final result = {
          'single': single,
          'sessions': count,
          'rounds': rounds,
          'elapsedMs': clock.elapsedMilliseconds,
          'submitted': submitted,
          'percentiles': [50, 95, 100],
          'read': read.milliseconds,
          'editCommit': edit.milliseconds,
          'append': save.milliseconds,
          'cycle': cycle.milliseconds,
        };
        // ignore: avoid_print
        print('SESSION_LOAD ${jsonEncode(result)}');
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}
