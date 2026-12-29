// 职责: 跨平台 AI 聊天「发送编排层」单一实现 — 队列/会话迁移/模型兜底/handoff 拼装/slash（subagent 软提示 + skill chip 直接加载）；turn 执行委托 ChatTurnRunner。
// 关联文件:
//   lib/shared/services/ai/chat_turn_runner.dart
//   lib/shared/services/ai/chat_prompt_builder.dart
//   lib/shared/models/queued_chat_message.dart
//   lib/shared/models/agent_skill.dart
//   lib/desktop/widgets/ai/chat/runtime.dart
//   lib/mobile/pages/novel_chat_page.dart
//   lib/shared/providers/ai_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
//   assets/translations/en/history.json
//   assets/translations/zh-CN/history.json
import 'dart:async';
import 'chat_attachments.dart';
import '../../models/models_catalog.dart';

import 'package:characters/characters.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../agent/agent.dart';
import '../../agent/message.dart';
import '../../database/app_database.dart' show Novel;
import '../../database/novel_content_database.dart'
    show ScreenplayEpisodeRow, locationTypeWorld;
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/ai_chat_models.dart';
import '../../models/ai_provider.dart';
import '../../models/agent_skill.dart';
import '../../models/novel_agent_skill.dart';
import '../../providers/novel_agent_skill_providers.dart';
import '../../models/content_kind.dart';
import '../../models/novel_workspace.dart';
import '../../models/queued_chat_message.dart';
import '../../models/subagent.dart';
import '../../heuristic/chat_next_action.dart';
import '../../providers/ai_providers.dart';
import '../../providers/canvas_providers.dart';
import '../../providers/maps_providers.dart';
import '../../models/work_ref.dart';
import '../../providers/novel_providers.dart';
import '../../providers/screenplay_providers.dart';
import '../../providers/production_view.dart';
import '../../providers/director.dart';
import '../../providers/settings_providers.dart';
import '../../providers/session_access.dart';
import '../../providers/subagent_providers.dart';
import '../../utils/random_id.dart';
import 'chat.dart';
import 'chat_prompt_builder.dart';
import 'chat_turn_outcome.dart';
import 'chat_turn_runner.dart';
import 'session_input.dart';
import 'agent_message_mapping.dart';
import 'prompts/ai_prompt_service.dart';
import 'xml_utils.dart';
import 'handoff_service.dart' show sessionContinuationInstruction;

export 'session_input.dart';
export '../../models/queued_chat_message.dart'
    show PendingChatHandoff, QueuedChatMessage;

final _log = AppLogger.forModule('ChatSessionController');

/// 收集从 [startIndex] 起会被聊天截断移除的 user turn ids。
///
/// 返回顺序为最新到最旧，保证同一资源被多轮连续改动时先撤后写入的轮次，再撤更早轮次。
List<String> rollbackTurnIdsForTruncatedMessages(
  List<AiMessage> messages,
  int startIndex,
) {
  final turnIds = <String>[];
  final seen = <String>{};
  for (var index = messages.length - 1; index >= startIndex; index--) {
    final message = messages[index];
    if (message.role != AiMessageRole.user ||
        message.type == AiMessageType.system_remind) {
      continue;
    }
    final id = message.id.trim();
    if (id.isEmpty || !seen.add(id)) {
      continue;
    }
    turnIds.add(id);
  }
  return turnIds;
}

/// 同一面板的临时控制器共享提交方身份。这里只记录离页时需要通知的会话，
/// 消息内容和是否仍待发送均以会话 runtime 为准。
final class ChatComposerOrigin {
  ChatComposerOrigin({String? id}) : id = id ?? buildRandomId('composer');
  final String id;
  final _sessions = <String?>{};

  // 排队回执仅保留这一份手机草稿，恢复时不能把执行端附件路径当成手机文件。
  ({String id, SessionInput input})? _submitted;
  void discardSubmittedDraft() => _submitted = null;

  void restoreSubmittedDraft(
    String id,
    ChatHost host,
    ChatComposerStore store,
  ) {
    final saved = _submitted;
    if (saved == null || saved.id != id) {
      return;
    }
    _submitted = null;
    final input = saved.input;
    store.attachedReferences = input.references;
    store.pendingHandoff ??= input.handoff;
    final text = host.encodeDraft?.call(input.draft) ?? input.draft.text;
    if (text.isNotEmpty) {
      host.restoreComposerText?.call(text);
    }
    host.focusComposer();
  }

  void detach(ProviderContainer container) {
    for (final sessionId in _sessions.toList()) {
      if (!container.read(aiChatRuntimeProvider(sessionId).exists)) {
        continue;
      }
      final runtime = container.read(aiChatRuntimeProvider(sessionId).notifier);
      if (runtime.queuedMessage?.originId == id) {
        promoteQueuedMessageForSurvivingTurn(runtime);
      }
    }
    _sessions.clear();
  }
}

/// 聊天界面卸载后，由仍在执行的 Agent 在下一轮消费当前排队输入。
bool promoteQueuedMessageForSurvivingTurn(AiChatRuntime runtime) {
  final queued = runtime.queuedMessage;
  final agent = runtime.agent;
  if (queued == null ||
      queued.sendOnNextTurn ||
      agent == null ||
      !agent.isProcessing) {
    return false;
  }
  agent.stageNextTurn(
    'queued_chat',
    AgentMessage.user(
      id: 'queued_chat',
      content: queued.modelBlocks.isEmpty ? queued.agentText : '',
      blocks: queued.modelBlocks,
    ),
    taskText: queued.agentText,
  );
  runtime.stagePendingNextTurnMessage();
  return true;
}

/// 当前工作区的位置上下文：资源路径可选，也可仅提供剧本季、集。
class CurrentWorkspaceContext {
  const CurrentWorkspaceContext({
    this.section,
    this.path,
    this.title,
    this.stagingId,
    this.inProductionCanvas = false,
    this.hint = 'Read',
    this.seasonId,
    this.episodeId,
    this.episodeNumber,
    this.episodeTitle,
  });

  final NovelWorkspaceSection? section;
  final String? path;
  final String? title;
  final String? stagingId;
  final String hint;

  /// 仅表示桌面当前打开了制作画布，不推断视口内有哪些节点。
  final bool inProductionCanvas;

  /// 剧本资源的归属信息：seasonId 仅多季作品填充；选中集级/场级资源时填
  /// episode 字段。无具体资源选择时，来自宿主的当前季、集。
  final String? seasonId;
  final String? episodeId;
  final int? episodeNumber;
  final String? episodeTitle;
}

/// 「快速开书」草稿状态的 novel_draft system-remind：仅 draft=true 时注入 active，
/// 用户在页面点「加入书架」清 draft 后由页面投 cleared。字符串集中在此，避免漂移。
const String novelDraftRemindKind = 'novel_draft';
const String novelDraftRemindActive =
    "<system-remind type='novel_draft' status='active' />";
const String novelDraftRemindCleared =
    "<system-remind type='novel_draft' status='cleared' />";

/// 把一条 `<system-remind>` 作为 [AiMessageType.system_remind] 的 user 消息写入会话
/// （随消息链路持久化、agent 重建时随 history 回放）；warm agent 空闲时同步注入其
/// context；运行中排到下一轮，确保 tool_result 先闭合历史。冷启动由重建路径覆盖，
/// 无需注入。发送失败/取消后该消息保留：它描述的是运行时状态，且已与持久化一致。
///
/// 供 [ChatSessionController] 与页面级动作（如「加入书架」按钮）共用，保持单一投递入口。
void deliverSystemRemindToSession(
  ProviderContainer container,
  String? sessionId,
  String remind, {
  required String kind,
}) {
  final message = container
      .read(aiChatSessionProvider(sessionId).notifier)
      .addUserMessage(
        remind,
        id: 'system_remind_${kind}_${DateTime.now().microsecondsSinceEpoch}',
        type: AiMessageType.system_remind,
      );
  final agent = container.read(aiChatRuntimeProvider(sessionId).notifier).agent;
  if (agent == null) {
    return;
  }
  final agentMessage = AgentMessage.user(
    id: message.id,
    content: remind,
    type: AgentMessageType.system_remind,
  );
  // da7e58ef: 运行中禁止直写 context，否则会插在未闭合的 tool_call/tool_result 之间。
  if (agent.isProcessing) {
    agent.stageNextTurn(message.id, agentMessage);
    return;
  }
  agent.contextManager.addMessages([agentMessage]);
}

/// Checks the most recent current-workspace-context reminder only.
///
/// A session intentionally keeps historical reminders, so scanning with
/// `any` would mistake an old selection for the current context after the user
/// switches A → B → A. The last reminder describes the complete workspace context
/// at the tail of the conversation context.
String? _latestCurrentWorkspaceContextReminder(List<AiMessage> messages) {
  for (var index = messages.length - 1; index >= 0; index--) {
    final message = messages[index];
    if (message.type != AiMessageType.system_remind) {
      continue;
    }
    final text = message.effectiveText.trim();
    if (!_isCurrentWorkspaceContextReminder(text)) {
      continue;
    }
    return text;
  }
  return null;
}

bool _isCurrentWorkspaceContextReminder(String text) {
  return text.startsWith("<system-remind type='current_workspace_context'") ||
      text.startsWith('<system-remind type="current_workspace_context"');
}

/// current_date remind 的日期串（YYYY-MM-DD，月/日两位补零）。
/// chat 与 assistant 通道共用，保证投递与去重比较使用同一格式。
String currentDateRemindDateString(DateTime now) =>
    '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

/// 构造 current_date system-remind：environment 块删除后由它按需告知模型「今天」。
String buildCurrentDateRemind(String date) =>
    "<system-remind type='current_date' date='$date' />";

/// Checks the most recent current-date reminder only（同 workspace remind 的
/// 「只看最后一条」模式）：跨天后最后一条的日期不再匹配，下一次主动 send 会
/// 重新注入今天的日期。
bool hasLatestCurrentDateReminder(List<AiMessage> messages, String date) {
  for (var index = messages.length - 1; index >= 0; index--) {
    final message = messages[index];
    if (message.type != AiMessageType.system_remind) {
      continue;
    }
    final text = message.effectiveText.trim();
    if (!_isCurrentDateReminder(text)) {
      continue;
    }
    final reminded = _currentDateRemindDate(text);
    return reminded != null && reminded == date;
  }
  return false;
}

bool _isCurrentDateReminder(String text) {
  return text.startsWith("<system-remind type='current_date'") ||
      text.startsWith('<system-remind type="current_date"');
}

String? _currentDateRemindDate(String text) {
  final match = RegExp("date=['\\\"]([^\\\"]+)['\\\"]").firstMatch(text);
  return match?.group(1);
}

/// 发送编排读到的稳定作用域数据（取代散落的 `widget.xxx`）。
class ChatScope {
  const ChatScope({
    required this.activeSessionId,
    required this.novel,
    this.source = localSource,
    required this.databasePath,
    this.fromSessionCommand = false,
    this.workspaceSection,
    this.workspaceItemId,
    this.workspaceTitle,
  });

  final String? activeSessionId;
  final Novel novel;
  final SourceRef source;
  WorkRef get work => (source: source, workId: novel.id);

  /// 无页面提交只创建会话，不改变电脑正在查看的首选会话。
  final bool fromSessionCommand;
  final String? databasePath;
  final NovelWorkspaceSection? workspaceSection;
  final String? workspaceItemId;
  final String? workspaceTitle;
}

