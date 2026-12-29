// 职责: 提供会话运行态快照，统一观察执行阶段、单槽队列、待办、工具审批与 AskUser。
// 关联文件:
//   lib/shared/services/ai/session_commands.dart
//   lib/shared/providers/ai_providers.dart
//   lib/shared/providers/session_access.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../agent/tool_approval.dart';
import '../../heuristic/chat_next_action.dart';
import '../../models/ask_user_models.dart';
import '../../models/tool_permission.dart';
import '../../models/todo.dart';
import '../../models/work_ref.dart';
import '../../providers/ai_providers.dart';
import '../../providers/todo_providers.dart';
import 'session_commands.dart';
import 'tool_operations.dart';

enum SessionPhase { idle, running, cancelling }

/// 只保留冻结的展示数据。保存规则和完成请求的回调留在执行端。
final class SessionApproval {
  const SessionApproval({
    required this.ref,
    required this.callId,
    required this.action,
    required this.toolName,
    required this.permissionContext,
    required this.targetPath,
    required this.arguments,
    this.targetLabel,
    this.resolving = false,
    this.saveFailed = false,
  });

  factory SessionApproval.fromRequest(
    SessionRef target,
    AiToolApprovalRequest request,
  ) => SessionApproval(
    ref: (session: target, approvalId: request.approvalId),
    callId: request.displayCallId ?? request.callId,
    action: request.action,
    toolName: request.toolName,
    permissionContext: request.permissionContext,
    targetPath: request.targetPath,
    targetLabel: request.targetLabel,
    arguments: request.arguments,
    resolving: request.resolving,
    saveFailed: request.saveFailed,
  );

  final SessionApprovalRef ref;
  String get approvalId => ref.approvalId;
  final String callId, action, toolName, targetPath;
  final String? targetLabel;
  final ToolPermissionContext permissionContext;
  final Map<String, dynamic> arguments;
  final bool resolving, saveFailed;
}

/// 工具条和消息回执共用同一份不可变投影，运行对象只留在执行端。
typedef SessionOperation = ({
  String runId,
  String callId,
  String kind,
  String target,
  String? capability,
  ToolOperationStatus status,
  bool approvalRequested,
  Map<String, dynamic>? result,
});

SessionOperation describeSessionOperation(ToolOperationRecord run) => (
  runId: run.runId,
  callId: run.displayCallId ?? run.callId,
  kind: run.kind,
  target: run.targetLabel ?? run.targetPath,
  capability: run.capability,
  status: run.status,
  approvalRequested: run.approvalRequested,
  result: run.result,
);

typedef SessionQuestion = ({
  SessionQuestionRef ref,
  String blockId,
  List<AskUserQuestion> questions,
  DateTime startedAt,
});

/// 同一轮的提示和按钮共享一次生成。采纳或忽略只影响当前设备，不投影到其他设备。
final class SessionNextActions {
  const SessionNextActions({
    required this.requestId,
    this.prompt,
    this.buttons = const [],
  });

  final int requestId;
  final String? prompt;
  final List<ChatNextAction> buttons;

  static SessionNextActions? fromRuntime(AiChatRuntimeState state) {
    if (state.nextActions.isEmpty) {
      return null;
    }
    final inline = state.inlineAction;
    final target = inline?.target;
    return SessionNextActions(
      requestId: state.requestSequence,
      prompt: target is PromptActionTarget ? target.prompt : null,
      buttons: List.unmodifiable(
        state.nextActions.where((action) => action != inline),
      ),
    );
  }
}

final class SessionRuntimeSnapshot {
  const SessionRuntimeSnapshot({
    required this.phase,
    this.queued,
    this.approvals = const [],
    this.questions = const [],
    this.operations = const [],
    this.todos = const [],
    this.nextActions,
    this.isPreparingQueuedMessage = false,
    this.isSessionMutationInFlight = false,
    this.activeToolExecutions = 0,
  });

  final SessionPhase phase;
  final SessionQueuedInput? queued;
  final List<SessionApproval> approvals;
  final List<SessionQuestion> questions;
  final List<SessionOperation> operations;
  final List<Todo> todos;
  final SessionNextActions? nextActions;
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
    ToolOperationState? lastOperations;
    List<SessionOperation> operations = const [];
    List<Todo>? todos;
    void publish() {
      final currentTodos = todos;
      if (currentTodos == null || listener.closed || updates.isClosed) {
        return;
      }
      final state = _container.read(aiChatRuntimeProvider(id));
      final runtime = _container.read(aiChatRuntimeProvider(id).notifier);
      final broker = _container.read(aiToolApprovalControllerProvider);
      final queued = state.queuedMessage;
      if (!identical(lastOperations, state.operations)) {
        lastOperations = state.operations;
        operations = List.unmodifiable(
          state.operations.runs.map(describeSessionOperation),
        );
      }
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
          operations: operations,
          todos: currentTodos,
          nextActions: SessionNextActions.fromRuntime(state),
          approvals: List.unmodifiable([
            for (final request in broker.pendingFor(id))
              SessionApproval.fromRequest(target, request),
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
                blockId: pending.blockId,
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
    // 和本机面板共用同一份待办，首帧等待读取完成，后续只在待办变化时复制。
    final todoListener = _container.listen(
      sessionTodosProvider(id),
      (_, next) => next.when(
        data: (items) {
          todos = List.unmodifiable(items);
          publish();
        },
        loading: () {},
        error: updates.addError,
      ),
      fireImmediately: true,
    );
    final detachViewer = _container
        .read(aiChatRuntimeProvider(id).notifier)
        .attachNextActionViewer();
    try {
      yield* updates.stream;
    } finally {
      detachViewer();
      todoListener.close();
      listener.close();
      await approvals.cancel();
      await updates.close();
    }
  }
}
