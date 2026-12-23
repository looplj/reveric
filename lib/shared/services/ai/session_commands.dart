// 职责: 定义会话命令和业务回执，通过现有聊天执行链驱动无页面会话。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/ai/chat_session_controller.dart
//   lib/shared/widgets/ai/chat/chat_send_completion_guard.dart

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart' show Value;

import '../../agent/agent_tool_dispatcher.dart' show ToolExecutionContext;
import '../../agent/tool_approval.dart';
import '../../database/app_database.dart' show Novel, AiChatSession;
import '../../heuristic/chat_next_action.dart';
import '../../logger/app_logger.dart';
import '../../models/agent_rule.dart';
import '../../models/ai_chat_models.dart';
import '../../models/ask_user_models.dart';
import '../../models/tool_permission.dart';
import '../../models/work_ref.dart';
import '../../providers/agent_rule_providers.dart';
import '../../providers/ai_providers.dart' hide AiChatSession;
import '../../providers/async_read.dart';
import '../../providers/novel_providers.dart';
import '../../providers/settings_providers.dart';
import '../../utils/random_id.dart';
import 'chat_panel_commands.dart' show LocalChatPanelCommands;
import 'chat_session_controller.dart'
    show ChatHost, ChatSessionController, DefaultChatComposerStore;
import 'session_history_queries.dart' show restoreChatHistory;
import 'session_input.dart';
import 'tools.dart' show CrossWorkAccess, CrossWorkAccessException;

export 'session_input.dart';

final _log = AppLogger.forModule('SessionCommands');

typedef SessionApprovalRef = ({SessionRef session, String approvalId});
typedef SessionQuestionRef = ({
  SessionRef session,
  int runId,
  String instanceId,
  String callId,
});

enum DecisionOutcome { applied, already_resolved, expired, not_found }

abstract interface class SessionCommands {
  Future<SubmitOutcome> submit(SessionRef target, SessionInput input);
  Future<void> sendQueuedNow(SessionRef target, ChatPanelWorkspace workspace);
  Future<void> pauseOnExit(SessionRef target);
  Future<String?> rollbackTurn(SessionRef target, String messageId);
  Future<SessionQueuedInput?> stop(SessionRef target);
  Future<SessionQueuedInput?> clearQueue(SessionRef target);
  Future<void> cancelOperation(SessionRef target, String runId);
  Future<DecisionOutcome> cancelQuestion(SessionQuestionRef question);
  Future<DecisionOutcome> approve(
    SessionApprovalRef approval, {
    required bool allow,
    ToolPermissionScope? scope,
  });
  Future<DecisionOutcome> answer(
    SessionQuestionRef question,
    List<AskUserAnswer> answers,
  );
}

/// 在装配层核对活动作品、持久化会话与归属，拒绝对其他来源或其他作品的操作。
typedef SessionOwnerLookup =
    Future<({Novel novel, AiChatSession? session})?> Function(
      SessionRef target, {
      bool allowDraft,
    });

final class LocalSessionCommands implements SessionCommands {
  LocalSessionCommands(
    this._container,
    this._owner,
    this._works,
    this._admissions,
  );

  final ProviderContainer _container;
  final SessionOwnerLookup _owner;
  final CrossWorkAccess _works;
  final Map<SessionRef, Future<SubmitOutcome>> _admissions;

  @override
  Future<SubmitOutcome> submit(SessionRef target, SessionInput input) async {
    // 首次加载和接收判定按提交顺序执行。已启动即放行下一条，无需等模型回复。
    final previous = _admissions[target];
    final receipt = Completer<SubmitOutcome>();
    _admissions[target] = receipt.future;
    try {
      if (previous != null) {
        await previous;
      }
      unawaited(_execute(target, input, receipt));
      return await receipt.future;
    } finally {
      if (identical(_admissions[target], receipt.future)) {
        _admissions.remove(target);
      }
    }
  }

