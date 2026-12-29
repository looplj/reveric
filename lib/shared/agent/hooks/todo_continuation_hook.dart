// 职责: Agent Todo 结束检查 — 记录结束时未完成 Todo 的快照，启用时以 system-remind 续跑。
// 关联文件:
//   lib/shared/agent/agent_hook.dart
//   lib/shared/agent/message.dart
//   lib/shared/models/todo.dart
//   lib/shared/services/ai/chat_turn_runner.dart
//   lib/shared/services/ai/trace_reporter_service.dart

import 'dart:async';

import '../../logger/app_logger.dart';
import '../../models/todo.dart';
import '../../utils/random_id.dart';
import '../agent_event.dart' show AgentRoundResult;
import '../agent_hook.dart';
import '../message.dart';

final _log = AppLogger.forModule('TodoContinuationHook');

/// 结束时存在未完成 Todo 后的处置结果。
enum TodoContinuationDecision {
  continued,
  disabled,
  limit_reached,
  no_progress_limit_reached,
  ask_user_unanswered,
  waiting_for_input,
  waiting_for_background,
}

/// Agent 正常结束时仍有未完成 Todo 的快照，只含计数，不含 Todo 正文。
class UnfinishedTodoSnapshot {
  const UnfinishedTodoSnapshot({
    required this.totalCount,
    required this.pendingCount,
    required this.inProgressCount,
    required this.requestCount,
    required this.toolCallCount,
    required this.endsWithQuestion,
    required this.continuationCount,
    required this.consecutiveNoProgress,
    required this.decision,
  });

  final int totalCount;
  final int pendingCount;
  final int inProgressCount;

  /// 本次 process 内的 LLM 请求次数（含已续跑的轮次）。
  final int requestCount;
  final int toolCallCount;

  /// 仅保留原有诊断字段，标点不参与续跑决策。
  final bool endsWithQuestion;

  /// 本次结束检查之前已续跑的次数。
  final int continuationCount;

  /// 连续多少次续跑未产生工具调用，首次结束检查为 0。
  final int consecutiveNoProgress;
  final TodoContinuationDecision decision;

  Map<String, Object> toTraceJson() => {
    'total': totalCount,
    'unfinished': pendingCount + inProgressCount,
    'pending': pendingCount,
    'in_progress': inProgressCount,
    'ends_with_question': endsWithQuestion,
    'continuation_count': continuationCount,
    'consecutive_no_progress': consecutiveNoProgress,
    'decision': decision.name,
  };
}

class TodoContinuationHook extends AgentHook {
  TodoContinuationHook({
    required this.loadTodos,
    this.enabled = true,
    this.maxConsecutiveNoProgress = 2,
    this.maxTotalContinuations = 8,
    this.onUnfinishedAtDone,
  });

  final FutureOr<List<Todo>> Function() loadTodos;

  /// 为 false 时只上报快照，不追加续跑。
  final bool enabled;
  final int maxConsecutiveNoProgress;
  final int maxTotalContinuations;
  final FutureOr<void> Function(UnfinishedTodoSnapshot snapshot)?
  onUnfinishedAtDone;

  int _continuationCount = 0;
  int _consecutiveNoProgress = 0;
  int? _toolCallsAtContinuation;
  int _requestCount = 0;
  int _toolCallCount = 0;
  TodoContinuationDecision? _stopReason;
  TodoContinuationDecision? Function()? _deferReason;

  /// 一个 process 可以接管多条用户消息。每次接管重置续跑额度，保留 process 诊断计数。
  void configureForTurn({
    required bool interactive,
    required TodoContinuationDecision? Function() deferReason,
  }) {
    _resetTurn();
    _stopReason = interactive ? null : TodoContinuationDecision.disabled;
    _deferReason = deferReason;
  }

  @override
  FutureOr<HookAction<AgentRoundResult>> afterLLM(AgentRoundResult round) {
    _requestCount += 1;
    return const HookAction.proceed();
  }

