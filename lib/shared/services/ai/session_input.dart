// 职责: 在提交会话输入前冻结草稿、模型选择和交接信息，附件只保留内存字节。
// 关联文件:
//   lib/shared/services/ai/chat_attachments.dart
//   lib/shared/services/ai/chat_session_controller.dart
//   lib/shared/models/queued_chat_message.dart
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../../models/novel_workspace.dart';
import '../../models/queued_chat_message.dart';
import 'chat_attachments.dart';
import '../../models/ai_message_block.dart';
import '../../providers/ai_providers.dart' show AiChatSessionState;

export '../../models/queued_chat_message.dart' show PendingChatModelSelection;

/// 描述输入是否被接收，模型或工具的执行结果由 ChatTurnOutcome 表达。
sealed class SubmitOutcome {
  const SubmitOutcome();
}

/// 用户消息已进入执行链，turnId 对应会话中的用户消息 ID。
final class SubmitStarted extends SubmitOutcome {
  const SubmitStarted(this.turnId, {required this.sessionId});

  final String sessionId;

  final String turnId;
}

/// 单槽队列已接收输入，inputId 在后续接力发送中保持不变。
final class SubmitQueued extends SubmitOutcome {
  const SubmitQueued(this.inputId);

  final String inputId;
}

final class SubmitQueueFull extends SubmitOutcome {
  const SubmitQueueFull();
}

final class SubmitRejected extends SubmitOutcome {
  const SubmitRejected(this.code, {this.sessionId});

  final String code;

  /// 创建后模型或附件准备失败，面板重试仍使用已创建的会话。
  final String? sessionId;
}

extension SessionModelBinding on AiChatSessionState {
  PendingChatModelSelection? get boundModel {
    final id = providerId;
    final name = model;
    return id == null || name == null
        ? null
        : PendingChatModelSelection(
            providerId: id,
            model: name,
            reasoningEffort: reasoningEffort,
          );
  }
}

extension ChatModelComparison on PendingChatModelSelection {
  bool hasSameModelAs(AiChatSessionState session) =>
      providerId == session.providerId && model == session.model;
}

/// 队列的只读投影，不暴露 Agent 的消息块、内部回调或平台文件。
final class SessionQueuedInput {
  SessionQueuedInput.fromMessage(QueuedChatMessage message)
    : inputId = message.inputId,
      originId = message.originId,
      model = message.modelSelection,
      text = message.text,
      blocks = List.unmodifiable(message.blocks),
      sendOnNextTurn = message.sendOnNextTurn;

  final String inputId;
  final String originId;
  final PendingChatModelSelection? model;
  final String text;
  final List<AiMessageBlock> blocks;
  final bool sendOnNextTurn;
}

typedef ChatPanelWorkspace = ({
  NovelWorkspaceSection? section,
  String? chapterId,
  String? chapterTitle,
  String? seasonId,
  String? episodeId,
  bool hasMultipleSeasons,
  bool embedded,
});

const ChatPanelWorkspace emptyChatWorkspace = (
  section: null,
  chapterId: null,
  chapterTitle: null,
  seasonId: null,
  episodeId: null,
  hasMultipleSeasons: false,
  embedded: false,
);

final class SessionInput {
  SessionInput._({
    required this.commandId,
    required this.originId,
    required this.draft,
    required this.workspace,
    required this.references,
    required this.handoff,
    required this.model,
  });

  final String commandId;
  final String originId;
  final ChatDraft draft;
  final ChatPanelWorkspace workspace;
  final List<AiContextReference> references;
  final PendingChatHandoff? handoff;
  final PendingChatModelSelection? model;

  /// 附件在草稿中按 token 定位。handoff 中的文件尚未插入草稿时也要保留。
  static Future<SessionInput> freeze({
    String? commandId,
    required String originId,
    required ChatDraft draft,
    ChatPanelWorkspace workspace = emptyChatWorkspace,
    List<AiContextReference> references = const [],
    PendingChatHandoff? handoff,
    PendingChatModelSelection? model,
  }) async {
    if (originId.isEmpty) {
      throw ArgumentError.value(originId, 'originId');
    }
    final refs = List<AiContextReference>.unmodifiable({
      ...?handoff?.references,
      ...references,
    });
    final frozenHandoff = handoff == null
        ? null
        : PendingChatHandoff(
            label: handoff.label,
            content: handoff.content,
            autoSend: handoff.autoSend,
            references: List.unmodifiable(handoff.references),
            initialText: handoff.initialText,
            sourceSessionId: handoff.sourceSessionId,
            sourceMode: handoff.sourceMode,
            providerId: handoff.providerId,
            model: handoff.model,
            reasoningEffort: handoff.reasoningEffort,
          );
    final attachments = Map.of(draft.attachments);
    final prefix = StringBuffer();
    var nextToken = 0xe000;
    for (final file in handoff?.files ?? const []) {
      if (attachments.values.any((a) => identical(a.file, file))) {
        continue;
      }
      while (nextToken <= 0xf8ff &&
          (draft.text.contains(String.fromCharCode(nextToken)) ||
              attachments.containsKey(String.fromCharCode(nextToken)))) {
        nextToken++;
      }
      if (nextToken > 0xf8ff) {
        throw const ChatAttachmentException(
          ChatAttachmentFailure.too_many_attachments,
        );
      }
      final token = String.fromCharCode(nextToken++);
      prefix.write(token);
      attachments[token] = ChatDraftAttachment(file);
    }
    if (attachments.values.where((item) => item.isAudio).length >
        chatAudioMaxCount) {
      throw const ChatAttachmentException(ChatAttachmentFailure.too_many_audio);
    }
    final frozen = <String, ChatDraftAttachment>{};
    for (final entry in attachments.entries) {
      final attachment = entry.value;
      final bytes = await attachment.readBytes();
      frozen[entry.key] = ChatDraftAttachment(
        NamedChatFile.data(
          Uint8List.fromList(bytes).asUnmodifiableView(),
          name: attachment.name,
        ),
        imageNumber: attachment.imageNumber,
      );
    }
    return SessionInput._(
      commandId: commandId ?? const Uuid().v4(),
      originId: originId,
      workspace: workspace,
      draft: ChatDraft('$prefix${draft.text}', frozen),
      references: refs,
      handoff: frozenHandoff,
      model: model,
    );
  }
}