/// 真正触碰 UI 的副作用 + 平台专属动作，注入回调；移动端给空/部分实现。
class ChatHost {
  const ChatHost({
    required this.clearComposer,
    required this.focusComposer,
    required this.openModelSelector,
    required this.resetScroll,
    required this.isMounted,
    this.isDesktopProductionOverlay = false,
    this.onActiveSessionIdChanged,
    this.onComposerWarning,
    this.restoreComposerText,
    this.encodeComposerBlocks,
    this.encodeDraft,
    this.onContextCompacted,
    this.onContextSettled,
  });

  /// 清空输入框（桌面 `composerController.clear()`）。
  final void Function() clearComposer;

  /// 输入框聚焦（桌面 `composerFocusNode.requestFocus()`）。
  final void Function() focusComposer;

  /// 打开模型选择（桌面 `modelSelectorOpenTrigger++`；移动端底部弹窗）。
  final void Function() openModelSelector;

  /// 重置滚动到底（桌面 `userScrolledUp=false`）。
  final void Function() resetScroll;

  /// 替代散落的 `context.mounted` 守卫。
  final bool Function() isMounted;

  /// 桌面制作区的聊天浮窗也用于列表、剪辑和导演台。全屏聊天不带此标记。
  final bool isDesktopProductionOverlay;

  /// 会话迁移（临时→持久）后通知外部切换 activeSessionId。
  final Future<void> Function(String?)? onActiveSessionIdChanged;

  /// 可恢复错误提示（桌面写 composer notice）。
  final void Function(String message)? onComposerWarning;

  /// 错误后将用户输入恢复到输入框（桌面 set composerController.text）。
  /// 若输入框已有内容则先追加换行。
  final void Function(String text)? restoreComposerText;
  final String Function(List<AiMessageBlock>)? encodeComposerBlocks;
  final String Function(ChatDraft)? encodeDraft;

  /// 每次成功压缩后立即回写上下文，保留同一 turn 内的每条摘要。
  final void Function(Agent agent)? onContextCompacted;

  /// 一轮结束后回写压缩上下文（桌面 `_syncPersistedContextState`）。
  final void Function(Agent agent)? onContextSettled;
}

/// 仅持有提交方身份与本地草稿，排队输入由会话持有。
abstract class ChatComposerStore {
  ChatComposerOrigin get origin;

  List<AiContextReference> get attachedReferences;
  set attachedReferences(List<AiContextReference> value);

  PendingChatHandoff? get pendingHandoff;
  set pendingHandoff(PendingChatHandoff? value);

  DateTime? get sendGuardUntil;
  set sendGuardUntil(DateTime? value);
}

/// 普通字段实现，无页面执行不依赖任何 Widget 或 Hook。
class DefaultChatComposerStore implements ChatComposerStore {
  DefaultChatComposerStore({String? originId})
    : origin = ChatComposerOrigin(id: originId);

  @override
  List<AiContextReference> attachedReferences = const [];

  @override
  PendingChatHandoff? pendingHandoff;

  @override
  final ChatComposerOrigin origin;

  @override
  DateTime? sendGuardUntil;
}

String _blockedMessageKey(
  ChatSendBlock block,
  bool hasHistory,
) => switch (block) {
  ChatSendBlock.session_unavailable => LocaleKeys.aiChatSessionUnavailable,
  ChatSendBlock.model_not_selected => LocaleKeys.aiChatModelNotSelected,
  ChatSendBlock.provider_missing => LocaleKeys.aiChatProviderMissing,
  ChatSendBlock.provider_disabled => LocaleKeys.aiChatProviderDisabled,
  ChatSendBlock.provider_unsupported => LocaleKeys.aiChatProviderUnsupported,
  ChatSendBlock.provider_unavailable => LocaleKeys.aiChatProviderUnavailable,
  ChatSendBlock.api_key_missing => LocaleKeys.aiApiKeyMissing,
  ChatSendBlock.base_url_missing => LocaleKeys.aiChatProviderBaseUrlMissing,
  ChatSendBlock.model_unavailable =>
    hasHistory
        ? LocaleKeys.aiModelUnavailable
        : LocaleKeys.aiModelUnavailableReselect,
};

void reportPanelRejection(ChatHost host, String code, {required bool isDraft}) {
  if (!host.isMounted()) {
    return;
  }
  final block = ChatSendBlock.values
      .where((entry) => entry.name == code)
      .firstOrNull;
  final key = block != null
      ? _blockedMessageKey(block, !isDraft)
      : switch (code) {
          'image_unsupported' => LocaleKeys.aiAttachmentModelUnsupported,
          'audio_unsupported' => LocaleKeys.aiAudioInputUnsupported,
          'attachment_failed' => LocaleKeys.aiAttachmentReadFailed,
          'queue_full' => LocaleKeys.aiQueuedMessageOccupied,
          'work_unavailable' ||
          'work_not_found' => LocaleKeys.aiChatWorkUnavailable,
          'model_switch_failed' => LocaleKeys.aiChatModelSwitchSaveFailed,
          'model_switch_in_flight' => LocaleKeys.aiChatModelSwitchInFlight,
          'empty_input' => LocaleKeys.aiChatEmptyInput,
          'session_mutation' => LocaleKeys.aiChatSessionUpdating,
          _ => LocaleKeys.aiChatSessionUnavailable,
        };
  host.onComposerWarning?.call(tr(key));
  if (isDraft && block == ChatSendBlock.model_unavailable) {
    host.openModelSelector();
  }
}

/// 来源返回接收回执后再移交真实会话 ID，并消费这次提交的草稿。
Future<SubmitOutcome> submitToSource(
  ProviderContainer container,
  SessionRef target,
  SessionInput input,
  ChatHost host,
  ChatComposerStore store,
) async {
  final draft = isTemporaryAiChatSessionId(target.sessionId);
  if (draft && host.onActiveSessionIdChanged == null) {
    return const SubmitRejected('session_unavailable');
  }
  final receipt = await container
      .read(sessionCommandsProvider(target.work))
      .submit(target, input);
  if (draft && host.isMounted()) {
    final id = switch (receipt) {
      SubmitStarted(:final sessionId) => sessionId,
      SubmitRejected(:final sessionId) => sessionId,
      _ => null,
    };
    if (id != null) {
      await host.onActiveSessionIdChanged!(id);
    }
  }
  if (receipt is SubmitRejected || receipt is SubmitQueueFull) {
    reportPanelRejection(
      host,
      receipt is SubmitRejected ? receipt.code : 'queue_full',
      isDraft: draft,
    );
  }
  if ((receipt is SubmitStarted || receipt is SubmitQueued) &&
      host.isMounted()) {
    store.origin._submitted = receipt is SubmitQueued
        ? (id: receipt.inputId, input: input)
        : null;
    store.attachedReferences = [];
    store.pendingHandoff = null;
    host.clearComposer();
    host.focusComposer();
    host.resetScroll();
  }
  return receipt;
}

/// 架在 [ChatTurnRunner] 之上的共享「发送编排层」。
///
/// 桌面与移动端共用同一份发送/重试/取消编排，回到单一实现。每次发送/重试/取消
/// 临时构造一个薄对象（与原 `_buildChatTurnRunner` 同样 ephemeral），不持久。
class ChatSessionController {
  ChatSessionController({
    required this.container,
    required this.scope,
    required this.host,
    required this.store,
    required this.promptBuilder,
    required this.availableSubAgents,
    required this.aiPromptService,
    required AiSessionContext promptContext,
    this.nextActionEnvironment = const ChatNextActionEnvironment(),
    this.supportsNextActionSuggestions = false,
  }) : promptContext = promptContext
           .copyWith(databasePath: scope.databasePath)
           .withWork(scope.novel);

  final ProviderContainer container;
  final ChatScope scope;
  final ChatHost host;
  final ChatComposerStore store;
  final ChatPromptBuilder promptBuilder;
  final List<SubAgent> availableSubAgents;

  final AiPromptService aiPromptService;
  final AiSessionContext promptContext;

  String _queuedDraftText(QueuedChatMessage message) => message.blocks.isEmpty
      ? message.text
      : host.encodeComposerBlocks?.call(message.blocks) ?? message.agentText;

  bool _rejectUnsupportedAudio(
    AiChatSessionState session,
    ChatDraft? draft,
    List<AiMessageBlock> saved, {
    PendingChatModelSelection? pending,
  }) {
    final model = pending?.model ?? session.model;
    final providerId = pending?.providerId ?? session.providerId;
    if (model == null ||
        providerId == null ||
        (draft?.hasAudio != true &&
            !saved.whereType<AiAttachmentBlock>().any(
              (block) => block.isAudio,
            ) &&
            !historyHasAudio(messagesSinceLatestCompact(session.messages)))) {
      return false;
    }
    final provider = container.read(
      currentAiConfigProvider(providerId: providerId, model: model),
    );
    if (provider == null || supportsNativeAudioInput(provider, model)) {
      return false;
    }
    host.onComposerWarning?.call(tr(LocaleKeys.aiAudioInputUnsupported));
    return true;
  }

  Future<List<AiMessageBlock>?> _prepareAttachments(
    String? sessionId,
    String text,
    ChatDraft? draft,
    List<AiMessageBlock> saved,
  ) async {
    final session = container.read(aiChatSessionProvider(sessionId));
    if (_rejectUnsupportedAudio(session, draft, saved)) {
      return null;
    }
    final hasImages =
        draft?.hasImages == true ||
        saved.whereType<AiAttachmentBlock>().any((b) => b.isImage);
    final historyHasImages = messagesSinceLatestCompact(
      session.messages,
    ).any((m) => m.blocks.whereType<AiAttachmentBlock>().any((b) => b.isImage));
    if ((hasImages || historyHasImages) &&
        session.model != null &&
        lookupCatalogImageInput(session.model!) == false) {
      host.onComposerWarning?.call(tr(LocaleKeys.aiAttachmentModelUnsupported));
      return null;
    }
    if (saved.isNotEmpty || draft == null || draft.attachments.isEmpty) {
      return saved;
    }
    if (sessionId == null || isTemporaryAiChatSessionId(sessionId)) {
      host.onComposerWarning?.call(tr(LocaleKeys.aiChatSessionUnavailable));
      return null;
    }
    try {
      final prepared = await ChatAttachmentOrchestrator().prepare(
        sessionId,
        ChatDraft(text, draft.attachments),
        novelId: scope.novel.id,
      );
      await hydrateChatBlocks(prepared, strict: true);
      return prepared;
    } on ChatAttachmentException catch (error) {
      host.onComposerWarning?.call(tr(error.messageKey));
      return null;
    }
  }

  /// 下一步建议开关与宿主能力，由 UI 宿主解析后注入 [ChatTurnRunner]。
  final ChatNextActionEnvironment nextActionEnvironment;
  final bool supportsNextActionSuggestions;

  /// 发送一条消息（含 in-flight 排队、临时→持久会话迁移、模型兜底、references/handoff
  /// 拼装、slash）。行为与原桌面 `_handleSendMessageWithReferences` 一致。
  Future<SubmitOutcome> send(
    String text, {
    ChatDraft? draft,
    List<AiMessageBlock> attachmentBlocks = const [],
    String? sessionIdOverride,
    String? inputId,
    void Function(SubmitStarted)? onStarted,
    List<AiContextReference>? overrideReferences,
    PendingChatHandoff? overrideHandoff,
    PendingChatModelSelection? pendingModelSelection,
    bool preserveBoundModel = false,
  }) async {
    final sessionId = sessionIdOverride ?? scope.activeSessionId;
    final runtime = container.read(aiChatRuntimeProvider(sessionId).notifier);
    final release = runtime.retainSessionEntry();
    enableCompletionDelivery(sessionId);
    try {
      return await _send(
        text,
        draft: draft,
        attachmentBlocks: attachmentBlocks,
        sessionIdOverride: sessionIdOverride,
        inputId: inputId,
        onStarted: onStarted,
        overrideReferences: overrideReferences,
        overrideHandoff: overrideHandoff,
        pendingModelSelection: pendingModelSelection,
      );
    } finally {
      release();
    }
  }