  @override
  FutureOr<HookAction<AfterToolCallContext>> afterToolCall(
    AfterToolCallContext ctx,
  ) {
    _toolCallCount += 1;
    // 超时可能返回 ok=true 和推荐选项。只有用户实际回答后才允许追加续跑。
    if (ctx.source == AgentToolSource.builtin &&
        ctx.call.toolName == 'AskUser' &&
        (ctx.result['cancelled'] == true || ctx.result['resolution'] != null)) {
      _stopReason ??= TodoContinuationDecision.ask_user_unanswered;
    }
    return const HookAction.proceed();
  }

  TodoContinuationDecision _decision() {
    if (!enabled) {
      return TodoContinuationDecision.disabled;
    }
    final reason = _stopReason ?? _deferReason?.call();
    if (reason != null) {
      return reason;
    }
    if (_continuationCount >= maxTotalContinuations) {
      return TodoContinuationDecision.limit_reached;
    }
    if (_consecutiveNoProgress >= maxConsecutiveNoProgress) {
      return TodoContinuationDecision.no_progress_limit_reached;
    }
    return TodoContinuationDecision.continued;
  }

  @override
  Future<void> beforeDone(BeforeDoneContext ctx) async {
    late final List<Todo> todos;
    try {
      todos = await loadTodos();
    } catch (error, stackTrace) {
      _log.warning(
        'load todos before completion failed error=$error\n$stackTrace',
      );
      return;
    }
    final unfinished = todos
        .where((todo) => !todo.isCompleted && !todo.isCancelled)
        .toList();
    if (unfinished.isEmpty) {
      return;
    }

    // 只比较相邻两次结束检查之间的工具调用。只读调用也会重置连续计数，
    // 因此每个用户回合的总续跑次数始终单独封顶。
    if (_toolCallsAtContinuation != null) {
      _consecutiveNoProgress = _toolCallsAtContinuation == _toolCallCount
          ? _consecutiveNoProgress + 1
          : 0;
      _toolCallsAtContinuation = null;
    }
    final decision = _decision();
    final snapshot = UnfinishedTodoSnapshot(
      totalCount: todos.length,
      pendingCount: unfinished.where((todo) => todo.isPending).length,
      inProgressCount: unfinished.where((todo) => todo.isInProgress).length,
      requestCount: _requestCount,
      toolCallCount: _toolCallCount,
      endsWithQuestion: _endsWithQuestion(ctx.finalText),
      continuationCount: _continuationCount,
      consecutiveNoProgress: _consecutiveNoProgress,
      decision: decision,
    );

    if (decision == TodoContinuationDecision.continued) {
      _continuationCount += 1;
      _toolCallsAtContinuation = _toolCallCount;
      ctx.followUp(
        AgentMessage.user(
          id: buildRandomId('todo_continue'),
          content: buildTodoContinuationRemind(unfinished),
          type: AgentMessageType.continuation,
        ),
      );
    }

    try {
      await onUnfinishedAtDone?.call(snapshot);
    } catch (error, stackTrace) {
      // 匿名诊断记录失败不能影响 Agent 的结束或续跑。
      _log.warning('report unfinished todos failed error=$error\n$stackTrace');
    }
  }

  void _resetTurn() {
    _continuationCount = 0;
    _consecutiveNoProgress = 0;
    _toolCallsAtContinuation = null;
    _stopReason = null;
    _deferReason = null;
  }

  @override
  void onEnd() {
    _resetTurn();
    _requestCount = 0;
    _toolCallCount = 0;
  }

  bool _endsWithQuestion(String text) {
    final trimmed = text.trimRight();
    return trimmed.endsWith('?') || trimmed.endsWith('？');
  }
}

String buildTodoContinuationRemind(List<Todo> todos) {
  final lines = todos
      .map((todo) => '- [${todo.status}] (${todo.priority}) ${todo.content}')
      .join('\n');
  return '''
<system-remind type='todo_continuation'>
你准备结束本轮，但 Todo 列表中仍有未完成项：
$lines

请核对用户最新要求和实际进度。本提醒不代表用户授权。
- 在已授权范围内能继续时，立即调用工具推进下一项，不要只复述计划。
- 需要用户确认或补充信息才能继续时，调用 AskUser 并等待回复。
- 已完成或不再需要的任务，用 TodoWrite 更新为 completed 或 cancelled。
- 确实无法继续时，说明阻塞原因，不要重复尝试或把受阻任务标为完成。
</system-remind>''';
}
