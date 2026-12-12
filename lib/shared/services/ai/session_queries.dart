// 职责: 提供会话运行态快照，统一观察执行阶段、单槽队列、工具审批与 AskUser。
// 关联文件:
//   lib/shared/services/ai/session_commands.dart
//   lib/shared/providers/ai_providers.dart
//   lib/shared/providers/session_access.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/ask_user_models.dart';
import '../../models/work_ref.dart';
import '../../providers/ai_providers.dart';
import 'session_commands.dart';

enum SessionPhase { idle, running, cancelling }

typedef SessionApproval = ({
  SessionApprovalRef ref,
  String action,
  String toolName,
  bool resolving,
});

typedef SessionQuestion = ({
  SessionQuestionRef ref,
  List<AskUserQuestion> questions,
  DateTime startedAt,
});

final class SessionRuntimeSnapshot {
  const SessionRuntimeSnapshot({
    required this.phase,
    this.queued,
    this.approvals = const [],
    this.questions = const [],
    this.isPreparingQueuedMessage = false,
    this.isSessionMutationInFlight = false,
    this.activeToolExecutions = 0,
  });

  final SessionPhase phase;
  final SessionQueuedInput? queued;
  final List<SessionApproval> approvals;
  final List<SessionQuestion> questions;
  final bool isPreparingQueuedMessage;
  final bool isSessionMutationInFlight;
  final int activeToolExecutions;

  bool get isRequestInFlight => phase == SessionPhase.running;
  bool get isEditing =>
      phase != SessionPhase.idle ||
      activeToolExecutions > 0 ||
      isSessionMutationInFlight;
}

abstract interface class SessionQueries {
  Stream<SessionRuntimeSnapshot> watchRuntime(SessionRef target);
}

final class LocalSessionQueries implements SessionQueries {
  LocalSessionQueries(this._container, this._owner);

  final ProviderContainer _container;
  final SessionOwnerLookup _owner;

  @override
  Stream<SessionRuntimeSnapshot> watchRuntime(SessionRef target) async* {
    if (await _owner(target) == null) {
      throw StateError('session_unavailable');
    }
    final id = target.sessionId;
    final updates = StreamController<SessionRuntimeSnapshot>();
    late final ProviderSubscription<AiChatRuntimeState> listener;
    void publish() {
      if (listener.closed || updates.isClosed) {
        return;
      }
      final state = _container.read(aiChatRuntimeProvider(id));
      final runtime = _container.read(aiChatRuntimeProvider(id).notifier);
      final broker = _container.read(aiToolApprovalControllerProvider);
      final queued = state.queuedMessage;
      updates.add(
        SessionRuntimeSnapshot(
          phase: state.isRequestInFlight
              ? SessionPhase.running
              : runtime.hasActiveRequest
              ? SessionPhase.cancelling
              : SessionPhase.idle,
          queued: queued == null
              ? null
              : SessionQueuedInput.fromMessage(queued),
          isPreparingQueuedMessage: state.isPreparingQueuedMessage,
          isSessionMutationInFlight: state.isSessionMutationInFlight,
          activeToolExecutions: state.activeToolExecutions,
          approvals: List.unmodifiable([
            for (final request in broker.pendingFor(id))
              (
                ref: (session: target, approvalId: request.approvalId),
                action: request.action,
                toolName: request.toolName,
                resolving: request.resolving,
              ),
          ]),
          questions: List.unmodifiable([
            for (final pending in runtime.pendingAskUserRequests.values)
              (
                ref: (
                  session: target,
                  runId: pending.runId,
                  instanceId: pending.instanceId,
                  callId: pending.request.callId,
                ),
                questions: List<AskUserQuestion>.unmodifiable(
                  pending.request.questions,
                ),
                startedAt: pending.startedAt,
              ),
          ]),
        ),
      );
    }

    listener = _container.listen(
      aiChatRuntimeProvider(id),
      (_, _) => publish(),
    );
    final approvals = _container
        .read(aiToolApprovalControllerProvider)
        .stream
        .listen((_) => publish(), onDone: updates.close);
    try {
      // 先监听后读取，保证首帧与后续更新之间没有空档。
      publish();
      yield* updates.stream;
    } finally {
      listener.close();
      await approvals.cancel();
      await updates.close();
    }
  }
}