  Future<void> _execute(
    SessionRef target,
    SessionInput input,
    Completer<SubmitOutcome> receipt,
  ) async {
    String? createdId;
    try {
      if (input.draft.text.trim().isEmpty && input.handoff == null) {
        receipt.complete(const SubmitRejected('empty_input'));
        return;
      }
      final result = await _withController<SubmitOutcome>(
        target,
        sendWorkspace: input.workspace,
        input: input,
        onCreated: (id) async => createdId = id,
        action: (controller) async {
          final model = input.model;
          final id = controller.scope.activeSessionId;
          if (model != null &&
              _container
                  .read(aiChatRuntimeProvider(id).notifier)
                  .hasActiveRequest) {
            final session = _container.read(aiChatSessionProvider(id));
            if (!model.hasSameModelAs(session) ||
                model.reasoningEffort != session.reasoningEffort) {
              return const SubmitRejected('model_switch_in_flight');
            }
          }
          return controller.send(
            input.draft.text,
            draft: input.draft,
            pendingModelSelection: model,
            onStarted: receipt.complete,
          );
        },
      );
      if (!receipt.isCompleted) {
        receipt.complete(
          result is SubmitRejected && createdId != null
              ? SubmitRejected(result.code, sessionId: createdId)
              : result,
        );
      }
    } catch (error, stack) {
      _log.error(
        'session execution failed session=${target.sessionId}',
        error: error,
        stackTrace: stack,
      );
      if (!receipt.isCompleted) {
        receipt.complete(
          SubmitRejected(
            error is CrossWorkAccessException
                ? error.errorCode
                : 'session_unavailable',
            sessionId: createdId,
          ),
        );
      }
    }
  }

  Future<AiSessionContext> _sendContext(String novelId, String path) async {
    final (rules, settings, count) = await (
      _container.readFuture(agentRulesStreamProvider(path).future),
      _container.readFuture(appSettingsProvider.future),
      _container.readFuture(
        novelChatSessionCountProvider(
          novelId: novelId,
          databasePath: path,
        ).future,
      ),
    ).wait;
    return AiSessionContext(
      userRules: rules.formatForPrompt(),
      username: settings.username,
      novelChatSessionCount: count,
    );
  }

  /// 执行端持有作品和会话，回执发出后继续保活到最后一轮队列接力结束。
  Future<T> _withController<T>(
    SessionRef target, {
    ChatPanelWorkspace? sendWorkspace,
    SessionInput? input,
    Future<void> Function(String?)? onCreated,
    required Future<T> Function(ChatSessionController controller) action,
  }) async {
    final owner = await _owner(target, allowDraft: input != null);
    if (owner == null) {
      throw StateError('session_unavailable');
    }
    final novel = owner.novel;
    final metadata = owner.session;
    // 外部草稿不能复用执行端正在编辑的同名临时会话。
    final id = metadata?.id ?? '__new__${buildRandomId('source_draft')}';
    final lease = await _works.acquire(novel.id);
    try {
      final path = lease.work.databasePath;
      final runtime = _container.read(aiChatRuntimeProvider(id).notifier);
      final release = runtime.retainSessionEntry();
      final session = _container.listen(aiChatSessionProvider(id), (_, _) {});
      try {
        if (metadata != null && !session.read().isLoaded) {
          runtime.invalidateAgent();
          await restoreChatHistory(_container, session, metadata, path);
        }
        final panel = LocalChatPanelCommands(
          _container,
          (work: target.work, sessionId: id),
          novel.copyWith(contentDatabasePath: Value(path)),
          sendWorkspace == null
              ? const AiSessionContext()
              : await _sendContext(novel.id, path),
        );
        if (metadata == null) {
          panel.initializeDraft(input!.handoff);
        }
        final store = DefaultChatComposerStore(originId: input?.originId)
          ..pendingHandoff = input?.handoff
          ..attachedReferences = input?.references ?? const [];
        return await action(
          panel.controller((
            host: ChatHost(
              clearComposer: () {},
              focusComposer: () {},
              openModelSelector: () {},
              resetScroll: () {},
              isMounted: () => false,
              onActiveSessionIdChanged: onCreated,
            ),
            store: store,
            workspace: sendWorkspace ?? emptyChatWorkspace,
            nextActions: const ChatNextActionEnvironment(),
          ), fromSessionCommand: true),
        );
      } finally {
        session.close();
        release();
      }
    } finally {
      await lease.release();
    }
  }

  @override
  Future<void> sendQueuedNow(SessionRef target, ChatPanelWorkspace workspace) =>
      _withController(
        target,
        sendWorkspace: workspace,
        action: (controller) => controller.sendQueuedMessageNow(),
      );

  @override
  Future<String?> rollbackTurn(SessionRef target, String messageId) =>
      _withController(
        target,
        action: (controller) =>
            controller.rollbackTurnAndPrepareResend(messageId),
      );

  @override
  Future<void> pauseOnExit(SessionRef target) async {
    if (await _owner(target) == null) {
      throw StateError('session_unavailable');
    }
    await _container
        .read(aiChatRuntimeProvider(target.sessionId).notifier)
        .stopAll(source: AiChatCancelSource.exitPause);
  }

