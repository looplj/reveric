// 职责: 将后台任务、工具运行详情和子会话读取接入同一台执行设备。
// 关联文件:
//   lib/shared/services/ai/session_tools.dart
//   lib/shared/providers/session_tools.dart
//   lib/shared/services/remote_access/session_codec.dart
//   lib/shared/services/remote_access/subscriptions.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../agent/agent_run_state.dart';
import '../../models/ai_chat_models.dart';
import '../../models/work_ref.dart';
import '../../providers/remote_access_providers.dart';
import '../../providers/session_access.dart';
import '../../providers/session_tools.dart';
import '../ai/session_tools.dart';
import '../ai/spawn_agent_handler.dart';
import 'rpc.dart';
import 'session_codec.dart';
import 'subscriptions.dart';

final _runs = RemoteMethod<List<SessionBackgroundRun>>(
  'session.runs',
  (runs) => [
    for (final r in runs)
      {
        'id': r.runId,
        'sub': r.subSessionId,
        'call': r.callId,
        'agent': r.agentName,
        'name': r.name,
        'task': r.task,
        'status': r.status.name,
        'created': r.createdAt.millisecondsSinceEpoch,
      },
  ],
  (v) => [
    for (final r in (v as List).cast<Params>())
      (
        runId: r['id'] as String,
        subSessionId: r['sub'] as String,
        callId: r['call'] as String,
        agentName: r['agent'] as String,
        name: r['name'] as String,
        task: r['task'] as String,
        status: SpawnAgentRunStatus.values.byName(r['status']),
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created']),
      ),
  ],
);
final _active = RemoteMethod<AgentRunState?>(
  'session.activeRun',
  (r) => r == null
      ? null
      : {
          'id': r.agentId,
          'name': r.agentName,
          'round': r.round,
          'text': r.accumulatedText,
          'blocks': encodeBlocks(r.blocks),
          'complete': r.isComplete,
        },
  (v) {
    if (v == null) {
      return null;
    }
    final r = v as Params;
    return AgentRunState(
      agentId: r['id'],
      agentName: r['name'],
      round: r['round'],
      accumulatedText: r['text'],
      blocks: decodeBlocks(r['blocks']),
      isComplete: r['complete'],
    );
  },
);
final _child = RemoteMethod<ChildTranscript>(
  'session.child',
  (v) => {'title': v.title, 'messages': v.messages.map(encodeMessage).toList()},
  (data) {
    final v = data as Params;
    return (
      title: v['title'] as String?,
      messages: (v['messages'] as List)
          .cast<Params>()
          .map(AiMessage.fromJson)
          .toList(),
    );
  },
);
final _stop = RemoteMethod<void>('session.stopBackground', (_) => null, (_) {});
final _feedback = RemoteMethod<Params>(
  'session.feedback',
  (v) => v,
  (v) => v as Params,
);

void registerSessionTools(RemoteRouter router, ProviderContainer container) {
  SessionTools tools(Params a) =>
      container.read(sessionToolsProvider(localWorkRef(a['workId'])));
  router.stream(
    _runs,
    (a) => watchValue(container, tools(a).runs(a['sessionId'])),
  );
  router.stream(
    _active,
    (a) => watchValue(container, tools(a).activeRun(a['callId'])),
  );
  router.handle(_child, (a) => tools(a).childTranscript(a['sessionId']));
  router.handle(_feedback, (a) => tools(a).feedback(a['sessionId']));
  router.handle(
    _stop,
    (a) => tools(a).stopBackground(a['sessionId'], runId: a['runId']),
  );
}

final _remoteRuns = StreamProvider.autoDispose
    .family<List<SessionBackgroundRun>, SessionRef>(
      (ref, t) => ref
          .watch(remoteClientProvider(t.work.source))
          .watch(_runs, sessionArgs(t)),
    );
final _remoteActive = StreamProvider.autoDispose
    .family<AgentRunState?, ({WorkRef work, String callId})>(
      (ref, t) => ref.watch(remoteClientProvider(t.work.source)).watch(
        _active,
        {'workId': t.work.workId, 'callId': t.callId},
      ),
    );

final class RemoteSessionTools implements SessionTools {
  const RemoteSessionTools(this.container, this.work, this.client);
  final ProviderContainer container;
  final WorkRef work;
  final RemoteClient client;
  SessionRef _target(String id) => (work: work, sessionId: id);

  @override
  ProviderListenable<List<SessionBackgroundRun>> runs(String sessionId) =>
      _remoteRuns(_target(sessionId)).select((v) => v.value ?? const []);
  @override
  ProviderListenable<AgentRunState?> activeRun(String callId) =>
      _remoteActive((work: work, callId: callId)).select((v) => v.value);
  @override
  Future<void> stopBackground(String sessionId, {String? runId}) =>
      client.call(_stop, {...sessionArgs(_target(sessionId)), 'runId': runId});
  @override
  Future<ChildTranscript> childTranscript(String sessionId) =>
      client.call(_child, sessionArgs(_target(sessionId)));
  @override
  Future<Params> feedback(String sessionId) =>
      client.call(_feedback, sessionArgs(_target(sessionId)));

  @override
  Params? settledResult(String sessionId, SessionBackgroundRun run) {
    final state = container.read(chatPanelSessionProvider(_target(sessionId)));
    if (state == null) {
      return null;
    }
    for (final message in state.messages.reversed) {
      for (final block in message.blocks.whereType<AiToolCallBlock>()) {
        if (block.callId == run.callId) {
          final data = block.metadata?['background_run'];
          return data is Params && data['run_id'] == run.runId
              ? data['result'] as Params?
              : null;
        }
      }
    }
    return null;
  }
}