  /// 完成结果使用普通聊天 runner；没有自动回答 AskUser 的 headless handler。
  void enableCompletionDelivery(String? sessionId) {
    container
        .read(aiChatRuntimeProvider(sessionId).notifier)
        .configureCompletionDelivery(
          (sourceTurnId) => _deliverCompletions(sessionId, sourceTurnId),
        );
  }

  Future<bool> _deliverCompletions(
    String? sessionId,
    String sourceTurnId,
  ) async {
    final runtime = container.read(aiChatRuntimeProvider(sessionId).notifier);
    final state = container.read(aiChatRuntimeProvider(sessionId));
    if (runtime.hasActiveRequest || state.isSessionMutationInFlight) {
      return true;
    }
    final hasOrigin = container
        .read(aiChatSessionProvider(sessionId))
        .messages
        .any(
          (message) =>
              message.id == sourceTurnId &&
              message.role == AiMessageRole.user &&
              message.type != AiMessageType.system_remind,
        );
    if (!hasOrigin) {
      runtime.operations.revokeCompletions({sourceTurnId});
      for (final notice in state.subAgents.pending) {
        if (notice.run.sourceTurnId == sourceTurnId) {
          runtime.subAgents.cancelRun(
            notice.run.runId,
            source: 'origin_removed',
          );
        }
      }
      return true;
    }
    final requestId = runtime.startRequest();
    final sessionLease = container.listen(
      aiChatSessionProvider(sessionId),
      (_, _) {},
    );
    try {
      final outcome = await _buildTurnRunner().runTurn(
        '',
        requestId: requestId,
        sessionId: sessionId,
        sourceTurnId: sourceTurnId,
        completionInput: true,
      );
      if (outcome.isFailed) {
        runtime.invalidateAgent();
        if (host.isMounted() && outcome.error != null) {
          host.onComposerWarning?.call(outcome.error!.safeMessage);
        }
      }
      return !outcome.isFailed;
    } finally {
      try {
        runtime.markRequestIdle(requestId);
        await _flushQueuedMessageAfterRequest(sessionId, requestId);
      } finally {
        sessionLease.close();
      }
    }
  }