  @override
  Future<SessionQueuedInput?> stop(SessionRef target) async {
    if (await _owner(target) == null) {
      throw StateError('session_unavailable');
    }
    final removed = ChatSessionController.stopSession(
      _container,
      target.sessionId,
    );
    return removed == null ? null : SessionQueuedInput.fromMessage(removed);
  }

  @override
  Future<SessionQueuedInput?> clearQueue(SessionRef target) async {
    if (await _owner(target) == null) {
      throw StateError('session_unavailable');
    }
    final removed = _container
        .read(aiChatRuntimeProvider(target.sessionId).notifier)
        .clearQueuedMessage(restore: true);
    return removed == null ? null : SessionQueuedInput.fromMessage(removed);
  }

  @override
  Future<DecisionOutcome> approve(
    SessionApprovalRef approval, {
    required bool allow,
    ToolPermissionScope? scope,
  }) async {
    if (await _owner(approval.session) == null) {
      return DecisionOutcome.not_found;
    }
    final broker = _container.read(aiToolApprovalControllerProvider);
    final id = approval.session.sessionId;
    final request = broker
        .pendingFor(id)
        .where((r) => r.approvalId == approval.approvalId)
        .firstOrNull;
    if (request == null) {
      return switch (broker.finished(id, approval.approvalId)) {
        ToolApprovalOutcome.allowed ||
        ToolApprovalOutcome.denied => DecisionOutcome.already_resolved,
        ToolApprovalOutcome.cancelled ||
        ToolApprovalOutcome.recheck => DecisionOutcome.expired,
        null => DecisionOutcome.not_found,
      };
    }
    return await broker.resolve(request, allow: allow, scope: scope)
        ? DecisionOutcome.applied
        : DecisionOutcome.already_resolved;
  }

  @override
  Future<void> cancelOperation(SessionRef target, String runId) async {
    if (await _owner(target) == null) {
      throw StateError('session_unavailable');
    }
    final id = target.sessionId;
    _container
        .read(aiChatRuntimeProvider(id).notifier)
        .operations
        .cancel(
          runId,
          ToolExecutionContext(sessionId: id, operationOwnerSessionId: id),
        );
  }

  @override
  Future<DecisionOutcome> cancelQuestion(SessionQuestionRef question) =>
      _resolveQuestion(question, null);

  @override
  Future<DecisionOutcome> answer(
    SessionQuestionRef question,
    List<AskUserAnswer> answers,
  ) => _resolveQuestion(question, answers);

  Future<DecisionOutcome> _resolveQuestion(
    SessionQuestionRef question,
    List<AskUserAnswer>? answers,
  ) async {
    final frozen = answers == null
        ? null
        : List<AskUserAnswer>.unmodifiable(
            answers.map(
              (a) => AskUserAnswer(
                questionId: a.questionId,
                answer: a.answer,
                selectedOptions: a.selectedOptions == null
                    ? null
                    : List.unmodifiable(a.selectedOptions!),
              ),
            ),
          );
    if (await _owner(question.session) == null) {
      return DecisionOutcome.not_found;
    }
    final runtime = _container.read(
      aiChatRuntimeProvider(question.session.sessionId).notifier,
    );
    final pending = runtime.pendingAskUserRequests[question.callId];
    if (pending == null ||
        pending.runId != question.runId ||
        pending.instanceId != question.instanceId) {
      return switch (runtime.questionExpired(
        question.runId,
        question.instanceId,
        question.callId,
      )) {
        true => DecisionOutcome.expired,
        false => DecisionOutcome.already_resolved,
        null => DecisionOutcome.not_found,
      };
    }
    pending.checkDeadline();
    if (pending.isCompleted) {
      return DecisionOutcome.expired;
    }
    if (frozen == null) {
      // 用户取消与整个运行被中断是两种不同的 AskUser 结果。
      pending.complete(const AskUserResult(ok: false, cancelled: true));
      return DecisionOutcome.applied;
    }
    final byId = {for (final answer in frozen) answer.questionId: answer};
    if (byId.length != frozen.length ||
        byId.length != pending.request.questions.length) {
      throw ArgumentError('invalid_answers');
    }
    for (final item in pending.request.questions) {
      final answer = byId[item.id];
      final options = answer?.selectedOptions ?? const [];
      final hasText = answer?.answer?.trim().isNotEmpty == true;
      if (answer == null ||
          (!hasText && options.isEmpty) ||
          (hasText && !item.allowFreeText) ||
          (!item.multiSelect && options.length > 1) ||
          options.any(
            (label) =>
                item.options?.any((option) => option.label == label) != true,
          )) {
        throw ArgumentError('invalid_answers');
      }
    }
    pending.complete(AskUserResult(ok: true, answers: frozen));
    return DecisionOutcome.applied;
  }
}
