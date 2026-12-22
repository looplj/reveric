// 职责: 定义会话命令和业务回执，通过现有聊天执行链驱动无页面会话。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/ai/chat_session_controller.dart
//   lib/shared/widgets/ai/chat/chat_send_completion_guard.dart

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../agent/tool_approval.dart';
import '../../database/app_database.dart' show Novel;
import '../../logger/app_logger.dart';
import '../../models/agent_rule.dart';
import '../../models/ai_chat_models.dart';
import '../../models/ai_session_mode.dart';
import '../../models/ask_user_models.dart';
import '../../models/tool_permission.dart';
import '../../models/work_ref.dart';
import '../../providers/ai_providers.dart';
import '../../providers/novel_providers.dart';
import '../../providers/prompt_template_provider.dart';
import '../../providers/subagent_providers.dart';
import 'chat_prompt_builder.dart';
import 'chat_session_controller.dart'
    show ChatHost, ChatScope, ChatSessionController, DefaultChatComposerStore;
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
  Future<SessionQueuedInput?> stop(SessionRef target);
  Future<SessionQueuedInput?> clearQueue(SessionRef target);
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
typedef SessionOwnerLookup = Future<Novel?> Function(SessionRef target);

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
    try {
      final novel = await _owner(target);
      if (novel == null) {
        receipt.complete(const SubmitRejected('session_unavailable'));
        return;
      }
      if (input.draft.text.trim().isEmpty && input.handoff == null) {
        receipt.complete(const SubmitRejected('empty_input'));
        return;
      }
      final lease = await _works.acquire(novel.id);
      try {
        final result = await _run(
          target,
          input,
          novel,
          lease.work.databasePath,
          (started) => receipt.complete(started),
        );
        if (!receipt.isCompleted) {
          receipt.complete(result);
        }
      } finally {
        await lease.release();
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
          ),
        );
      }
    }
  }

  Future<SubmitOutcome> _run(
    SessionRef target,
    SessionInput input,
    Novel novel,
    String path,
    void Function(SubmitStarted) started,
  ) async {
    final id = target.sessionId;
    final runtime = _container.read(aiChatRuntimeProvider(id).notifier);
    final release = runtime.retainSessionEntry();
    final session = _container.listen(aiChatSessionProvider(id), (_, _) {});
    try {
      final persistence = _container.read(
        aiSessionPersistenceServiceProvider(
          novelId: novel.id,
          databasePath: path,
        ),
      );
      final metadata = await persistence.getSession(id);
      if (metadata == null ||
          metadata.mode != AiSessionMode.chat.value ||
          metadata.parentId != null) {
        return const SubmitRejected('session_unavailable');
      }
      final db = _container.read(novelContentDatabaseProvider(path));
      if (!session.read().isLoaded) {
        runtime.invalidateAgent();
        final history = await persistence.loadSessionMessages(
          sessionId: id,
          novelDatabase: db,
        );
        _container
            .read(aiChatSessionProvider(id).notifier)
            .loadSessionIfUnloaded(
              sessionId: id,
              title: metadata.title,
              messages: history.messages,
              providerId: metadata.provider,
              model: metadata.model,
              persistedReasoningEffort: metadata.reasoningEffort,
              sessionMode: AiSessionMode.chat,
              agentSlug: metadata.agentSlug,
            );
      }
      final rules = await db.agentRuleDao.getAll();
      final model = input.model;
      if (runtime.hasActiveRequest &&
          model != null &&
          (!model.hasSameModelAs(session.read()) ||
              model.reasoningEffort != session.read().reasoningEffort)) {
        return const SubmitRejected('model_switch_in_flight');
      }
      final store = DefaultChatComposerStore(originId: input.originId)
        ..pendingHandoff = input.handoff
        ..attachedReferences = input.references;
      final controller = ChatSessionController(
        container: _container,
        scope: ChatScope(
          activeSessionId: id,
          source: target.work.source,
          novel: novel,
          databasePath: path,
        ),
        host: ChatHost(
          clearComposer: () {},
          focusComposer: () {},
          openModelSelector: () {},
          resetScroll: () {},
          isMounted: () => false,
        ),
        store: store,
        promptBuilder: ChatPromptBuilder(),
        availableSubAgents: _container
            .read(mergedSubAgentsProvider)
            .where((a) => a.enabled && a.mode == AiSessionMode.chat.value)
            .toList(),
        aiPromptService: _container.read(aiPromptServiceProvider),
        promptContext: AiSessionContext(userRules: rules.formatForPrompt()),
      );
      return await controller.send(
        input.draft.text,
        draft: input.draft,
        pendingModelSelection: input.model,
        onStarted: started,
      );
    } finally {
      session.close();
      release();
    }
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
  Future<DecisionOutcome> answer(
    SessionQuestionRef question,
    List<AskUserAnswer> answers,
  ) async {
    final frozen = List<AskUserAnswer>.unmodifiable(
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