  Future<SubmitOutcome> _send(
    String text, {
    ChatDraft? draft,
    List<AiMessageBlock> attachmentBlocks = const [],
    String? sessionIdOverride,
    String? inputId,
    void Function(SubmitStarted)? onStarted,
    List<AiContextReference>? overrideReferences,
    PendingChatHandoff? overrideHandoff,
    PendingChatModelSelection? pendingModelSelection,
    bool preserveBoundModel = false,
  }) async {
    final serviceUnavailableText = tr(LocaleKeys.aiServiceUnavailable);
    final trimmedText = text.trim();
    // 请求完成后的排队接力必须使用实际运行请求的 session id。移动端首次发送
    // 会把临时 id 物化为真实 id，但当前 controller 的 scope 是按发送开始时创建的，
    // 不能在接力时再次读取已过期的临时 id。
    var targetSessionId = sessionIdOverride ?? scope.activeSessionId;
    var runtimeState = container.read(aiChatRuntimeProvider(targetSessionId));
    var runtime = container.read(
      aiChatRuntimeProvider(targetSessionId).notifier,
    );
    ProviderSubscription<AiChatSessionState>? sessionKeepAlive;
    var didMigrateToPersistedSession = false;
    final sendWatch = Stopwatch()..start();
    void logSendTiming(String stage, [String extra = '']) => _log.info(
      'send timing stage=$stage elapsedMs=${sendWatch.elapsedMilliseconds} '
      'sessionId=$targetSessionId attachments=${draft?.attachments.length ?? 0} '
      'savedBlocks=${attachmentBlocks.length}$extra',
    );
    if (runtimeState.isSessionMutationInFlight) {
      _log.info(
        'send ignored while session history mutation is in progress '
        'sessionId=$targetSessionId',
      );
      return const SubmitRejected('session_mutation');
    }
    // 队列接力使用排队时的引用和交接信息，输入框可能已有新草稿。
    final fromQueue = overrideReferences != null;
    final pendingHandoff =
        overrideHandoff ?? (fromQueue ? null : store.pendingHandoff);
    if (runtime.hasActiveRequest) {
      // 模型切换只在 idle 时的 send 里应用（见 _applyPendingModelSelection）。
      // 首轮调用会 await 整个 Agent turn 后才清掉 UI 暂存 selection；这期间的
      // 排队发送可能再次携带同一个旧值。它已经归当前请求消费，不能阻断排队，
      // 也不能在运行中再次切换模型。
      if (pendingModelSelection != null) {
        _log.warning(
          'dropping pendingModelSelection on queued/in-flight send '
          'sessionId=$targetSessionId provider=${pendingModelSelection.providerId} '
          'model=${pendingModelSelection.model}',
        );
      }
      if (trimmedText.isEmpty && pendingHandoff == null) {
        final guardUntil = store.sendGuardUntil;
        if (guardUntil != null && DateTime.now().isBefore(guardUntil)) {
          _log.info('send guard active, ignoring empty send');
          return const SubmitRejected('send_guard');
        }
        _log.info('empty send while in-flight, cancelling active request');
        cancel(targetSessionId);
        return const SubmitRejected('cancelled');
      }

      final refs = List<AiContextReference>.from(
        overrideReferences ?? store.attachedReferences,
      );
      _log.info(
        'building message: text="$text" refs=${refs.length} '
        'pendingHandoff=$pendingHandoff',
      );
      final queuedAgentText = _buildAgentTextWithHandoff(
        trimmedText,
        _contentRefsOnly(refs),
        pendingHandoff,
      );
      List<AiMessageBlock>? blocks;
      List<MessageBlock> modelBlocks;
      final active = container.read(aiChatSessionProvider(targetSessionId));
      final activeModel = active.boundModel;
      if (_queuedModelUnavailable(activeModel)) {
        _notifySendBlocked(active, ChatSendBlock.model_unavailable);
        return const SubmitRejected('model_unavailable');
      }
      final queuedId = inputId ?? buildRandomId('msg');
      final origin = store.origin;
      if (!runtime.reserveQueuedInput(queuedId)) {
        return const SubmitQueueFull();
      }
      bool reserved;
      try {
        blocks = await _prepareAttachments(
          targetSessionId,
          queuedAgentText,
          draft,
          attachmentBlocks,
        );
        if (blocks == null) {
          return const SubmitRejected('attachment_failed');
        }
        modelBlocks = blocks.isEmpty
            ? <MessageBlock>[]
            : await hydrateChatBlocks(blocks, strict: true);
      } on ChatAttachmentException catch (error) {
        host.onComposerWarning?.call(tr(error.messageKey));
        return const SubmitRejected('attachment_failed');
      } finally {
        reserved = runtime.releaseQueuedInput(queuedId);
        logSendTiming('queued_attachments_prepared');
      }
      if (!reserved) {
        return const SubmitRejected('cancelled');
      }
      // The active turn can finish while the file is being decoded/copied.
      // In that case dispatch directly; there is no future queue-flush callback.
      if (!runtime.hasActiveRequest) {
        return _send(
          text,
          attachmentBlocks: blocks,
          pendingModelSelection: activeModel,
          preserveBoundModel: true,
          sessionIdOverride: targetSessionId,
          inputId: inputId,
          onStarted: onStarted,
          overrideReferences: overrideReferences,
          overrideHandoff: overrideHandoff,
        );
      }
      final queued = QueuedChatMessage(
        text: blocks.isEmpty ? trimmedText : chatBlocksText(blocks),
        agentText: blocks.isEmpty ? queuedAgentText : chatBlocksText(blocks),
        blocks: blocks,
        modelBlocks: modelBlocks,
        modelSelection: activeModel,
        inputId: queuedId,
        originId: origin.id,
        references: refs,
        sessionId: targetSessionId,
        handoff: pendingHandoff,
      );
      origin._sessions.add(targetSessionId);
      runtime.enqueueMessage(
        queued,
        onRemoved: (message, restore) {
          origin._sessions.remove(message.sessionId);
          if (restore && message.originId == origin.id && host.isMounted()) {
            _restoreQueuedDraft(message);
          }
        },
      );
      // workspace system-remind 只随用户主动发出的 turn 一起投递；
      // 排队阶段不单独注入，等 finally 里真正 send 时再带上。
      if (host.isMounted() && !fromQueue) {
        store.attachedReferences = [];
        if (overrideHandoff == null) {
          store.pendingHandoff = null;
        }
        host.clearComposer();
        host.focusComposer();
      }
      return SubmitQueued(queuedId);
    }
    if (trimmedText.isEmpty && pendingHandoff == null) {
      _log.info(
        'send: early return text="$text" pendingHandoff=$pendingHandoff',
      );
      return const SubmitRejected('empty_input');
    }
    final target = container.read(aiChatSessionProvider(targetSessionId));
    if (!fromQueue && !preserveBoundModel) {
      final blocked = _selectionBlock(pendingModelSelection);
      if (blocked != null) {
        _notifySendBlocked(target, blocked);
        return SubmitRejected(blocked.name);
      }
    }
    final proposed =
        pendingModelSelection ??
        target.boundModel ??
        container.read(sessionModelsProvider(scope.source)).defaultSelection;
    if (proposed == null) {
      _notifySendBlocked(target, ChatSendBlock.model_not_selected);
      return const SubmitRejected('model_not_selected');
    }
    if (_rejectUnsupportedAudio(
      target,
      draft,
      attachmentBlocks,
      pending: proposed,
    )) {
      return const SubmitRejected('audio_unsupported');
    }
    final retained = messagesSinceLatestCompact(target.messages);
    if (lookupCatalogImageInput(proposed.model) == false &&
        (draft?.hasImages == true ||
            attachmentBlocks.whereType<AiAttachmentBlock>().any(
              (b) => b.isImage,
            ) ||
            retained.any(
              (m) =>
                  m.blocks.whereType<AiAttachmentBlock>().any((b) => b.isImage),
            ))) {
      host.onComposerWarning?.call(tr(LocaleKeys.aiAttachmentModelUnsupported));
      return const SubmitRejected('image_unsupported');
    }
    logSendTiming('image_model_checked');
    var currentSession = pendingModelSelection == null
        ? _ensureSendModelSelection(targetSessionId, fallback: proposed)
        : await _applyPendingModelSelection(
            sessionId: targetSessionId,
            pending: pendingModelSelection,
          );
    if (currentSession == null) {
      return const SubmitRejected('model_switch_failed');
    }

    logSendTiming('model_and_auth_checked');
    final materialized = await _materializeSessionForSend(
      targetSessionId: targetSessionId,
      draft: currentSession,
      initialTitle: !scope.fromSessionCommand ? null : trimmedText,
    );
    if (materialized == null) {
      return const SubmitRejected('session_unavailable');
    }
    logSendTiming('session_materialized');
    targetSessionId = materialized.sessionId;
    currentSession = materialized.session;
    didMigrateToPersistedSession = materialized.didCreate;
    runtime = container.read(aiChatRuntimeProvider(targetSessionId).notifier);
    runtimeState = container.read(aiChatRuntimeProvider(targetSessionId));
    if (runtime.hasActiveRequest && !runtimeState.isSessionMutationInFlight) {
      // 准备期间另一条用户发送取得了执行入口；保留本条消息并走同一排队路径。
      return _send(
        text,
        draft: draft,
        attachmentBlocks: attachmentBlocks,
        sessionIdOverride: targetSessionId,
        inputId: inputId,
        onStarted: onStarted,
        overrideReferences: overrideReferences,
        overrideHandoff: overrideHandoff,
      );
    }
    if (runtime.hasActiveRequest || runtimeState.isSessionMutationInFlight) {
      _log.info(
        'session became busy while materializing; '
        'ignoring concurrent send sessionId=$targetSessionId',
      );
      return const SubmitRejected('session_mutation');
    }

    final refs = overrideReferences ?? store.attachedReferences;

    final hadMessages = currentSession.messages.isNotEmpty;
    final requestId = runtime.startRequest();
    enableCompletionDelivery(targetSessionId);
    sessionKeepAlive = container.listen(
      aiChatSessionProvider(targetSessionId),
      (_, _) {},
    );
    // An existence subscription closes with this scope even when the session
    // provider itself lives in the parent container.
    final scopeLifetime = container.listen(
      aiChatSessionProvider(targetSessionId).exists,
      (_, _) {},
    );
    final temporarySignal = materialized.temporarySignal;
    // 认领临时 signal、或本轮刚新建 session，两种情况都必须把真实 id 交还父级。
    // 只判 temporarySignal 会漏掉 activeSessionId 为 null 时直接 create 的路径：
    // 那条路上新建的 session 无人认领，消息写进去也没人订阅。
    if (temporarySignal != null || materialized.didCreate) {
      try {
        // 父级切换会卸载当前 chat panel；必须先让本轮请求持有真实 session，
        // 否则 autoDispose 会在 runner 读取模型前清掉刚初始化的 state。
        await host.onActiveSessionIdChanged!(targetSessionId);
        if (temporarySignal != null) {
          releaseAiChatNewSessionId(
            novelId: scope.novel.id,
            signal: temporarySignal,
          );
        }
      } catch (error, stackTrace) {
        _log.error(
          'failed to adopt materialized chat session '
          'sessionId=$targetSessionId signal=$temporarySignal',
          error: error,
          stackTrace: stackTrace,
        );
        host.onComposerWarning?.call(tr(LocaleKeys.aiChatSessionOpenFailed));
        runtime.markRequestIdle(requestId, notifyOnComplete: false);
        scopeLifetime.close();
        sessionKeepAlive.close();
        return const SubmitRejected('session_open_failed');
      }
    }
    store.sendGuardUntil = DateTime.now().add(
      const Duration(milliseconds: 400),
    );
    final runner = _buildTurnRunner();
    AiClient? aiService;
    var notifyOnComplete = false;
    var turnStarted = false;
    var restoreContinuation = false;
    var sentBlocks = const <AiMessageBlock>[];
    try {
      final resolution = await runner.resolveAiService(
        requestId: requestId,
        sessionId: targetSessionId,
      );
      aiService = resolution.client;
      if (scopeLifetime.closed ||
          runtime.cancelledRequestIds.contains(requestId)) {
        aiService?.dispose();
        aiService = null;
        return const SubmitRejected('cancelled');
      }
      if (aiService == null) {
        _notifySendBlocked(currentSession, resolution.block!);
        return SubmitRejected(resolution.block!.name);
      }

      logSendTiming('ai_service_resolved');
      runtime.attachAiService(aiService);

      if (didMigrateToPersistedSession) {
        await runner.reportSessionStart(currentSession);
      }

      notifyOnComplete = true;
      final slashCommand = _matchSlashCommand(trimmedText, availableSubAgents);
      final userMessageText = _buildAgentTextWithHandoff(
        trimmedText,
        _contentRefsOnly(refs),
        pendingHandoff,
      );
      final blocks = await _prepareAttachments(
        targetSessionId,
        userMessageText,
        draft,
        attachmentBlocks,
      );
      if (runtime.cancelledRequestIds.contains(requestId)) {
        return const SubmitRejected('cancelled');
      }
      if (blocks == null) {
        notifyOnComplete = false;
        return const SubmitRejected('attachment_failed');
      }
      logSendTiming('attachments_prepared', ' blocks=${blocks.length}');
      sentBlocks = blocks;
      final agent = await runner.getOrCreateChatAgent(
        sessionId: targetSessionId,
      );
      if (runtime.cancelledRequestIds.contains(requestId)) {
        return const SubmitRejected('cancelled');
      }
      logSendTiming('agent_ready');
      if (agent == null) {
        container
            .read(aiChatSessionProvider(targetSessionId).notifier)
            .addAssistantMessage(
              serviceUnavailableText,
              type: AiMessageType.text,
            );
        return const SubmitRejected('service_unavailable');
      }

      // agent 已确认可用，先投递 system-remind（持久化 + warm context），
      // 再落用户消息，保证 remind 在 agent history 中先于本轮输入。
      await _deliverCurrentContextReminds(targetSessionId);
      if (runtime.cancelledRequestIds.contains(requestId)) {
        return const SubmitRejected('cancelled');
      }
      _deliverNovelDraftRemind(targetSessionId);
      final slashRemind = _buildSlashCommandRemind(slashCommand);
      if (slashRemind != null) {
        _deliverSystemRemind(
          targetSessionId,
          slashRemind,
          kind: 'slash_subagent_hint',
        );
      }
      await _deliverSlashChipReminds(targetSessionId, refs);
      if (runtime.cancelledRequestIds.contains(requestId)) {
        return const SubmitRejected('cancelled');
      }
      logSendTiming('reminds_delivered');

      // slash chip（skill / subagent）名写入用户消息 metadata，供聊天记录气泡展示（随消息持久化）。
      final userMessage = container
          .read(aiChatSessionProvider(targetSessionId).notifier)
          .addUserMessage(
            blocks.isEmpty ? userMessageText : chatBlocksText(blocks),
            id: inputId,
            blocks: blocks,
            metadata: slashChipsMetadataFromReferences(refs),
          );

      logSendTiming('user_message_added');
      // Consume the draft only after initialization and user-message creation succeed.
      if (!fromQueue) {
        store.attachedReferences = [];
      }
      if (!fromQueue && overrideHandoff == null) {
        store.pendingHandoff = null;
      }
      if (host.isMounted() && !fromQueue) {
        host.clearComposer();
        host.focusComposer();
      }

      // 发送后强制贴底：清除「用户上滑」标记，让新用户消息与随后的流式回复滚入视图。
      if (host.isMounted()) {
        host.resetScroll();
      }

      final titleInstruction =
          trimmedText.isEmpty && pendingHandoff?.isSessionContinuation == true
          ? sessionContinuationInstruction
          : blocks.isEmpty
          ? trimmedText
          : chatBlocksText(blocks);
      if (!hadMessages && titleInstruction.isNotEmpty) {
        _maybeGenerateSessionTitle(targetSessionId, titleInstruction);
      }

      turnStarted = true;
      final receipt = SubmitStarted(userMessage.id, sessionId: targetSessionId);
      onStarted?.call(receipt);
      final outcome = await runner.runTurn(
        userMessage.content,
        requestId: requestId,
        sessionId: targetSessionId,
        userMessageId: userMessage.id,
        sourceTurnId: userMessage.id,
      );

      restoreContinuation = outcome.isFailed;
      if (outcome.isFailed && outcome.error != null) {
        // 失败保留用户消息：本轮可能已落库或已有工具改动，删 UI 消息既不回滚
        // 作品改动也不删 DB 行，只会让两边分叉、弄断轮次回退锚点。需要撤回时走
        // 用户消息上的常驻回退入口 rollbackTurnAndPrepareResend（回滚改动 +
        // 截断会话 + 回填 prompt），由用户决定是否连带回滚。
        runtime.invalidateAgent();
        if (host.isMounted()) {
          host.onComposerWarning?.call(outcome.error!.safeMessage);
        }
      }
      return receipt;
    } catch (error) {
      restoreContinuation = turnStarted;

      rethrow;
    } finally {
      try {
        if (restoreContinuation &&
            pendingHandoff?.isSessionContinuation == true &&
            !scopeLifetime.closed &&
            host.isMounted()) {
          store.pendingHandoff ??= pendingHandoff;
          store.attachedReferences = [
            ...refs.where((ref) => !store.attachedReferences.contains(ref)),
            ...store.attachedReferences,
          ];
          // clearComposer dropped the attachment atoms; rebuild them from blocks.
          host.restoreComposerText?.call(
            sentBlocks.isEmpty
                ? trimmedText
                : host.encodeComposerBlocks?.call(sentBlocks) ?? trimmedText,
          );
        }
      } finally {
        try {
          // The runtime completes the request even after its scope is disposed.
          runtime.markRequestIdle(
            requestId,
            notifyOnComplete: notifyOnComplete,
          );
          if (aiService != null) {
            runtime.clearAiService(aiService);
          }
          if (!scopeLifetime.closed) {
            await _flushQueuedMessageAfterRequest(targetSessionId, requestId);
          }
        } finally {
          scopeLifetime.close();
          sessionKeepAlive.close();
        }
      }
    }
  }

  Future<
    ({
      String sessionId,
      AiChatSessionState session,
      bool didCreate,
      String? temporarySignal,
    })?
  >
  _materializeSessionForSend({
    required String? targetSessionId,
    required AiChatSessionState draft,
    required String? initialTitle,
  }) async {
    final currentId = draft.sessionId ?? targetSessionId;
    if (currentId != null && !isTemporaryAiChatSessionId(currentId)) {
      return (
        sessionId: currentId,
        session: draft,
        didCreate: false,
        temporarySignal: null,
      );
    }

    final databasePath = scope.databasePath;
    final novelId = scope.novel.id;
    if (databasePath == null || databasePath.isEmpty) {
      _log.error(
        'cannot materialize chat session: missing novel persistence '
        'temporarySessionId=$currentId novelId=$novelId',
      );
      host.onComposerWarning?.call(tr(LocaleKeys.aiChatWorkUnavailable));
      return null;
    }

    final signal = currentId != null && isTemporaryAiChatSessionId(currentId)
        ? currentId
        : null;
    // 走到这里说明必须新建(或认领)一个真实 session，调用方**一定**要能接住新 id：
    // 消息全部写进 `aiChatSessionProvider(<新 id>)`，父级不更新 activeSessionId 的话
    // UI 仍订阅旧 key，会出现「日志里 turn 正常跑完、界面停在空态」的静默故障。
    // 早先这里只挡了 signal != null 的临时 id 路径，activeSessionId 直接为 null 的
    // 调用方(canvas 页)从这里静默漏了过去。
    if (host.onActiveSessionIdChanged == null) {
      _log.error(
        'cannot materialize chat session without an adoption callback '
        'temporarySessionId=$signal novelId=$novelId',
      );
      host.onComposerWarning?.call(tr(LocaleKeys.aiChatSessionOpenFailed));
      return null;
    }
    var createdByThisCall = false;
    Future<String> create() async {
      createdByThisCall = true;
      final sessionId = buildRandomId('ai_session');
      final title = initialTitle != null && initialTitle.isNotEmpty
          ? initialTitle.characters.take(20).toString()
          : draft.title.trim().isEmpty
          ? tr(LocaleKeys.aiSessionTitleDefault)
          : draft.title;
      final persistence = container.read(
        aiSessionPersistenceServiceProvider(
          novelId: novelId,
          databasePath: databasePath,
        ),
      );
      final save = !scope.fromSessionCommand
          ? persistence.createActiveSession
          : persistence.upsertSession;
      await save(
        id: sessionId,
        title: title,
        provider: draft.providerId,
        model: draft.model,
        mode: draft.sessionMode.value,
        agentSlug: draft.agentSlug,
        reasoningEffort: draft.reasoningEffort,
      );
      container
          .read(aiChatSessionProvider(sessionId).notifier)
          .startNewSession(
            sessionId: sessionId,
            title: title,
            providerId: draft.providerId,
            model: draft.model,
            reasoningEffort: draft.reasoningEffort,
            sessionMode: draft.sessionMode,
            agentSlug: draft.agentSlug,
          );
      return sessionId;
    }

    try {
      final sessionId = signal == null
          ? await create()
          : await materializeAiChatNewSession(
              novelId: novelId,
              signal: signal,
              create: create,
            );
      final session = container.read(aiChatSessionProvider(sessionId));
      return (
        sessionId: sessionId,
        session: session,
        didCreate: createdByThisCall,
        temporarySignal: signal,
      );
    } catch (error, stackTrace) {
      _log.error(
        '[DB] CREATE ai_chat_sessions failed '
        'temporarySessionId=$currentId novelId=$novelId '
        'databasePath=$databasePath',
        error: error,
        stackTrace: stackTrace,
      );
      host.onComposerWarning?.call(tr(LocaleKeys.aiChatSessionCreateFailed));
      return null;
    }
  }

