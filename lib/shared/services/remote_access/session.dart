// 职责: 将会话订阅、发送、队列与审批请求路由到作品所在设备。
// 关联文件:
//   lib/shared/providers/session_access.dart
//   lib/shared/services/ai/session_commands.dart
//   lib/shared/services/remote_access/routes.dart
//   lib/shared/services/remote_access/session_codec.dart
//   lib/shared/services/remote_access/history.dart

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/ask_user_models.dart';
import '../../models/tool_permission.dart';
import '../../models/work_ref.dart';
import '../../providers/session_access.dart';
import '../ai/session_commands.dart';
import '../ai/session_queries.dart';
import 'history.dart';
import 'media.dart';
import 'models.dart';
import 'rpc.dart';
import 'session_codec.dart';
import 'tools.dart';

final _submit = RemoteMethod<SubmitOutcome>(
  'session.submit',
  encodeReceipt,
  decodeReceipt,
);
final _runtime = RemoteMethod<Params>(
  'session.runtime',
  (v) => v,
  (v) => v as Params,
);
final _stop = RemoteMethod<SessionQueuedInput?>(
  'session.stop',
  encodeQueue,
  decodeQueue,
);
final _clear = RemoteMethod<SessionQueuedInput?>(
  'session.clearQueue',
  encodeQueue,
  decodeQueue,
);
final _rollback = RemoteMethod<String?>(
  'session.rollback',
  (v) => v,
  (v) => v as String?,
);
RemoteMethod<void> _action(String name) =>
    RemoteMethod<void>(name, (_) => null, (_) {});
final _pause = _action('session.pause');
final _sendNow = _action('session.sendQueuedNow');
final _cancel = _action('session.cancelOperation');
RemoteMethod<DecisionOutcome> _decision(String name) =>
    RemoteMethod<DecisionOutcome>(
      name,
      (v) => v.name,
      (v) => DecisionOutcome.values.byName(v as String),
    );
final _approve = _decision('session.approve');
final _answer = _decision('session.answer');
final _cancelQuestion = _decision('session.cancelQuestion');

void registerSessionRoutes(RemoteRouter router, ProviderContainer container) {
  registerHistory(router, container);
  registerModels(router, container);
  registerSessionTools(router, container);
  registerSessionMedia(router, container);
  router.stream(_runtime, (args) {
    final target = localSession(args);
    return container
        .read(sessionQueriesProvider(target.work))
        .watchRuntime(target)
        .map(encodeRuntime);
  });

  void command<T>(
    RemoteMethod<T> method,
    Future<T> Function(SessionCommands, SessionRef, Params) run,
  ) {
    router.handle(method, (args) {
      final target = localSession(args);
      return run(
        container.read(sessionCommandsProvider(target.work)),
        target,
        args,
      );
    }, command: method == _submit);
  }

  command(_submit, (c, t, a) async => c.submit(t, await decodeInput(a)));
  command(_stop, (c, t, _) => c.stop(t));
  command(_clear, (c, t, _) => c.clearQueue(t));
  command(_pause, (c, t, _) => c.pauseOnExit(t));
  command(
    _sendNow,
    (c, t, a) => c.sendQueuedNow(t, decodeWorkspace(a['workspace'])),
  );
  command(_cancel, (c, t, a) => c.cancelOperation(t, a['runId']));
  command(_rollback, (c, t, a) => c.rollbackTurn(t, a['messageId']));
  command(_approve, (c, t, a) {
    final scope = a['scope'] as Params?;
    return c.approve(
      (session: t, approvalId: a['approvalId'] as String),
      allow: a['allow'],
      scope: scope == null
          ? null
          : ToolPermissionScope(
              ToolPermissionScopeType.values.byName(scope['type']),
              workId: scope['workId'],
              id: scope['id'],
            ),
    );
  });
  command(
    _answer,
    (c, t, a) => c.answer(
      questionRef(t, a),
      (a['answers'] as List)
          .cast<Params>()
          .map(AskUserAnswer.fromJson)
          .toList(),
    ),
  );
  command(_cancelQuestion, (c, t, a) => c.cancelQuestion(questionRef(t, a)));
}

final class RemoteSessionQueries implements SessionQueries {
  const RemoteSessionQueries(this.client);
  final RemoteClient client;

  @override
  Stream<SessionRuntimeSnapshot> watchRuntime(SessionRef target) => client
      .watch(_runtime, sessionArgs(target))
      .map((data) => decodeRuntime(target, data));
}

final class RemoteSessionCommands implements SessionCommands {
  RemoteSessionCommands(this.client);
  final RemoteClient client;

  Future<T> _send<T>(
    RemoteMethod<T> method,
    SessionRef target, [
    Params args = const {},
  ]) => client.call(method, {...sessionArgs(target), ...args});

  @override
  Future<SubmitOutcome> submit(SessionRef target, SessionInput input) async {
    if (input.draft.hasAudio) {
      return const SubmitRejected('audio_unsupported');
    }
    final files = <Uint8List>[];
    for (final attachment in input.draft.attachments.values) {
      files.add(await attachment.readBytes());
    }
    return client.call(
      _submit,
      {...sessionArgs(target), ...encodeInput(input)},
      commandId: input.commandId,
      attachments: files,
    );
  }

  @override
  Future<SessionQueuedInput?> stop(SessionRef target) => _send(_stop, target);
  @override
  Future<SessionQueuedInput?> clearQueue(SessionRef target) =>
      _send(_clear, target);
  @override
  Future<void> pauseOnExit(SessionRef target) => _send(_pause, target);
  @override
  Future<void> sendQueuedNow(SessionRef target, ChatPanelWorkspace workspace) =>
      _send(_sendNow, target, {'workspace': encodeWorkspace(workspace)});
  @override
  Future<String?> rollbackTurn(SessionRef target, String messageId) =>
      _send(_rollback, target, {'messageId': messageId});
  @override
  Future<void> cancelOperation(SessionRef target, String runId) =>
      _send(_cancel, target, {'runId': runId});
  @override
  Future<DecisionOutcome> cancelQuestion(SessionQuestionRef question) =>
      _send(_cancelQuestion, question.session, questionArgs(question));
  @override
  Future<DecisionOutcome> answer(
    SessionQuestionRef question,
    List<AskUserAnswer> answers,
  ) => _send(_answer, question.session, {
    ...questionArgs(question),
    'answers': answers.map((a) => a.toJson()).toList(),
  });
  @override
  Future<DecisionOutcome> approve(
    SessionApprovalRef approval, {
    required bool allow,
    ToolPermissionScope? scope,
  }) => _send(_approve, approval.session, {
    'approvalId': approval.approvalId,
    'allow': allow,
    if (scope != null)
      'scope': {
        'type': scope.type.name,
        'workId': scope.workId,
        'id': scope.id,
      },
  });
}
