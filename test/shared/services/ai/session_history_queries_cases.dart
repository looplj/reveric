// 职责: 验证聊天列表、消息恢复和实时订阅按作品及设备隔离。
// 关联文件:
//   lib/shared/services/ai/session_history_queries.dart
//   lib/shared/providers/session_access.dart
//   lib/shared/widgets/ai/chat/ui_message.dart
//   lib/mobile/providers/chat_providers.dart

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/mobile/providers/chat_providers.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/ai_chat_models.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/models/todo.dart' show createTodo;
import 'package:reveric/shared/models/ai_session_mode.dart';
import 'package:reveric/shared/providers/ai_mode_processing.dart';
import 'package:reveric/shared/providers/todo_providers.dart';
import 'package:reveric/shared/services/ai/session_queries.dart';
import 'package:reveric/shared/providers/ai_providers.dart' hide AiChatSession;
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/session_access.dart';
import 'package:reveric/shared/providers/session_tools.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/services/ai/session_history_queries.dart';
import 'package:reveric/shared/services/ai/session_persistence.dart';
import 'package:reveric/shared/widgets/ai/chat/ui_message.dart';

import '../../../helpers/novel_fixture.dart';

class _RemoteHistory implements SessionHistoryQueries {
  final requests = <SessionRef>[];
  final updates = StreamController<AiChatSessionState>();

  @override
  Stream<AiChatSessionState> watchTranscript(SessionRef target) {
    requests.add(target);
    return updates.stream;
  }

  @override
  Stream<List<AiChatSession>> watchSessions(WorkRef work) =>
      throw UnimplementedError();

  @override
  Stream<List<AiChatSession>> watchRecentSessions({required int limit}) =>
      throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const source = (sourceId: 'desktop');
  const path = 'content.sqlite';
  final work = localWorkRef('work');
  final target = (work: work, sessionId: 'chat');
  late AppDatabase app;
  late NovelContentDatabase content;
  late ProviderContainer container;
  late _RemoteHistory remote;
  late AiSessionPersistenceService persistence;

