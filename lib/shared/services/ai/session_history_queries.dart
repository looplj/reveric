// 职责: 按来源读取普通聊天历史，并将已保存的消息与进行中的会话合为同一条订阅。
// 关联文件:
//   lib/shared/providers/session_access.dart
//   lib/shared/providers/ai_providers.dart
//   lib/shared/services/ai/session_persistence.dart
//   lib/shared/database/daos/ai_chat_session_dao.dart

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/app_database.dart' show AiChatSession, AppDatabase;
import '../../models/ai_session_mode.dart';
import '../../models/work_ref.dart';
import '../../providers/ai_providers.dart'
    show AiChatSessionState, aiChatSessionProvider;
import '../../providers/async_read.dart';
import '../../providers/novel_providers.dart';

abstract interface class SessionHistoryQueries {
  Stream<List<AiChatSession>> watchSessions(WorkRef work);
  Stream<List<AiChatSession>> watchRecentSessions({required int limit});
  Stream<AiChatSessionState> watchTranscript(SessionRef target);
}

final class LocalSessionHistoryQueries implements SessionHistoryQueries {
  const LocalSessionHistoryQueries(this._container, this._database);

  final ProviderContainer _container;
  final AppDatabase _database;

  @override
  Stream<List<AiChatSession>> watchSessions(WorkRef work) {
    return _database.aiChatSessionDao.watchHistoryByNovelAndMode(
      work.workId,
      AiSessionMode.chat.value,
    );
  }

  @override
  Stream<List<AiChatSession>> watchRecentSessions({required int limit}) {
    return _database.aiChatSessionDao.watchRecent(
      mode: AiSessionMode.chat.value,
      limit: limit,
    );
  }

  @override
  Stream<AiChatSessionState> watchTranscript(SessionRef target) {
    final work = target.work;
    final id = target.sessionId;
    final updates = StreamController<AiChatSessionState>();
    late final ProviderSubscription<AiChatSessionState> session;
    updates.onCancel = () => session.close();
    updates.onListen = () async {
      // 先保住正在运行的会话。完成恢复后再发首帧，避免回放空状态或旧快照。
      var ready = false;
      session = _container.listen(aiChatSessionProvider(id), (_, next) {
        if (ready) {
          updates.add(next);
        }
      });
      try {
        final row = await _database.aiChatSessionDao.getById(
          id,
          novelId: work.workId,
        );
        if (session.closed) {
          return;
        }
        if (row == null ||
            row.parentId != null ||
            row.mode != AiSessionMode.chat.value) {
          throw StateError('session_unavailable');
        }
        if (!session.read().isLoaded) {
          final novel = await _container.readFuture(novelProvider(work).future);
          if (session.closed) {
            return;
          }
          final path = novel?.contentDatabasePath;
          if (path == null || path.isEmpty) {
            throw StateError('workspace.work_unavailable');
          }
          await restoreChatHistory(_container, session, row, path);
        }
        if (!session.closed) {
          ready = true;
          updates.add(session.read());
        }
      } catch (error, stack) {
        if (!session.closed) {
          updates.addError(error, stack);
          await updates.close();
        }
      }
    };
    return updates.stream;
  }
}

/// 页面和无页面发送共用恢复逻辑。读库期间开始的回合优先于旧快照。
Future<void> restoreChatHistory(
  ProviderContainer container,
  ProviderSubscription<AiChatSessionState> session,
  AiChatSession row,
  String path,
) async {
  final persistence = container.read(
    aiSessionPersistenceServiceProvider(
      novelId: row.novelId,
      databasePath: path,
    ),
  );
  final history = await persistence.loadSessionMessages(
    sessionId: row.id,
    novelDatabase: container.read(novelContentDatabaseProvider(path)),
  );
  if (session.closed) {
    return;
  }
  container
      .read(aiChatSessionProvider(row.id).notifier)
      .loadSessionIfUnloaded(
        sessionId: row.id,
        title: row.title,
        messages: history.messages,
        providerId: row.provider,
        model: row.model,
        persistedReasoningEffort: row.reasoningEffort,
        sessionMode: AiSessionMode.chat,
        agentSlug: row.agentSlug,
      );
}