  Future<AiChatSessionState?> _applyPendingModelSelection({
    required String? sessionId,
    required PendingChatModelSelection pending,
  }) async {
    final current = container.read(aiChatSessionProvider(sessionId));
    final modelChanged = !pending.hasSameModelAs(current);
    final effortChanged = pending.reasoningEffort != current.reasoningEffort;
    if (!modelChanged && !effortChanged) {
      return current;
    }

    final runtimeState = container.read(aiChatRuntimeProvider(sessionId));
    if (runtimeState.isRequestInFlight ||
        runtimeState.activeToolExecutions > 0) {
      _log.warning(
        'model switch rejected while request is active '
        'sessionId=$sessionId inFlight=${runtimeState.isRequestInFlight} '
        'toolExecutions=${runtimeState.activeToolExecutions}',
      );
      return null;
    }

    final messages = modelChanged
        ? stripProviderPrivateConversationState(current.messages)
        : current.messages;
    final persistedSessionId = current.sessionId;
    final databasePath = scope.databasePath;
    final novelId = scope.novel.id;
    if (persistedSessionId != null &&
        !isTemporaryAiChatSessionId(persistedSessionId) &&
        databasePath != null &&
        databasePath.isNotEmpty) {
      final persistence = container.read(
        aiSessionPersistenceServiceProvider(
          novelId: novelId,
          databasePath: databasePath,
        ),
      );
      final novelDatabase = container.read(
        novelContentDatabaseProvider(databasePath),
      );
      var didSaveSanitizedMessages = false;
      try {
        if (modelChanged) {
          await persistence.saveMessages(
            sessionId: persistedSessionId,
            messages: messages,
            novelDatabase: novelDatabase,
          );
          didSaveSanitizedMessages = true;
        }
        await persistence.updateModelSelection(
          id: persistedSessionId,
          provider: pending.providerId,
          model: pending.model,
          reasoningEffort: pending.reasoningEffort,
        );
      } catch (error, stackTrace) {
        if (didSaveSanitizedMessages) {
          try {
            await persistence.saveMessages(
              sessionId: persistedSessionId,
              messages: current.messages,
              novelDatabase: novelDatabase,
            );
          } catch (restoreError, restoreStackTrace) {
            _log.error(
              '[DB] RESTORE ai_chat_messages after model switch failure '
              'sessionId=$persistedSessionId',
              error: restoreError,
              stackTrace: restoreStackTrace,
            );
          }
        }
        _log.error(
          '[DB] SWITCH ai_chat_sessions failed '
          'sessionId=$persistedSessionId provider=${pending.providerId} '
          'model=${pending.model}',
          error: error,
          stackTrace: stackTrace,
        );
        if (host.isMounted()) {
          host.onComposerWarning?.call(
            tr(LocaleKeys.aiChatModelSwitchSaveFailed),
          );
        }
        return null;
      }
    }

    container
        .read(aiChatRuntimeProvider(sessionId).notifier)
        .cancel(source: AiChatCancelSource.modelSwitch);
    container
        .read(aiChatSessionProvider(sessionId).notifier)
        .applyModelSwitch(
          providerId: pending.providerId,
          model: pending.model,
          reasoningEffort: pending.reasoningEffort,
          messages: messages,
        );
    return container.read(aiChatSessionProvider(sessionId));
  }

  /// 重试某条失败的 assistant 消息（复用其前一条用户消息文本）。
  /// 行为与原桌面 `_retryAssistantMessage` 一致。
  Future<void> retry(String assistantMessageId) async {
    final runtime = container.read(
      aiChatRuntimeProvider(scope.activeSessionId).notifier,
    );
    final release = runtime.retainSessionEntry();
    enableCompletionDelivery(scope.activeSessionId);
    try {
      await _retry(assistantMessageId);
    } finally {
      release();
    }
  }

  Future<void> _retry(String assistantMessageId) async {
    final targetSessionId = scope.activeSessionId;
    final runtimeState = container.read(aiChatRuntimeProvider(targetSessionId));
    if (container
            .read(aiChatRuntimeProvider(targetSessionId).notifier)
            .hasActiveRequest ||
        runtimeState.isSessionMutationInFlight) {
      return;
    }

    final messages = container
        .read(aiChatSessionProvider(targetSessionId))
        .messages;
    final failedIndex = messages.indexWhere(
      (message) => message.id == assistantMessageId,
    );
    if (failedIndex <= 0) {
      return;
    }

    AiMessage? previousUserMessage;
    for (var index = failedIndex - 1; index >= 0; index--) {
      final candidate = messages[index];
      if (candidate.role == AiMessageRole.user &&
          candidate.type != AiMessageType.system_remind) {
        previousUserMessage = candidate;
        break;
      }
    }
    final retryText = previousUserMessage?.effectiveText.trim();
    if (retryText == null || retryText.isEmpty) {
      return;
    }

    final session = _ensureSendModelSelection(targetSessionId);
    if (session == null) {
      return;
    }
    final retryRuntimeState = container.read(
      aiChatRuntimeProvider(targetSessionId),
    );
    if (container
            .read(aiChatRuntimeProvider(targetSessionId).notifier)
            .hasActiveRequest ||
        retryRuntimeState.isSessionMutationInFlight) {
      _log.info(
        'retry ignored after async preparation because session became busy '
        'sessionId=$targetSessionId',
      );
      return;
    }

    final runtime = container.read(
      aiChatRuntimeProvider(targetSessionId).notifier,
    );
    final requestId = runtime.startRequest();
    store.sendGuardUntil = DateTime.now().add(
      const Duration(milliseconds: 400),
    );
    final runner = _buildTurnRunner();
    AiClient? aiService;
    var notifyOnComplete = false;
    late ChatTurnOutcome outcome;
    try {
      final resolution = await runner.resolveAiService(
        requestId: requestId,
        sessionId: targetSessionId,
      );
      aiService = resolution.client;
      if (aiService == null) {
        _notifySendBlocked(session, resolution.block!);
        return;
      }

      runtime.attachAiService(aiService);
      if (host.isMounted()) {
        host.resetScroll();
      }
      // warm agent 直接注入 context；冷启动时 runTurn 内重建 history 自然回放
      // 已持久化的 remind 消息。
      await _deliverCurrentContextReminds(targetSessionId);

      notifyOnComplete = true;
      outcome = await runner.runTurn(
        retryText,
        requestId: requestId,
        sessionId: targetSessionId,
        streamingMessageId: assistantMessageId,
        userMessageId: previousUserMessage?.id,
        sourceTurnId: previousUserMessage?.id,
      );
    } finally {
      runtime.markRequestIdle(requestId, notifyOnComplete: notifyOnComplete);
      if (aiService != null) {
        runtime.clearAiService(aiService);
      }
      await _flushQueuedMessageAfterRequest(targetSessionId, requestId);
    }
    if (outcome.isFailed && outcome.error != null) {
      // 与 send 失败分支同理：保留原 user 消息，只提示失败。撤回交给该消息上的
      // 常驻回退入口，避免删 UI 消息而 DB/作品改动仍在。
      runtime.invalidateAgent();
      host.onComposerWarning?.call(outcome.error!.safeMessage);
    }
  }

  /// 回退本轮 AI 改动并准备重发：回退工作区变更 + 截断会话至该 user 消息之前 +
  /// 返回原 prompt 文本供调用方放入 composer。
  ///
  /// 返回值：原 prompt 文本；无匹配消息或目标恢复失败时返回 null。
  Future<String?> rollbackTurnAndPrepareResend(String userMessageId) async {
    final targetSessionId = scope.activeSessionId;
    final session = container.read(aiChatSessionProvider(targetSessionId));
    final messages = session.messages;
    final userMessageIndex = messages.indexWhere(
      (message) => message.id == userMessageId,
    );
    if (userMessageIndex < 0) {
      return null;
    }
    final userMessage = messages[userMessageIndex];
    final originalPrompt = userMessage.effectiveText.trim();
    if (originalPrompt.isEmpty) {
      return null;
    }
    final runtime = container.read(
      aiChatRuntimeProvider(targetSessionId).notifier,
    );
    if (!runtime.tryBeginSessionMutation()) {
      _log.info(
        'rollback ignored while session history mutation is in progress '
        'sessionId=$targetSessionId',
      );
      return null;
    }

    final sessionSubscription = container.listen(
      aiChatSessionProvider(targetSessionId),
      (_, _) {},
    );
    try {
      if (runtime.hasActiveRequest) {
        cancel(targetSessionId, source: AiChatCancelSource.rollback);
        await runtime.waitForActiveRequests();
      }

      final latestSession = container.read(
        aiChatSessionProvider(targetSessionId),
      );
      final latestMessages = latestSession.messages;
      final latestUserMessageIndex = latestMessages.indexWhere(
        (message) => message.id == userMessageId,
      );
      if (latestUserMessageIndex < 0) {
        return null;
      }
      final rollbackTurnIds = rollbackTurnIdsForTruncatedMessages(
        latestMessages,
        latestUserMessageIndex,
      );
      try {
        await runtime.subAgents.stopTurns(rollbackTurnIds.toSet());
        await runtime.operations.stopTurns(rollbackTurnIds.toSet());
      } catch (error, stackTrace) {
        _log.error(
          'rollback child cleanup failed sessionId=$targetSessionId',
          error: error,
          stackTrace: stackTrace,
        );
        host.onComposerWarning?.call(tr(LocaleKeys.historyRollbackFailed));
        return null;
      }

      final truncated = container
          .read(aiChatSessionProvider(targetSessionId))
          .messages
          .sublist(0, latestUserMessageIndex);
      // 持久化失败时也不能复用已回滚的 Agent 上下文。先保留原消息，
      // 等内容回滚和会话截断都成功后再替换运行时列表。
      runtime.invalidateAgent();
      if (targetSessionId != null &&
          (scope.databasePath?.isNotEmpty == true ||
              scope.novel.contentDatabasePath?.isNotEmpty == true)) {
        try {
          final work = localWorkRef(scope.novel.id);
          final commands = await container.read(
            changeHistoryCommandsProvider(work).future,
          );
          final result = await commands.rollbackTurns(
            (work: work, sessionId: targetSessionId),
            turnIds: rollbackTurnIds,
            retainedMessages: truncated,
          );
          if (result.skippedPaths.isNotEmpty) {
            host.onComposerWarning?.call(
              tr(
                LocaleKeys.historyRollbackSkipped,
                namedArgs: {
                  'restored': '${result.rolledBack}',
                  'skipped': '${result.skippedPaths.length}',
                },
              ),
            );
          }
        } catch (error, stackTrace) {
          _log.error(
            'rollbackTurnAndPrepareResend rollbackTurn error=$error '
            'sessionId=$targetSessionId userMessageId=$userMessageId',
            error: error,
            stackTrace: stackTrace,
          );
          host.onComposerWarning?.call(tr(LocaleKeys.historyRollbackFailed));
          return null;
        }
      }

      container
          .read(aiChatSessionProvider(targetSessionId).notifier)
          .replaceMessages(truncated);

      if (userMessage.blocks.any((b) => b is AiAttachmentBlock)) {
        return host.encodeComposerBlocks?.call(userMessage.blocks) ??
            originalPrompt;
      }
      return originalPrompt;
    } finally {
      runtime.endSessionMutation();
      sessionSubscription.close();
    }
  }