  setUp(() async {
    app = AppDatabase.forTest(NativeDatabase.memory());
    content = NovelContentDatabase.forTest(NativeDatabase.memory());
    remote = _RemoteHistory();
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(app),
        novelContentDatabaseProvider(path).overrideWithValue(content),
        aiSettingsProvider.overrideWithValue(AiSettings.defaults()),
        sessionHistoryQueriesProvider(source).overrideWithValue(remote),
      ],
    );
    for (final id in [work.workId, 'second']) {
      await app
          .into(app.novels)
          .insert(buildTestNovel(id: id, title: id, databasePath: path));
    }
    persistence = AiSessionPersistenceService(app, work.workId);
    await persistence.upsertSession(id: target.sessionId, title: 'History');
    await persistence.saveMessages(
      sessionId: target.sessionId,
      novelDatabase: content,
      messages: [AiMessage.user(id: 'saved', content: 'local')],
    );
  });

  tearDown(() async {
    container.dispose();
    unawaited(remote.updates.close());
    await content.close();
    await app.close();
  });

  test(
    'remote draft and runtime never attach to same-ID local state',
    () async {
      const otherWork = (source: source, workId: 'work');
      const draft = (work: otherWork, sessionId: '__new__chat');
      const other = (work: otherWork, sessionId: 'chat');
      final scoped = ProviderContainer.test(
        overrides: [
          sessionHistoryQueriesProvider(source).overrideWithValue(remote),
          sessionRuntimeProvider(other).overrideWith(
            (ref) => Stream.value(
              SessionRuntimeSnapshot(
                phase: SessionPhase.running,
                todos: [createTodo(content: 'desktop task', sessionId: 'chat')],
              ),
            ),
          ),
        ],
      );
      final tracker = scoped.read(aiModeProcessingTrackerProvider.notifier);
      scoped.listen(mobileChatForegroundProvider(other), (_, _) {});
      expect(
        tracker.isViewingSession(mode: AiSessionMode.chat, sessionId: 'chat'),
        isFalse,
      );
      expect(scoped.read(chatPanelSessionProvider(draft))?.isLoaded, isTrue);
      expect(
        scoped.read(aiChatSessionProvider(draft.sessionId).exists),
        isFalse,
      );
      expect(remote.requests, isEmpty);
      final todos = scoped.listen(chatPanelTodosProvider(other), (_, _) {});
      await scoped.read(sessionRuntimeProvider(other).future);
      expect(todos.read().requireValue.single.content, 'desktop task');
      expect(scoped.read(sessionTodosProvider('chat').exists), isFalse);
      expect(scoped.read(mobileChatProcessingProvider(other)), isTrue);
      expect(scoped.read(mobileChatProcessingProvider(target)), isFalse);
      expect(scoped.read(mobileChatSlashEntriesProvider(source)), isEmpty);
    },
  );

  test(
    'work history excludes other modes and children, AI tab stays local across works',
    () async {
      await persistence.upsertSession(
        id: 'child',
        title: 'Child',
        parentId: 'chat',
      );
      await persistence.upsertSession(
        id: 'special',
        title: 'Other',
        mode: 'theater',
      );
      final other = AiSessionPersistenceService(app, 'second');
      await other.upsertSession(id: 'other', title: 'Another work');
      final sessions = container.listen(
        sessionHistoryProvider(work),
        (_, _) {},
      );
      final recent = container.listen(mobileChatSessionsProvider, (_, _) {});
      await container.read(sessionHistoryProvider(work).future);
      await container.read(mobileChatSessionsProvider.future);
      expect(sessions.read().requireValue.single.id, 'chat');
      expect(
        recent.read().requireValue.map((s) => s.id),
        unorderedEquals(['chat', 'other']),
      );
      for (var i = 0; i < 6; i++) {
        await other.upsertSession(id: 'extra$i', title: 'Extra');
      }
      await container.refresh(mobileChatSessionsProvider.future);
      expect(recent.read().requireValue, hasLength(5));
    },
  );

  test(
    'fork becomes preferred and deletion clears only its own active session',
    () async {
      final history = container.read(sessionHistoryActionsProvider(work));
      final fork = await history.fork(
        'chat',
        through: 'saved',
        titleSuffix: 'Fork',
      );
      expect(await history.preferredId(), fork);
      expect((await history.resolveReference(fork))?.title, 'History (Fork)');
      expect((await history.continuation(fork)).source?.id, fork);
      expect(await history.continuationStatus(fork), (
        hasMessages: true,
        busy: false,
      ));
      await history.delete(fork);
      expect(await history.preferredId(), isNull);
      expect(await history.exists(fork), isFalse);
      expect(await history.exists('chat'), isTrue);
    },
  );

  test(
    'tool details and feedback use the owner even when works share a file',
    () async {
      final tools = container.read(sessionToolsProvider(work));
      expect(
        (await tools.childTranscript('chat')).messages.single.content,
        'local',
      );
      expect((await tools.feedback('chat'))['session_count'], 1);
      final other = container.read(
        sessionToolsProvider(localWorkRef('second')),
      );
      await expectLater(other.childTranscript('chat'), throwsStateError);
      await expectLater(other.feedback('chat'), throwsStateError);
    },
  );

  test(
    'reference navigation can cross works only for ordinary chats',
    () async {
      final other = AiSessionPersistenceService(app, 'second');
      await other.upsertSession(id: 'other', title: 'Another work');
      await other.upsertSession(
        id: 'other-mode',
        title: 'Special',
        mode: 'theater',
      );
      final history = container.read(sessionHistoryActionsProvider(work));
      expect((await history.resolveReference('other'))?.novelId, 'second');
      expect(await history.resolveReference('other-mode'), isNull);
      expect(await history.exists('other'), isFalse);
      expect((await history.continuation('other')).source, isNull);
    },
  );

  test(
    'continuation distinguishes busy unsaved sessions from empty history',
    () async {
      final history = container.read(sessionHistoryActionsProvider(work));
      await persistence.upsertSession(id: 'new', title: 'First turn');
      final runtime = container.read(aiChatRuntimeProvider('new').notifier);
      expect(runtime.tryBeginSessionMutation(), isTrue);
      try {
        expect(await history.continuation('new'), (source: null, busy: true));
      } finally {
        runtime.endSessionMutation();
      }
      expect(await history.continuation('new'), (source: null, busy: false));
    },
  );

  test(
    'cold history continues live without activating or overwriting a running session',
    () async {
      final provider = sessionTranscriptProvider(target);
      final observed = container.listen(provider, (_, _) {});
      final first = await container.read(provider.future);
      expect(first.title, 'History');
      expect(first.messages.single.content, 'local');
      final live = container.read(
        aiChatSessionProvider(target.sessionId).notifier,
      );
      live.startStreamingMessage();
      await container.pump();
      expect(observed.read().requireValue.messages.last.isStreaming, isTrue);
      final queries = container.read(
        sessionHistoryQueriesProvider(localSource),
      );
      expect(
        (await queries.watchTranscript(target).first).messages.last.id,
        observed.read().requireValue.messages.last.id,
      );
      expect(await content.novelStateDao.getActiveChatSessionId(), isNull);
      await expectLater(
        queries.watchTranscript((
          work: localWorkRef('second'),
          sessionId: 'chat',
        )).first,
        throwsStateError,
      );
      observed.close();
      await container.pump();
      await container.pump();
      expect(container.read(aiChatSessionProvider('chat').exists), isFalse);
    },
  );

  test(
    'cancelling during the first read releases the chat immediately',
    () async {
      final queries = container.read(
        sessionHistoryQueriesProvider(localSource),
      );
      final subscription = queries.watchTranscript(target).listen((_) {
        fail('A cancelled transcript must not emit a snapshot');
      });
      await subscription.cancel();
      await container.pump();
      expect(
        container.read(aiChatSessionProvider(target.sessionId).exists),
        isFalse,
      );
    },
  );

  test(
    'identical IDs on two devices have independent rows and shared per-source subscriptions',
    () async {
      const other = (work: (source: source, workId: 'work'), sessionId: 'chat');
      final localRows = container.listen(
        chatUiMessagesProvider((
          session: chatPanelSessionProvider(target),
          excludeSystem: true,
        )),
        (_, _) {},
      );
      final remoteRows = container.listen(
        chatUiMessagesProvider((
          session: chatPanelSessionProvider(other),
          excludeSystem: true,
        )),
        (_, _) {},
      );
      final panel = container.listen(
        chatPanelSessionProvider(other),
        (_, _) {},
      );
      remote.updates.add(
        AiChatSessionState(
          sessionId: 'chat',
          isLoaded: true,
          messages: [AiMessage.user(id: 'saved', content: 'remote')],
        ),
      );
      await container.read(sessionTranscriptProvider(target).future);
      await container.read(sessionTranscriptProvider(other).future);
      await container.pump();
      expect(remote.requests, [other]);
      expect(remoteRows.read().single.content, 'remote');
      expect(localRows.read().single.content, 'local');
      remoteRows.close();
      await container.pump();
      expect(remote.updates.hasListener, isTrue);
      panel.close();
      await container.pump();
      await container.pump();
      expect(remote.updates.hasListener, isFalse);
    },
  );
}
