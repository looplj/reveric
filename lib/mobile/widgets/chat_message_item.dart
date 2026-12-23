// 职责: 将移动聊天的一条订阅消息接到共享消息视图和本机媒体、诊断入口。
// 关联文件:
//   lib/mobile/pages/novel_chat_page.dart
//   lib/shared/widgets/ai/chat/chat_message_view.dart
//   lib/shared/widgets/ai/chat/ui_message.dart
//   lib/mobile/widgets/chat_workspace.dart

import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/database/app_database.dart' show Novel;
import '../../shared/models/ai_session_mode.dart';
import '../../shared/models/work_ref.dart';
import '../../shared/providers/workspace_capabilities.dart';
import '../../shared/widgets/a2ui/chat_surface.dart'
    show ChatOpenCanvasCallback;
import '../../shared/widgets/ai/chat/chat_message_view.dart';
import '../../shared/widgets/ai/chat/feedback_dialog.dart';
import '../../shared/widgets/ai/chat/ui_message.dart';
import '../pages/ai_providers_settings_page.dart';
import 'chat_image_actions.dart';
import 'chat_workspace.dart';
import 'production_media_preview.dart';

typedef MobileChatMessageActions = ({
  ValueChanged<String> onFork,
  Future<void> Function(String, AiSessionMode) onOpenSessionReference,
  ChatOpenCanvasCallback onOpenCanvas,
  Future<void> Function(String messageId) onRollbackTurn,
});

/// 移动端单条消息订阅边界：仅 watch 自身下标对应的 [UIMessage]（末条再 watch
/// 瞬态压缩/等待/重试状态），流式输出时历史消息零重建。
class MobileChatMessageItem extends ConsumerWidget {
  const MobileChatMessageItem({
    super.key,
    required this.uiMessagesKey,
    required this.index,
    required this.target,
    required this.novel,
    required this.actions,
  });

  final ChatUiMessagesKey uiMessagesKey;
  final int index;
  final SessionRef target;
  final Novel novel;
  final MobileChatMessageActions actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final novelId = target.work.workId;
    final msg = ref.watch(
      chatUiMessagesProvider(
        uiMessagesKey,
      ).select((list) => index < list.length ? list[index] : null),
    );
    if (msg == null) {
      return const SizedBox.shrink();
    }
    final isLast = ref.watch(
      chatUiMessagesProvider(
        uiMessagesKey,
      ).select((list) => index == list.length - 1),
    );
    final trailing = isLast
        ? ref.watch(
            uiMessagesKey.session.select(
              (session) => (
                isCompacting: session?.isCompactingContext ?? false,
                isWaitingForResponse: session?.isWaitingForResponse ?? false,
                retryProgress: session?.retryProgress ?? '',
              ),
            ),
          )
        : const (
            isCompacting: false,
            isWaitingForResponse: false,
            retryProgress: '',
          );

    final canEdit = ref
        .watch(shelfCapabilitiesProvider(target.work.source))
        .canEdit;
    return ChatMessageView(
      key: ValueKey(msg.id),
      message: msg,
      activeSessionId: target.sessionId,
      target: target,
      onConfigureImageModel: canEdit
          ? () => openMobileAiProvidersSettingsPage(context)
          : null,
      onSetAsAvatar: !canEdit
          ? null
          : (assetId, characterId) => setGeneratedImageAsAvatar(
              context,
              ref,
              novelId: novelId,
              assetId: assetId,
              characterId: characterId,
            ),
      onAddPhoto: !canEdit
          ? null
          : (assetId, {characterId, itemId}) => addGeneratedImageAsPhoto(
              context,
              ref,
              novelId: novelId,
              assetId: assetId,
              characterId: characterId,
              itemId: itemId,
            ),
      onOpenSessionReference: actions.onOpenSessionReference,
      onOpenResource: !canEdit
          ? null
          : (request) {
              if (request.work == target.work) {
                unawaited(
                  openChatWorkspaceResource(
                    context,
                    ref,
                    target.work,
                    novel,
                    request,
                  ),
                );
              }
            },
      onOpenCanvas: canEdit ? actions.onOpenCanvas : null,
      onOpenMedia: (assetId) => unawaited(
        Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => MobileAssetPreviewPage(
              asset: (source: target.work.source, assetId: assetId),
              work: target.work,
            ),
          ),
        ),
      ),
      novelId: novelId,
      isCompactingContext: trailing.isCompacting,
      isWaitingForResponse: trailing.isWaitingForResponse,
      retryProgress: trailing.retryProgress,
      // 事件回调按需 read 全量会话态，不在 build 期订阅。
      onFeedback: () async {
        final session = ref.read(uiMessagesKey.session);
        if (session != null) {
          await showAiChatFeedbackDialog(
            context: context,
            ref: ref,
            sessionState: session,
            work: target.work,
          );
        }
      },
      onFork: () => actions.onFork(msg.sourceIds.last),
      onRollbackTurn: (id) async {
        await actions.onRollbackTurn(id);
        return null;
      },
    );
  }
}