  /// 取消指定会话当前在途请求。行为与原桌面 `_cancelActiveRequest` 一致。
  QueuedChatMessage? cancel(
    String? runtimeSessionId, {
    AiChatCancelSource source = AiChatCancelSource.stopButton,
  }) {
    return stopSession(container, runtimeSessionId, source: source);
  }

  static QueuedChatMessage? stopSession(
    ProviderContainer container,
    String? runtimeSessionId, {
    AiChatCancelSource source = AiChatCancelSource.stopButton,
  }) {
    _cancelActiveRequest(container, runtimeSessionId, source: source);
    // 停止回复时，把尚未送达的排队消息恢复到输入框。
    return container
        .read(aiChatRuntimeProvider(runtimeSessionId).notifier)
        .clearQueuedMessage(restore: true);
  }

  static bool _cancelActiveRequest(
    ProviderContainer container,
    String? runtimeSessionId, {
    required AiChatCancelSource source,
  }) {
    final sessionId = runtimeSessionId;
    if (sessionId == null || sessionId.isEmpty) {
      return false;
    }
    final runtimeState = container.read(aiChatRuntimeProvider(sessionId));
    final runtime = container.read(aiChatRuntimeProvider(sessionId).notifier);
    if (!runtimeState.isRequestInFlight || runtimeState.requestSequence == 0) {
      if (_log.isDebugEnabled) {
        _log.debug(
          'cancel IGNORED sessionId=$sessionId '
          'isRequestInFlight=${runtimeState.isRequestInFlight} '
          'seq=${runtimeState.requestSequence}',
        );
      }
      return false;
    }
    _log.info(
      'cancel sessionId=$sessionId '
      'requestId=${runtimeState.requestSequence} '
      'isRequestInFlight=${runtimeState.isRequestInFlight}',
    );
    final sessionNotifier = container.read(
      aiChatSessionProvider(sessionId).notifier,
    );
    sessionNotifier.cancelPendingToolCallsForRequest(
      runtimeState.requestSequence,
    );
    runtime.cancelRequest(runtimeState.requestSequence, source: source);
    sessionNotifier.endStreamingMessage();
    sessionNotifier.removeLastAssistantMessageIfInvisible();
    return true;
  }

  bool _queuedModelUnavailable(PendingChatModelSelection? selection) =>
      selection != null &&
      container.read(
            currentAiConfigProvider(
              providerId: selection.providerId,
              model: selection.model,
            ),
          ) ==
          null;

  ChatSendBlock? _selectionBlock(PendingChatModelSelection? selection) {
    if (selection == null) {
      return null;
    }
    final models = container.read(sessionModelsProvider(scope.source));
    if (!models.canSelect) {
      return ChatSendBlock.session_unavailable;
    }
    return models.options.any((item) => item.id == selection.id)
        ? null
        : ChatSendBlock.model_unavailable;
  }

  AiChatSessionState? _ensureSendModelSelection(
    String? sessionId, {
    PendingChatModelSelection? fallback,
  }) {
    final session = container.read(aiChatSessionProvider(sessionId));
    if (session.providerId != null && session.model != null) {
      return session;
    }
    final option =
        fallback ??
        container.read(sessionModelsProvider(scope.source)).defaultSelection;
    if (option == null) {
      _notifySendBlocked(session, ChatSendBlock.model_not_selected);
      return null;
    }
    container
        .read(aiChatSessionProvider(sessionId).notifier)
        .selectModel(
          providerId: option.providerId,
          model: option.model,
          reasoningEffort: option.reasoningEffort,
        );
    return container.read(aiChatSessionProvider(sessionId));
  }

  /// 发送被门禁拦住时给用户可见提示（桌面 composer notice / 移动端 snackbar）。
  ///
  /// 仅空会话（尚无历史）在绑定模型失效时自动弹出换模选择器作为便捷入口；
  /// 有历史的会话不自动弹出——用户可随时用 composer 的模型选择器换模，切换会
  /// 随下一次发送清理跨模型不可重放的私有推理状态（见 _applyPendingModelSelection）。
  void _notifySendBlocked(AiChatSessionState session, ChatSendBlock block) {
    if (!host.isMounted()) {
      return;
    }
    final hasHistory = session.messages.isNotEmpty;
    final messageKey = _blockedMessageKey(block, hasHistory);
    host.onComposerWarning?.call(tr(messageKey));
    if (block == ChatSendBlock.model_unavailable && !hasHistory) {
      host.openModelSelector();
    }
  }

  /// 取消待发送队列，并取消已 stage 的 `queued_chat`。
  ///
  /// [restoreToComposer] 为 true 时把文案追加回输入框，并恢复原始引用。
  QueuedChatMessage? clearQueuedMessage({bool restoreToComposer = false}) {
    return container
        .read(aiChatRuntimeProvider(scope.activeSessionId).notifier)
        .clearQueuedMessage(restore: restoreToComposer);
  }

  void _restoreQueuedDraft(QueuedChatMessage queued) {
    if (queued.text.isNotEmpty) {
      host.restoreComposerText?.call(_queuedDraftText(queued));
    }
    // 恢复排队消息「原本携带的引用」，覆盖排队后又新增的引用：恢复出的文案与其
    // 原始引用配对，避免再次发送时引用上下文已变（排队时 composer 引用已被清空）。
    store.attachedReferences = List<AiContextReference>.from(queued.references);
    if (queued.handoff != null && store.pendingHandoff == null) {
      store.pendingHandoff = queued.handoff;
    }
    host.focusComposer();
  }

  /// 中断当前回复，等取消清理完成后用同一会话的普通发送入口接力。
  Future<void> sendQueuedMessageNow() async {
    final sessionId = scope.activeSessionId;
    final runtimeState = container.read(aiChatRuntimeProvider(sessionId));
    final queued = runtimeState.queuedMessage;
    if (queued == null || queued.sendOnNextTurn) {
      return;
    }
    if (runtimeState.isSessionMutationInFlight) {
      _log.info(
        'send queued-now ignored while session history mutation is in progress '
        'sessionId=$sessionId',
      );
      return;
    }
    final runtime = container.read(aiChatRuntimeProvider(sessionId).notifier);
    final requestId = runtimeState.requestSequence;
    if (!runtime.hasActiveRequest) {
      await _flushQueuedMessageAfterRequest(sessionId, requestId);
      return;
    }
    final release = runtime.retainSessionEntry();
    final sessionLease = container.listen(
      aiChatSessionProvider(sessionId),
      (_, _) {},
    );
    try {
      if (!_cancelActiveRequest(
        container,
        sessionId,
        source: AiChatCancelSource.sendQueuedMessageNow,
      )) {
        return;
      }
      // 普通聊天的 finally 会接力。由后台任务启动的请求没有队列回调，
      // 因此等它收尾后，在原队列仍待发送时由此接力。
      await runtime.waitForRequestCompletion(requestId);
      if (identical(runtime.queuedMessage, queued)) {
        await _flushQueuedMessageAfterRequest(sessionId, requestId);
      }
    } finally {
      sessionLease.close();
      release();
    }
  }

  /// 请求结束后接力发送排队消息，包含「立刻发送」触发的取消收尾。
  ///
  /// 设计决策：普通排队消息的自动接力沿用上一条请求 Controller 的
  /// scope.workspace* 与 promptContext，不随排队期间的界面工作区切换而改变。
  /// 队列不保存独立工作区快照；这里继续使用本 Controller.send 是有意行为。
  ///
  /// 离页时 staged 的消息本应在下一轮由 turn runner 消费；若本轮报错/取消前
  /// 未能消费，这里取回并 unstage。界面仍在时恢复到输入框；界面已卸载时，继续按
  /// 原有引用与 handoff 在后台接力发送，避免用户消息丢失。
  Future<void> _flushQueuedMessageAfterRequest(
    String? sessionId,
    int requestId,
  ) async {
    final runtimeState = container.read(aiChatRuntimeProvider(sessionId));
    // 旧请求可能晚于新请求收尾。历史变更期间也要保留队列，等恢复可发送再消费。
    if (runtimeState.requestSequence != requestId ||
        runtimeState.isSessionMutationInFlight) {
      return;
    }
    final runtime = container.read(aiChatRuntimeProvider(sessionId).notifier);
    final pending = runtime.queuedMessage;
    if (pending == null) {
      return;
    }
    if (pending.sendOnNextTurn &&
        host.isMounted() &&
        pending.originId == store.origin.id) {
      runtime.clearQueuedMessage(restore: true);
      return;
    }
    if (_queuedModelUnavailable(pending.modelSelection)) {
      runtime.clearQueuedMessage(restore: true);
      _notifySendBlocked(
        container.read(aiChatSessionProvider(sessionId)),
        ChatSendBlock.model_unavailable,
      );
      return;
    }
    final queuedMessage = runtime.clearQueuedMessage()!;
    if (!host.isMounted()) {
      await _sendDetachedQueuedMessage(sessionId, queuedMessage);
      return;
    }
    await send(
      queuedMessage.text,
      sessionIdOverride: sessionId,
      inputId: queuedMessage.inputId,
      pendingModelSelection: queuedMessage.modelSelection,
      attachmentBlocks: queuedMessage.blocks,
      overrideReferences: queuedMessage.references,
      overrideHandoff: queuedMessage.handoff,
    );
  }

