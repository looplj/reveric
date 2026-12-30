// 职责: 暂停剪辑预览，将当前画面和时间线位置追加到 AI 聊天草稿。
// 关联文件:
//   lib/shared/widgets/editing/preview.dart
//   lib/shared/widgets/production/support.dart
//   lib/shared/services/editing/render_service.dart
//   lib/shared/services/production/playback_service.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/file-access.md
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../components/reveric_button.dart';
import '../../components/reveric_icon_button.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/novel_workspace.dart';
import '../../services/ai/chat_attachments.dart';
import '../../services/editing/render_service.dart';
import '../../services/editing/service.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../../theme/theme.dart';
import '../../utils/image_clipboard.dart';
import '../production/support.dart' show ProductionFrameChatScope;
import '../production/platform_adapter.dart' show AddVideoFrameToChat;
import 'controller.dart';
import 'support.dart';

final _log = AppLogger.forModule('EditingFrameChat');

class EditingFrameChat extends HookWidget {
  const EditingFrameChat({
    super.key,
    required this.controller,
    required this.renderer,
    required this.preparing,
    required this.capturePreview,
    this.onAddFrame,
    required this.compact,
  });

  final EditingController controller;
  final AddVideoFrameToChat? onAddFrame;
  final EditingRenderer renderer;
  final bool preparing;
  final bool compact;
  final Future<({ui.Image image, int frame})> Function()? capturePreview;

  @override
  Widget build(BuildContext context) {
    final add = context
        .dependOnInheritedWidgetOfExactType<ProductionFrameChatScope>()
        ?.onAdd;
    final session = controller.session;
    final document = controller.doc;
    final pending = useState<MediaCancellation?>(null);
    useEffect(
      () =>
          () => unawaited(pending.value?.cancel()),
      const [],
    );
    if (onAddFrame == null && (add == null || session.readOnly)) {
      return const SizedBox.shrink();
    }

    Future<void> attach() async {
      if (pending.value != null) {
        return;
      }
      final token = MediaCancellation();
      pending.value = token;
      try {
        var frame = controller.playhead.value.clamp(
          0,
          document.totalFrames - 1,
        );
        final Uint8List png;
        if (capturePreview case final capture?) {
          final snapshot = await capture();
          try {
            frame = snapshot.frame;
            png = await encodeImagePng(snapshot.image);
          } finally {
            snapshot.image.dispose();
          }
        } else {
          // 按点击时的工程生成高分辨率合成帧。
          png = await renderer.frameAt(document, frame, cancellation: token);
        }
        if (!context.mounted || token.cancelled) {
          return;
        }
        if (session.document != document) {
          editingSay(context, context.t(LocaleKeys.mediaAddFrameToChatFailed));
          return;
        }
        final caption = editingTimecode(frame, document.fps);
        final file = NamedChatFile.data(png, name: 'timeline_F$frame.png');
        if (onAddFrame case final send?) {
          await send(caption, file);
          return;
        }
        await add!(
          AiContextReference(
            kind: AiContextReferenceKind.editing,
            section: NovelWorkspaceSection.storyboard,
            itemId: session.editingId,
            label: session.title,
          ),
          caption,
          file,
        );
      } catch (error, stack) {
        if (!context.mounted || token.cancelled) {
          return;
        }
        _log.error('Attach frame failed', error: error, stackTrace: stack);
        final key = switch (error) {
          ChatAttachmentException() => error.messageKey,
          EditingSourceProblem() => LocaleKeys.editingSourceMissing,
          _ => LocaleKeys.mediaAddFrameToChatFailed,
        };
        editingSay(context, context.t(key));
      } finally {
        if (context.mounted) {
          pending.value = null;
        }
      }
    }

    final label = context.t(LocaleKeys.productionAddToChat);
    final onPressed =
        preparing || document.totalFrames == 0 || pending.value != null
        ? null
        : attach;
    return Padding(
      padding: EdgeInsets.only(
        right: compact ? RevericSpacing.xs : RevericSpacing.md,
      ),
      child: compact
          ? RevericIconButton(
              icon: RevericIcons.add_comment_outlined,
              tooltip: label,
              onPressed: onPressed,
            )
          : RevericButton.secondary(
              icon: RevericIcons.add_comment_outlined,
              label: label,
              size: RevericButtonSize.compact,
              loading: pending.value != null,
              onPressed: onPressed,
            ),
    );
  }
}
