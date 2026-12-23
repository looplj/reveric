// 职责: 将面板提交、排队、停止和回退接到当前会话的执行端，保留草稿与输入框的归属。
// 关联文件:
//   lib/shared/providers/session_access.dart
//   lib/shared/services/ai/chat_session_controller.dart
//   lib/mobile/pages/novel_chat_page.dart
//   lib/mobile/widgets/chat_session_binding.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json

import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../logger/app_logger.dart';

import '../../agent/agent.dart';
import '../../database/app_database.dart' show Novel;
import '../../heuristic/chat_next_action.dart';
import '../../models/ai_chat_models.dart';
import '../../models/ai_session_mode.dart';
import '../../models/novel_workspace.dart';
import '../../models/work_ref.dart';
import '../../providers/ai_providers.dart';
import '../../providers/prompt_template_provider.dart';
import '../../providers/subagent_providers.dart';
import 'chat_attachments.dart';
import 'chat_prompt_builder.dart';
import 'chat_session_controller.dart';
import '../../providers/session_access.dart';
import 'context_message_matcher.dart';

export 'chat_session_controller.dart'
    show ChatComposerOrigin, ChatComposerStore, ChatHost, PendingChatHandoff;
export 'session_input.dart';

final _log = AppLogger.forModule('ChatPanelCommands');

/// 只在单次操作期间捕获面板的交互回调，命令 Provider 不持有页面。
typedef ChatPanelBinding = ({
  ChatHost host,
  ChatComposerStore store,
  ChatPanelWorkspace workspace,
  ChatNextActionEnvironment nextActions,
});

abstract interface class ChatPanelCommands {
  void activate(ChatPanelWorkspace workspace);
  void initializeDraft(PendingChatHandoff? handoff);
  Future<SubmitOutcome> send(
    ChatPanelBinding panel,
    ChatDraft draft, {
    PendingChatModelSelection? model,
  });
  Future<void> stop([ChatPanelBinding? panel]);
  Future<void> pauseOnExit();
  Future<void> clearQueue([ChatPanelBinding? panel]);
  Future<void> sendQueuedNow(ChatPanelBinding panel);
  Future<String?> rollbackTurn(ChatPanelBinding panel, String messageId);
  void detach(ChatComposerOrigin origin);
}

/// 面板只移交可冻结的输入。所有动作在目标作品所在设备上执行。
final class RemoteChatPanelCommands implements ChatPanelCommands {
  RemoteChatPanelCommands(this._container, this._target);

  // 回执丢失时保留本次提交的标识，只有原面板手动重试同一份输入才复用。
  ({
    String id,
    ChatDraft draft,
    List<AiContextReference> refs,
    PendingChatHandoff? handoff,
    PendingChatModelSelection? model,
  })?
  _retry;

  final ProviderContainer _container;
  final SessionRef _target;

  @override
  Future<SubmitOutcome> send(
    ChatPanelBinding panel,
    ChatDraft draft, {
    PendingChatModelSelection? model,
  }) async {
    late final SessionInput input;
    final refs = panel.store.attachedReferences;
    final handoff = panel.store.pendingHandoff;
    final retry = _retry;
    final sameDraft =
        retry != null &&
        draft.text == retry.draft.text &&
        mapEquals(draft.attachments, retry.draft.attachments) &&
        listEquals(refs, retry.refs) &&
        handoff == retry.handoff &&
        model == retry.model;
    try {
      input = await SessionInput.freeze(
        commandId: sameDraft ? retry.id : null,
        originId: panel.store.origin.id,
        draft: draft,
        workspace: panel.workspace,
        references: panel.store.attachedReferences,
        handoff: panel.store.pendingHandoff,
        model: model,
      );
    } catch (error, stack) {
      _log.error('Prepare chat draft failed', error: error, stackTrace: stack);
      final failure = error is ChatAttachmentException
          ? error
          : const ChatAttachmentException(ChatAttachmentFailure.read_failed);
      if (panel.host.isMounted()) {
        panel.host.onComposerWarning?.call(tr(failure.messageKey));
      }
      return const SubmitRejected('attachment_failed');
    }
    try {
      final receipt = await submitToSource(
        _container,
        _target,
        input,
        panel.host,
        panel.store,
      );
      _retry = null;
      return receipt;
    } catch (error, stack) {
      _retry = (
        id: input.commandId,
        draft: draft,
        refs: List.of(refs),
        handoff: handoff,
        model: model,
      );
      _log.error('Submit to source failed', error: error, stackTrace: stack);
      reportPanelRejection(
        panel.host,
        'session_unavailable',
        isDraft: isTemporaryAiChatSessionId(_target.sessionId),
      );
      return const SubmitRejected('session_unavailable');
    }
  }