  /// UI 已卸载后仍要发送的队列使用独立的普通 store，不能继续写 panel-scoped 的
  /// hooks notifier。保留上下文同步回调，它们只同步 Agent 上下文到会话状态。
  /// 工作区沿用上述自动接力决策：新 Controller 复制原 scope.workspace* 与
  /// promptContext，离页不会重新选择工作区上下文。
  Future<void> _sendDetachedQueuedMessage(
    String? sessionId,
    QueuedChatMessage message,
  ) {
    return ChatSessionController(
      container: container,
      scope: ChatScope(
        activeSessionId: sessionId,
        source: scope.source,
        fromSessionCommand: scope.fromSessionCommand,
        novel: scope.novel,
        databasePath: scope.databasePath,
        workspaceSection: scope.workspaceSection,
        workspaceItemId: scope.workspaceItemId,
        workspaceTitle: scope.workspaceTitle,
      ),
      host: ChatHost(
        clearComposer: () {},
        focusComposer: () {},
        openModelSelector: () {},
        resetScroll: () {},
        isMounted: () => false,
        onContextCompacted: host.onContextCompacted,
        onContextSettled: host.onContextSettled,
      ),
      store: DefaultChatComposerStore(),
      promptBuilder: promptBuilder,
      availableSubAgents: availableSubAgents,
      aiPromptService: aiPromptService,
      promptContext: promptContext,

      // UI 已卸载：建议没有落点，工具不下发。
      nextActionEnvironment: nextActionEnvironment,
      supportsNextActionSuggestions: false,
    ).send(
      message.text,
      sessionIdOverride: sessionId,
      inputId: message.inputId,
      pendingModelSelection: message.modelSelection,
      attachmentBlocks: message.blocks,
      overrideReferences: message.references,
      overrideHandoff: message.handoff,
    );
  }

  @visibleForTesting
  Future<void> flushQueuedMessageAfterRequestForTest(
    String? sessionId,
    int requestId,
  ) {
    return _flushQueuedMessageAfterRequest(sessionId, requestId);
  }

  /// 设计决策：日期与工作区提醒只在发送入口按当时最新压缩边界后的消息去重。
  /// Agent 随后在本轮内压缩时，不强制保留或重新投递这两类提醒，因此不保证
  /// 本轮压缩后的每次 LLM 请求仍有独立提醒；下次进入发送入口时再检查补发。
  Future<void> _deliverCurrentContextReminds(String? sessionId) async {
    await _deliverCurrentWorkspaceContextRemind(sessionId);
    _deliverCurrentDateRemind(sessionId);
  }

  /// 测试发送、重试和立即发送排队消息共同使用的上下文投递链路。
  @visibleForTesting
  Future<void> debugDeliverCurrentContextReminds(String? sessionId) =>
      _deliverCurrentContextReminds(sessionId);

  Future<CurrentWorkspaceContext?> _currentScreenplaySelection() async {
    final databasePath = scope.databasePath;
    if (databasePath == null) {
      return null;
    }
    final work = localWorkRef(scope.novel.id);
    final queries = await container.read(
      screenplayQueriesProvider(work).future,
    );
    final selectedEpisodeId = promptContext.currentEpisodeId?.trim();
    var episode = selectedEpisodeId == null || selectedEpisodeId.isEmpty
        ? null
        : await queries.getEpisode((work: work, episodeId: selectedEpisodeId));
    final selectedSeasonId = promptContext.currentSeasonId?.trim();
    final seasonId = selectedSeasonId == null || selectedSeasonId.isEmpty
        ? episode?.seasonId
        : selectedSeasonId;
    final season = seasonId == null
        ? null
        : await queries.getSeason((work: work, seasonId: seasonId));
    if (season == null) {
      return null;
    }
    // 切季后残留的上一季集选择不能与当前季一起发送。
    if (episode?.seasonId != season.id) {
      episode = null;
    }
    if (episode == null && !promptContext.hasMultipleSeasons) {
      return null;
    }
    return CurrentWorkspaceContext(
      seasonId: promptContext.hasMultipleSeasons ? season.id : null,
      episodeId: episode?.id,
      episodeNumber: episode?.episodeNumber,
      episodeTitle: episode?.title.trim(),
    );
  }

  /// 完整上下文随主动 send / retry / sendQueuedMessageNow 投递。
  /// 以压缩后消息流中的最后一条提醒去重，资源或季集变化均会更新。
  Future<void> _deliverCurrentWorkspaceContextRemind(String? sessionId) async {
    final context = await _currentWorkspaceContext();
    final messages = messagesSinceLatestCompact(
      container.read(aiChatSessionProvider(sessionId)).messages,
    );
    final previous = _latestCurrentWorkspaceContextReminder(messages);
    if (context == null && previous == null) {
      return;
    }
    final remind = _buildCurrentWorkspaceContextRemind(context);
    if (previous == remind) {
      return;
    }
    _deliverSystemRemind(sessionId, remind, kind: 'current_workspace_context');
  }

  /// 投递 current_date system-remind：environment 块删除后由这里按需告知模型
  /// 「今天」。消息流持久化本身就是真源（跨天或新会话时最后一条不再是今天），
  /// 无需 runtime key；当天已投过则跳过。
  void _deliverCurrentDateRemind(String? sessionId) {
    final session = container.read(aiChatSessionProvider(sessionId));
    final date = currentDateRemindDateString(DateTime.now());
    if (hasLatestCurrentDateReminder(
      messagesSinceLatestCompact(session.messages),
      date,
    )) {
      return;
    }
    _deliverSystemRemind(
      sessionId,
      buildCurrentDateRemind(date),
      kind: 'current_date',
    );
  }

  /// 「快速开书」草稿：仅 `scope.novel.draft` 为 true 且本会话未投过时，注入一条
  /// active novel_draft remind，让创作向导据此在方向定后询问「加入书架」。
  void _deliverNovelDraftRemind(String? sessionId) {
    if (!scope.novel.draft) {
      return;
    }
    final runtime = container.read(aiChatRuntimeProvider(sessionId).notifier);
    if (!runtime.needsNovelDraftRemind()) {
      return;
    }
    _deliverSystemRemind(
      sessionId,
      novelDraftRemindActive,
      kind: novelDraftRemindKind,
    );
    runtime.markNovelDraftRemindSent();
  }

  void _deliverSystemRemind(
    String? sessionId,
    String remind, {
    required String kind,
  }) {
    deliverSystemRemindToSession(container, sessionId, remind, kind: kind);
  }

  /// 测试入口：覆盖「agent 处理中投递 system-remind」路径（da7e58ef）。
  @visibleForTesting
  void debugDeliverSystemRemind(
    String? sessionId,
    String remind, {
    required String kind,
  }) {
    _deliverSystemRemind(sessionId, remind, kind: kind);
  }

  String _buildCurrentWorkspaceContextRemind(CurrentWorkspaceContext? view) {
    if (view == null) {
      return "<system-remind type='current_workspace_context' status='cleared' />";
    }
    // 路径资源以 path 首段标记 section（选中卷时标 volumes）；导演台通过
    // staging_id 寻址，不生成 Read 不支持的路径。
    final buffer = StringBuffer(
      "<system-remind type='current_workspace_context'",
    );
    if (view.inProductionCanvas) {
      buffer.write(" view='production_canvas'");
    }
    final path = view.path;
    final stagingId = view.stagingId;
    if (stagingId != null && stagingId.isNotEmpty) {
      buffer.write(" section='stagings'");
    } else if (path != null && path.isNotEmpty) {
      final sectionLabel = path
          .split('/')
          .firstWhere((segment) => segment.trim().isNotEmpty);
      buffer.write(" section='${escapeXmlAttribute(sectionLabel)}'");
    }
    if (path != null && path.isNotEmpty) {
      buffer.write(" path='${escapeXmlAttribute(path)}'");
    }
    if (view.title != null) {
      buffer.write(" title='${escapeXmlAttribute(view.title!)}'");
    }
    if (stagingId != null && stagingId.isNotEmpty) {
      buffer.write(" staging_id='${escapeXmlAttribute(stagingId)}'");
    }
    buffer.write(" hint='${escapeXmlAttribute(view.hint)}'");
    // 剧本属性：选中集级/场级资源时附带集归属；season_id 仅多季作品注入。
    final episodeId = view.episodeId?.trim();
    if (episodeId != null && episodeId.isNotEmpty) {
      buffer.write(" episode_id='${escapeXmlAttribute(episodeId)}'");
    }
    final episodeNumber = view.episodeNumber;
    if (episodeNumber != null) {
      buffer.write(" episode_number='$episodeNumber'");
    }
    final episodeTitle = view.episodeTitle?.trim();
    if (episodeTitle != null && episodeTitle.isNotEmpty) {
      buffer.write(" episode_title='${escapeXmlAttribute(episodeTitle)}'");
    }
    final seasonId = view.seasonId?.trim();
    if (seasonId != null && seasonId.isNotEmpty) {
      buffer.write(" season_id='${escapeXmlAttribute(seasonId)}'");
    }
    buffer.write(' />');
    return buffer.toString();
  }

  /// 测试入口：解析 current workspace context（验证 canvas name / 卷路径映射）。
  @visibleForTesting
  Future<CurrentWorkspaceContext?> resolveCurrentWorkspaceContextForTest() {
    return _currentWorkspaceContext();
  }

  /// 测试入口：构造 remind 字符串（验证 section 标签以 path 为准）。
  @visibleForTesting
  String buildCurrentWorkspaceContextRemindForTest(
    CurrentWorkspaceContext? view,
  ) {
    return _buildCurrentWorkspaceContextRemind(view);
  }

  /// 测试入口：覆盖 current_date remind 的按需投递路径（当日去重）。
  @visibleForTesting
  void debugDeliverCurrentDateRemind(String? sessionId) {
    _deliverCurrentDateRemind(sessionId);
  }

  /// 合并当前资源、制作视图与季集选择，三者都为空才清除上下文。
  Future<CurrentWorkspaceContext?> _currentWorkspaceContext() async {
    final resource = await _currentWorkspaceResource();
    // 具体剧本资源的归属只能来自资源自身；所属集缺失时也不合并宿主选择，
    // 避免把旧季集贴到仍然存在的场次路径上。
    if (promptContext.contentKind != contentKindScreenplay ||
        const {
          NovelWorkspaceSection.screenplay_outline,
          NovelWorkspaceSection.screenplay_script,
          NovelWorkspaceSection.screenplay_scenes,
        }.contains(resource?.section)) {
      return resource;
    }
    final selection = await _currentScreenplaySelection();
    if (selection == null) {
      return resource;
    }
    return CurrentWorkspaceContext(
      section: resource?.section,
      path: resource?.path,
      title: resource?.title,
      stagingId: resource?.stagingId,
      inProductionCanvas: resource?.inProductionCanvas ?? false,
      hint: resource?.hint ?? selection.hint,
      seasonId: selection.seasonId,
      episodeId: selection.episodeId,
      episodeNumber: selection.episodeNumber,
      episodeTitle: selection.episodeTitle,
    );
  }

