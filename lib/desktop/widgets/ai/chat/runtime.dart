// 职责: AI 聊天面板发送编排薄包装 — 构造共享 ChatSessionController 并转调 send/retry/cancel，签名对外保持不变。
// 关联文件:
//   lib/desktop/widgets/ai/chat/panel.dart
//   lib/desktop/widgets/ai/chat/agent_factory.dart
//   lib/shared/services/ai/chat_session_controller.dart
//   lib/shared/widgets/ai/chat/chat_send_completion_guard.dart
part of 'panel.dart';

extension _AiChatPanelRuntime on AiChatPanel {
  Future<void> _handleSendMessage(
    BuildContext context,
    WidgetRef ref,
    String text, {
    required AiChatPanelState state,
    required List<SubAgent> availableSubAgents,
    required AiSessionContext promptContext,
    required ChatPromptBuilder promptBuilder,
    required AiPromptService aiPromptService,
  }) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final controller = _buildChatSessionController(
      context: context,
      container: container,
      state: state,
      availableSubAgents: availableSubAgents,
      aiPromptService: aiPromptService,
      promptContext: promptContext,
      promptBuilder: promptBuilder,
    );
    final selectionNotifier = state.pendingModelSelection;
    final pendingModelSelection = selectionNotifier.value;
    await state.composerController.submit(
      () => runChatSendWithMountedCompletion(
        context: context,
        send: () => controller.send(
          text,
          draft: state.composerController.snapshot(text),
          pendingModelSelection: pendingModelSelection,
        ),
        onMounted: () {
          if (pendingModelSelection == null ||
              !identical(
                state.activePendingModelSelection.value,
                selectionNotifier,
              ) ||
              state.currentSession.value.sessionId != activeSessionId) {
            return;
          }
          final session = container.read(
            aiChatSessionProvider(activeSessionId),
          );
          if (pendingModelSelection.hasSameModelAs(session) &&
              pendingModelSelection.reasoningEffort ==
                  session.reasoningEffort) {
            selectionNotifier.value = null;
          }
        },
      ),
    );
  }

  Future<void> _retryAssistantMessage(
    BuildContext context,
    WidgetRef ref,
    String assistantMessageId, {
    required AiChatPanelState state,
    required List<SubAgent> availableSubAgents,
    required AiSessionContext promptContext,
    required ChatPromptBuilder promptBuilder,
    required AiPromptService aiPromptService,
  }) async {
    final controller = _buildChatSessionController(
      context: context,
      container: ProviderScope.containerOf(context, listen: false),
      state: state,
      availableSubAgents: availableSubAgents,
      aiPromptService: aiPromptService,
      promptContext: promptContext,
      promptBuilder: promptBuilder,
    );
    await controller.retry(assistantMessageId);
  }

  void _cancelActiveRequest(
    BuildContext context,
    ProviderContainer container, {
    required String? runtimeSessionId,
    required AiChatPanelState state,
    required List<SubAgent> availableSubAgents,
    required AiSessionContext promptContext,
    required ChatPromptBuilder promptBuilder,
    required AiPromptService aiPromptService,
  }) {
    _buildChatSessionController(
      context: context,
      container: container,
      state: state,
      availableSubAgents: availableSubAgents,
      aiPromptService: aiPromptService,
      promptContext: promptContext,
      promptBuilder: promptBuilder,
    ).cancel(runtimeSessionId);
  }

  void _clearQueuedMessage(
    BuildContext context, {
    required AiChatPanelState state,
    required List<SubAgent> availableSubAgents,
    required AiSessionContext promptContext,
    required ChatPromptBuilder promptBuilder,
    required AiPromptService aiPromptService,
  }) {
    _buildChatSessionController(
      context: context,
      container: ProviderScope.containerOf(context, listen: false),
      state: state,
      availableSubAgents: availableSubAgents,
      aiPromptService: aiPromptService,
      promptContext: promptContext,
      promptBuilder: promptBuilder,
    ).clearQueuedMessage(restoreToComposer: true);
  }

  Future<void> _sendQueuedMessageNow(
    BuildContext context, {
    required AiChatPanelState state,
    required List<SubAgent> availableSubAgents,
    required AiSessionContext promptContext,
    required ChatPromptBuilder promptBuilder,
    required AiPromptService aiPromptService,
  }) {
    return _buildChatSessionController(
      context: context,
      container: ProviderScope.containerOf(context, listen: false),
      state: state,
      availableSubAgents: availableSubAgents,
      aiPromptService: aiPromptService,
      promptContext: promptContext,
      promptBuilder: promptBuilder,
    ).sendQueuedMessageNow();
  }

  Future<void> _rollbackTurnAndRedraft(
    BuildContext context,
    WidgetRef ref,
    String userMessageId, {
    required AiChatPanelState state,
    required List<SubAgent> availableSubAgents,
    required AiSessionContext promptContext,
    required ChatPromptBuilder promptBuilder,
    required AiPromptService aiPromptService,
  }) async {
    // 消息行在截断时会被移除，宿主生命周期以消息列表为准。
    final host = ref.context;
    final target = (work: localWorkRef(novelId), sessionId: activeSessionId);
    bool isCurrent() => host.mounted && state.currentSession.value == target;
    final confirmed = await showAiRollbackMessageConfirmDialog(context);
    if (!confirmed || !host.mounted || state.currentSession.value != target) {
      return;
    }
    final controller = _buildChatSessionController(
      context: host,
      container: ProviderScope.containerOf(host, listen: false),
      state: state,
      availableSubAgents: availableSubAgents,
      aiPromptService: aiPromptService,
      promptContext: promptContext,
      promptBuilder: promptBuilder,
    );
    final prompt = await controller.rollbackTurnAndPrepareResend(userMessageId);
    if (prompt != null) {
      appendRolledBackPrompt(
        controller: state.composerController,
        prompt: prompt,
        isCurrent: isCurrent,
        focus: state.composerFocusNode.requestFocus,
      );
    }
  }
}
