// 职责: 读取当前作品的工具与子会话快照，在执行端停止后台任务及加载诊断记录。
// 关联文件:
//   lib/shared/providers/session_tools.dart
//   lib/shared/providers/ai_providers.dart
//   lib/shared/providers/spawn_agent_run_providers.dart
//   lib/shared/services/ai/session_persistence.dart

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../agent/agent_run_state.dart';
import '../../database/novel_content_database.dart';
import '../../models/ai_chat_models.dart';
import '../../models/work_ref.dart';
import '../../providers/ai_providers.dart';
import '../../providers/async_read.dart';
import '../../providers/novel_providers.dart';
import '../../providers/spawn_agent_run_providers.dart';
import 'spawn_agent_handler.dart';
import 'session_persistence.dart';

typedef ChildTranscript = ({String? title, List<AiMessage> messages});

typedef SessionBackgroundRun = ({
  String runId,
  String subSessionId,
  String callId,
  String agentName,
  String name,
  String task,
  SpawnAgentRunStatus status,
  DateTime createdAt,
});

abstract interface class SessionTools {
  ProviderListenable<List<SessionBackgroundRun>> runs(String sessionId);
  ProviderListenable<AgentRunState?> activeRun(String callId);
  Map<String, dynamic>? settledResult(
    String sessionId,
    SessionBackgroundRun run,
  );
  Future<void> stopBackground(String sessionId, {String? runId});
  Future<ChildTranscript> childTranscript(String sessionId);
  Future<Map<String, dynamic>> feedback(String sessionId);
}

final class LocalSessionTools implements SessionTools {
  const LocalSessionTools(this._container, this._work);
  final ProviderContainer _container;
  final WorkRef _work;

  @override
  ProviderListenable<List<SessionBackgroundRun>> runs(String sessionId) {
    var previous = const <SessionBackgroundRun>[];
    return aiChatRuntimeProvider(
      sessionId,
    ).select((state) => state.subAgents.runs).select((runs) {
      final background = [
        for (final run in runs)
          if (run.background)
            (
              runId: run.runId,
              subSessionId: run.subSessionId,
              callId: run.callId!,
              agentName: run.agentName,
              name: run.name,
              task: run.task,
              status: run.status,
              createdAt: run.createdAt,
            ),
      ];
      if (!listEquals(previous, background)) {
        previous = background;
      }
      return previous;
    });
  }

  @override
  ProviderListenable<AgentRunState?> activeRun(String callId) =>
      spawnAgentActiveRunProvider(callId);

  @override
  Map<String, dynamic>? settledResult(
    String sessionId,
    SessionBackgroundRun run,
  ) {
    final block = _container
        .read(aiChatSessionProvider(sessionId).notifier)
        .findToolCallByCallId(run.callId)
        ?.$2;
    final display = block?.metadata?['background_run'];
    if (display is! Map || display['run_id'] != run.runId) {
      return null;
    }
    final result = display['result'];
    return result is Map ? Map<String, dynamic>.from(result) : null;
  }

  @override
  Future<void> stopBackground(String sessionId, {String? runId}) async {
    final runs = _container
        .read(aiChatRuntimeProvider(sessionId).notifier)
        .subAgents;
    if (runId == null) {
      await runs.stopBackground(source: AiChatCancelSource.stopButton.code);
    } else {
      runs.cancelRun(runId);
    }
  }

  Future<(AiSessionPersistenceService, NovelContentDatabase)> _storage() async {
    final novel = await _container.readFuture(novelProvider(_work).future);
    final path = novel?.contentDatabasePath;
    if (path == null || path.isEmpty) {
      throw StateError('workspace.work_unavailable');
    }
    return (
      _container.read(
        aiSessionPersistenceServiceProvider(
          novelId: _work.workId,
          databasePath: path,
        ),
      ),
      _container.read(novelContentDatabaseProvider(path)),
    );
  }

  @override
  Future<ChildTranscript> childTranscript(String sessionId) async {
    final (persistence, db) = await _storage();
    final session = await persistence.getSession(sessionId);
    if (session == null) {
      throw StateError('session_unavailable');
    }
    final history = await persistence.loadSessionMessages(
      sessionId: sessionId,
      novelDatabase: db,
    );
    return (title: session.title, messages: history.messages);
  }

  @override
  Future<Map<String, dynamic>> feedback(String sessionId) async {
    final (persistence, db) = await _storage();
    return persistence.loadFeedbackContext(
      sessionId: sessionId,
      novelDatabase: db,
    );
  }
}