  /// 校验当前资源并解析 AI 路径：canvas 按 name 寻址，卷使用 /volumes/{id}；
  /// 剧本资源附带真实集归属。资源不存在时不再携带旧的路径。
  Future<CurrentWorkspaceContext?> _currentWorkspaceResource() async {
    final section = scope.workspaceSection;
    if (section == null || section.isReadOnly) {
      return null;
    }
    if (section == NovelWorkspaceSection.novel_description) {
      return CurrentWorkspaceContext(
        section: section,
        path: section.aiResourcePath(itemId: scope.novel.id),
        title: scope.workspaceTitle?.trim().isNotEmpty == true
            ? scope.workspaceTitle!.trim()
            : scope.novel.title.trim(),
      );
    }
    final databasePath = scope.databasePath;
    var inProductionCanvas = false;
    if (!scope.fromSessionCommand &&
        section == NovelWorkspaceSection.storyboard &&
        (promptContext.contentKind == contentKindScreenplay ||
            promptContext.contentKind == contentKindCanvas)) {
      final subpage = container.read(productionSubpageProvider(scope.work));
      final stagingId = subpage?.stagingId;
      if (stagingId != null) {
        final scenes = await container.read(
          directorScenesProvider(scope.work).future,
        );
        final staging = (await scenes.list(stagingId: stagingId)).firstOrNull;
        // 打开的调度优先于底层画布选中的片段；失效时也不回退到被遮住的片段。
        return staging == null
            ? null
            : CurrentWorkspaceContext(
                section: section,
                title: staging.title.trim(),
                stagingId: staging.id,
                hint: 'Run stagings read',
              );
      }
      // 独立画布始终用画布布局。剧本会记住上次视图，仅在制作浮窗中读取它。
      inProductionCanvas =
          host.isDesktopProductionOverlay &&
          host.isMounted() &&
          subpage == null &&
          (promptContext.contentKind == contentKindCanvas ||
              container.read(productionViewProvider(scope.work)) ==
                  ProductionViewMode.canvas);
    }
    if (section == NovelWorkspaceSection.storyboard &&
        promptContext.contentKind == contentKindCanvas) {
      return CurrentWorkspaceContext(
        section: section,
        inProductionCanvas: inProductionCanvas,
        path: '/production/canvas',
        title: scope.novel.title.trim(),
      );
    }
    final itemId = scope.workspaceItemId?.trim();
    if (itemId == null || itemId.isEmpty) {
      return inProductionCanvas
          ? CurrentWorkspaceContext(section: section, inProductionCanvas: true)
          : null;
    }
    if (section == NovelWorkspaceSection.canvas) {
      final work = localWorkRef(scope.novel.id);
      final queries = await container.read(canvasQueriesProvider(work).future);
      final canvas = await queries.getCanvasById((
        work: work,
        canvasId: itemId,
      ));
      if (canvas == null) {
        return null;
      }
      final name = canvas.name.trim();
      return CurrentWorkspaceContext(
        section: section,
        path: '/canvas/$name',
        title: name,
      );
    }
    if (section == NovelWorkspaceSection.maps && databasePath != null) {
      // 地图工作台的 selection 是当前地图所属地点：顶层 world 或它的子地点。
      final work = localWorkRef(scope.novel.id);
      final queries = await container.read(mapQueriesProvider(work).future);
      final target = await queries.getLocationById((
        work: work,
        locationId: itemId,
      ));
      if (target == null) {
        return null;
      }
      var root = target;
      final visited = <String>{root.id};
      while (root.parentId != null) {
        final parent = await queries.getLocationById((
          work: work,
          locationId: root.parentId!,
        ));
        if (parent == null || !visited.add(parent.id)) {
          return null;
        }
        root = parent;
      }
      if (root.type != locationTypeWorld) {
        return null;
      }
      return CurrentWorkspaceContext(
        section: section,
        path: '/locations/$itemId',
        title: target.name.trim(),
      );
    }
    if (section == NovelWorkspaceSection.chapters) {
      final work = localWorkRef(scope.novel.id);
      final queries = await container.read(chapterQueriesProvider(work).future);
      final chapter = await queries.getChapterById((
        work: work,
        chapterId: itemId,
      ));
      if (chapter == null) {
        return null;
      }
      if (chapter.isVolume) {
        return CurrentWorkspaceContext(
          section: section,
          path: '/volumes/$itemId',
          title: chapter.title?.trim() ?? '',
        );
      }
    }
    // 剧本区：outline 的 itemId 是集 id；beats/script/scenes 分别是节拍/场次 id，
    // 需经实体反查所属集。选中的实体已删时返回 null；节拍或场次仍在、但所属集
    // 查不到时只保留资源路径，不附加季集归属。
    String? seasonId;
    String? episodeId;
    int? episodeNumber;
    String? episodeTitle;
    void fillFromEpisode(ScreenplayEpisodeRow episode) {
      episodeId = episode.id;
      episodeNumber = episode.episodeNumber;
      final trimmedEpisodeTitle = episode.title.trim();
      if (trimmedEpisodeTitle.isNotEmpty) {
        episodeTitle = trimmedEpisodeTitle;
      }
      if (promptContext.hasMultipleSeasons) {
        seasonId = episode.seasonId;
      }
    }

    if (databasePath != null) {
      final work = localWorkRef(scope.novel.id);
      late final queries = container.read(
        screenplayQueriesProvider(work).future,
      );
      switch (section) {
        // outline 按 /episodes/{id}/outline 寻址，itemId 即集 id。
        case NovelWorkspaceSection.screenplay_outline:
          final episode = await (await queries).getEpisode((
            work: work,
            episodeId: itemId,
          ));
          if (episode == null) {
            return null;
          }
          fillFromEpisode(episode);
        // script/scenes 按 /scenes/{scene_id} 寻址，经场反查所属集。
        case NovelWorkspaceSection.screenplay_script:
        case NovelWorkspaceSection.screenplay_scenes:
          final structure = await queries;
          final scenes = await container.read(
            screenplaySceneQueriesProvider(work).future,
          );
          final scene = await scenes.getScene((work: work, sceneId: itemId));
          if (scene == null) {
            return null;
          }
          final episode = await structure.getEpisode((
            work: work,
            episodeId: scene.episodeId,
          ));
          if (episode != null) {
            fillFromEpisode(episode);
          }
        default:
          break;
      }
    }
    final path = section.aiResourcePath(
      itemId: itemId,
      title: scope.workspaceTitle,
    );
    if (path == null || path.isEmpty) {
      return null;
    }
    return CurrentWorkspaceContext(
      section: section,
      path: path,
      inProductionCanvas: inProductionCanvas,
      title: scope.workspaceTitle?.trim() ?? '',
      seasonId: seasonId,
      episodeId: episodeId,
      episodeNumber: episodeNumber,
      episodeTitle: episodeTitle,
    );
  }

  String _buildAgentTextWithHandoff(
    String text,
    List<AiContextReference> refs,
    PendingChatHandoff? handoff,
  ) {
    final instruction =
        text.trim().isEmpty && handoff?.isSessionContinuation == true
        ? sessionContinuationInstruction
        : text.trim();
    final userText = promptBuilder
        .buildAgentTextWithReferences(instruction, refs)
        .trim();
    if (handoff == null) {
      return userText;
    }
    final handoffBody = handoff.content.trim();
    if (userText.isEmpty) {
      return handoffBody;
    }
    // 封面工作室等 handoff 会把同一段 prompt 同时填入 composer 与 pendingHandoff；
    // 引用标签/Read 提醒会使 userText 与 handoffBody 不完全相等，但正文已包含时不应再拼接。
    if (handoffBody.isEmpty ||
        userText == handoffBody ||
        userText.contains(handoffBody)) {
      return userText;
    }
    return '$userText\n\n$handoffBody';
  }

  String? _buildSlashCommandRemind(SubAgent? agent) {
    if (agent == null) {
      return null;
    }
    // Slash command 是 model-only 提示，不在聊天 UI 中渲染。发送失败撤回用户
    // 消息后该提示仍保留在会话中；其文案本身是弱偏好提示，残留无害。
    final id = escapeXmlAttribute(agent.id);
    final name = escapeXmlAttribute(agent.name);
    final description = escapeXmlAttribute(agent.description.trim());
    return "<system-remind type='slash_subagent_hint' "
        "subagent-id='$id' subagent-name='$name' "
        "description='$description'>"
        '用户输入的 slash command 只是偏好提示：优先考虑这个 SubAgent，'
        '但仍按普通消息处理，由主控根据任务匹配度决定是否 SpawnAgent。'
        '</system-remind>';
  }

  /// 只保留内容类引用（章节/人物/agent_rule/file/selection）。subagent / skill chip 不走
  /// 「请自行读取」提醒链路，改由 [_deliverSlashChipReminds] 单独处理。
  List<AiContextReference> _contentRefsOnly(List<AiContextReference> refs) {
    return refs
        .where(
          (ref) =>
              ref.kind != AiContextReferenceKind.subagent &&
              ref.kind != AiContextReferenceKind.skill,
        )
        .toList(growable: false);
  }

  /// 处理由 `/` 命令面板选中生成的 chip：
  /// - subagent chip → 软偏好提示（与手打 `/name` 同款）。
  /// - skill chip → 直接加载：把完整技能指令封入 `<agent_skill>` 块注入本轮。
  Future<void> _deliverSlashChipReminds(
    String? sessionId,
    List<AiContextReference> refs,
  ) async {
    for (final ref in refs) {
      switch (ref.kind) {
        case AiContextReferenceKind.subagent:
          final agent = availableSubAgents
              .where((item) => item.id == ref.itemId)
              .firstOrNull;
          final remind = _buildSlashCommandRemind(agent);
          if (remind != null) {
            _deliverSystemRemind(
              sessionId,
              remind,
              kind: 'slash_subagent_hint',
            );
          }
        case AiContextReferenceKind.skill:
          final skill = await container
              .read(installedAgentSkillsProvider.notifier)
              .readPackageById(ref.itemId, forExecution: true);
          final remind = _buildSlashSkillRemind(skill);
          if (remind != null) {
            _deliverSystemRemind(sessionId, remind, kind: 'slash_skill_load');
          }
        case AiContextReferenceKind.workspace:
        case AiContextReferenceKind.agent_rule:
        case AiContextReferenceKind.editing:
        case AiContextReferenceKind.file:
        case AiContextReferenceKind.selection:
          break;
      }
    }
  }

  /// 封装 chip 按安装 ID 加载的指令，与 AgentSkill 共用去重名称。
  String? _buildSlashSkillRemind(NovelAgentSkillModel? skill) {
    if (skill == null || !skill.isExecutable) {
      return null;
    }
    final blockName = skill.name;
    final escapedName = escapeXmlAttribute(blockName);
    final block = buildAgentSkillBlock(
      blockName,
      instructions: skill.prompt,
      skillRoot: skill.skillRoot,
      references: skill.references,
    );
    return "<system-remind type='slash_skill_load' skill-name='$escapedName'>"
        '用户通过 slash 命令主动加载了技能「$escapedName」，以下是其完整指令，'
        '请在本次请求中遵循执行。\n$block\n'
        '</system-remind>';
  }

  void _maybeGenerateSessionTitle(String? sessionId, String firstUserMessage) {
    final fallback = firstUserMessage.trim();
    if (fallback.isNotEmpty) {
      final title = fallback.characters.take(20).toString();
      container
          .read(aiChatSessionProvider(sessionId).notifier)
          .setSessionTitle(title);
    }
  }

  SubAgent? _matchSlashCommand(String input, List<SubAgent> availableAgents) {
    final normalized = input.trimLeft();
    if (!normalized.startsWith('/')) {
      return null;
    }
    final commandToken = normalized.split(RegExp(r'\s+')).first;
    for (final agent in availableAgents) {
      if (!agent.enabled || !isUserVisibleSubAgent(agent)) {
        continue;
      }
      final agentCommand = '/${agent.name.replaceAll(' ', '_')}';
      if (agentCommand == commandToken) {
        return agent;
      }
    }
    return null;
  }

  ChatTurnRunner _buildTurnRunner() {
    return ChatTurnRunner(
      container: container,
      novel: scope.novel,
      databasePath: scope.databasePath,
      aiPromptService: aiPromptService,
      promptContext: promptContext,
      onComposerWarning: (message) {
        if (host.isMounted()) {
          host.onComposerWarning?.call(message);
        }
      },
      takeQueuedMessage: (turnSessionId) => container
          .read(aiChatRuntimeProvider(turnSessionId).notifier)
          .takePendingNextTurnMessage(),
      onAgentContextCompacted: host.onContextCompacted,
      onAgentContextSettled: host.onContextSettled,

      nextActionEnvironment: nextActionEnvironment,
      supportsNextActionSuggestions: supportsNextActionSuggestions,
    );
  }
}