  @override
  Future<void> stop([ChatPanelBinding? panel]) async {
    final removed = await _container
        .read(sessionCommandsProvider(_target.work))
        .stop(_target);
    _restore(panel, removed);
  }

  @override
  Future<void> clearQueue([ChatPanelBinding? panel]) async {
    final removed = await _container
        .read(sessionCommandsProvider(_target.work))
        .clearQueue(_target);
    _restore(panel, removed);
  }

  void _restore(ChatPanelBinding? panel, SessionQueuedInput? removed) {
    if (panel == null ||
        removed == null ||
        !panel.host.isMounted() ||
        removed.originId != panel.store.origin.id) {
      return;
    }
    panel.store.origin.restoreSubmittedDraft(
      removed.inputId,
      panel.host,
      panel.store,
    );
  }

  @override
  Future<void> sendQueuedNow(ChatPanelBinding panel) => _container
      .read(sessionCommandsProvider(_target.work))
      .sendQueuedNow(_target, panel.workspace);

  @override
  Future<void> pauseOnExit() => _container
      .read(sessionCommandsProvider(_target.work))
      .pauseOnExit(_target);

  @override
  Future<String?> rollbackTurn(ChatPanelBinding panel, String messageId) =>
      _container
          .read(sessionCommandsProvider(_target.work))
          .rollbackTurn(_target, messageId);

  // 当前作品、模型和输入框归手机面板持有；桌面执行端只随提交获取上下文。
  @override
  void activate(ChatPanelWorkspace workspace) {}

  @override
  void initializeDraft(PendingChatHandoff? handoff) {}

  @override
  void detach(ChatComposerOrigin origin) => origin.discardSubmittedDraft();
}

final class LocalChatPanelCommands implements ChatPanelCommands {
  const LocalChatPanelCommands(
    this._container,
    this._target,
    this._novel,
    this._prompt,
  );

  final ProviderContainer _container;
  final SessionRef _target;
  final Novel _novel;
  final AiSessionContext _prompt;

  String get _id => _target.sessionId;

  @override
  void initializeDraft(PendingChatHandoff? handoff) {
    final session = aiChatSessionProvider(_id);
    if (_container.read(session).isLoaded) {
      return;
    }
    final notifier = _container.read(session.notifier);
    if (handoff == null) {
      notifier.markLoaded();
    } else {
      notifier.startNewSession(
        sessionId: _id,
        title: '',
        providerId: handoff.providerId,
        model: handoff.model,
        reasoningEffort: handoff.reasoningEffort,
      );
    }
  }

  AiSessionContext _workspaceContext(
    ChatPanelWorkspace workspace,
    ChatPromptBuilder builder,
  ) => AiSessionContext(
    databasePath: _novel.contentDatabasePath,
    currentSeasonId: workspace.seasonId,
    currentEpisodeId: workspace.episodeId,
    hasMultipleSeasons: workspace.hasMultipleSeasons,
    chapterId: workspace.chapterId,
    chapterTitle: workspace.chapterTitle,
    workspaceType: workspace.section == null
        ? null
        : builder.workspaceTypeLabel(),
  ).withWork(_novel);

  @override
  void activate(ChatPanelWorkspace workspace) {
    final builder = ChatPromptBuilder(workspaceSection: workspace.section);
    _container
        .read(aiSessionContextNotifierProvider.notifier)
        .updateContext(_workspaceContext(workspace, builder));
  }

  ChatSessionController controller(
    ChatPanelBinding panel, {
    bool fromSessionCommand = false,
  }) {
    final workspace = panel.workspace;
    final section =
        workspace.section ??
        (fromSessionCommand && workspace.chapterId != null
            ? NovelWorkspaceSection.chapters
            : null);
    final builder = ChatPromptBuilder(workspaceSection: section);
    final host = panel.host;
    // 首轮会物化为真实 ID。即使此后页面离开，压缩摘要仍写回这一轮自己的会话。
    var activeId = _id;
    void sync(Agent agent) => _syncPersistedContext(
      _container,
      activeSessionId: activeId,
      agent: agent,
    );
    return ChatSessionController(
      container: _container,
      scope: ChatScope(
        activeSessionId: _id,
        source: _target.work.source,
        novel: _novel,
        databasePath: _novel.contentDatabasePath,
        workspaceSection: section,
        workspaceItemId:
            fromSessionCommand && section == NovelWorkspaceSection.chapters
            ? workspace.chapterId
            : null,
        workspaceTitle: fromSessionCommand ? workspace.chapterTitle : null,
        fromSessionCommand: fromSessionCommand,
      ),
      host: ChatHost(
        encodeComposerBlocks: host.encodeComposerBlocks,
        clearComposer: host.clearComposer,
        focusComposer: host.focusComposer,
        openModelSelector: host.openModelSelector,
        resetScroll: host.resetScroll,
        isMounted: host.isMounted,
        onActiveSessionIdChanged: host.onActiveSessionIdChanged == null
            ? null
            : (id) async {
                if (id != null) {
                  activeId = id;
                }
                await host.onActiveSessionIdChanged!(id);
              },
        onComposerWarning: host.onComposerWarning,
        restoreComposerText: host.restoreComposerText,
        onContextCompacted: sync,
        onContextSettled: sync,
      ),
      store: panel.store,
      promptBuilder: builder,
      availableSubAgents: _container
          .read(mergedSubAgentsProvider)
          .where(
            (agent) => agent.enabled && agent.mode == AiSessionMode.chat.value,
          )
          .toList(growable: false),
      aiPromptService: _container.read(aiPromptServiceProvider),
      promptContext: _workspaceContext(workspace, builder).copyWith(
        workspaceTitle:
            workspace.chapterTitle ??
            (workspace.embedded ? _novel.title : null),
        workspaceContent: builder.buildWorkspaceSeedContent(),
        username: _prompt.username,
        userRules: _prompt.userRules,
        novelChatSessionCount: _prompt.novelChatSessionCount,
      ),
      nextActionEnvironment: panel.nextActions,
      supportsNextActionSuggestions: true,
    );
  }

  @override
  Future<SubmitOutcome> send(
    ChatPanelBinding panel,
    ChatDraft draft, {
    PendingChatModelSelection? model,
  }) => controller(
    panel,
  ).send(draft.text, draft: draft, pendingModelSelection: model);

  @override
  Future<void> stop([ChatPanelBinding? panel]) async {
    ChatSessionController.stopSession(_container, _id);
  }

  @override
  Future<void> pauseOnExit() => _container
      .read(aiChatRuntimeProvider(_id).notifier)
      .stopAll(source: AiChatCancelSource.exitPause);

  @override
  Future<void> clearQueue([ChatPanelBinding? panel]) async {
    _container
        .read(aiChatRuntimeProvider(_id).notifier)
        .clearQueuedMessage(restore: true);
  }

  @override
  Future<void> sendQueuedNow(ChatPanelBinding panel) =>
      controller(panel).sendQueuedMessageNow();

  @override
  Future<String?> rollbackTurn(ChatPanelBinding panel, String messageId) =>
      controller(panel).rollbackTurnAndPrepareResend(messageId);

  @override
  void detach(ChatComposerOrigin origin) => origin.detach(_container);
}

void _syncPersistedContext(
  ProviderContainer container, {
  required String activeSessionId,
  required Agent agent,
}) {
  final current = container.read(aiChatSessionProvider(activeSessionId));
  final sessionId = current.sessionId;
  if (sessionId == null) {
    return;
  }
  final snapshot = agent.contextManager.snapshot();
  final summary = snapshot.summary?.trim();
  final nextMessages = List<AiMessage>.from(current.messages);

  if (summary != null && summary.isNotEmpty) {
    final summaryId = compactSummaryMessageId(
      sessionId,
      snapshot.compactionCount,
    );
    final alreadyExists = nextMessages.any(
      (message) => message.id == summaryId,
    );
    if (!alreadyExists) {
      final placement = resolveCompactSummaryPlacement(
        uiMessages: nextMessages,
        retainedMessages: snapshot.messages,
        sessionId: sessionId,
        compactedMessageCount: snapshot.lastCompactionMessageCount,
      );
      if (placement != null) {
        nextMessages.insert(
          placement.insertIndex,
          AiMessage(
            id: summaryId,
            role: AiMessageRole.user,
            type: AiMessageType.compact_summary,
            content: summary,
            timestamp: DateTime.now(),
            metadata: buildCompactSummaryMetadata(
              compactionCount: snapshot.compactionCount,
              replayFromMessageId: placement.replayFromMessageId,
              tokensBefore: snapshot.lastCompactionTokensBefore,
              tokensAfter: snapshot.lastCompactionTokensAfter,
            ),
          ),
        );
      }
    }
  }

  container
      .read(aiChatSessionProvider(activeSessionId).notifier)
      .syncContext(messages: nextMessages);
}
