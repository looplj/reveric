// 职责: 按消息原顺序展示文字与所属来源的附件，并在移动弹层或桌面弹窗中预览文本、图片和音频。
// 关联文件:
//   lib/shared/models/ai_message_block.dart
//   lib/shared/providers/session_media.dart
//   lib/shared/widgets/ai/chat/chat_message_view.dart
//   lib/shared/widgets/ai/chat/published_chat_image.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
import 'package:material_ui/material_ui.dart';
import '../../production/playback_controls.dart';

import '../../../localization/app_localization.dart';
import '../../../localization/locale_keys.dart';
import '../../../logger/app_logger.dart';
import '../../../models/ai_message_block.dart';
import '../../../providers/session_media.dart';
import '../../../theme/theme.dart';
import '../../../../mobile/widgets/sheet.dart';
import '../../../components/reveric_icon_button.dart';
import '../../../utils/platform.dart';
import 'chat_message_parts.dart';

final _log = AppLogger.forModule('ChatAttachment');

class ChatAttachmentBody extends StatelessWidget {
  const ChatAttachmentBody({
    super.key,
    required this.blocks,
    required this.media,
    this.readOnly = false,
  });
  final List<AiMessageBlock> blocks;
  final bool readOnly;

  final SessionMedia? media;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Text.rich(
      TextSpan(
        style: typo.ui.copyWith(color: colors.textPrimary),
        children: [
          for (final block in blocks)
            if (block is AiTextBlock)
              TextSpan(text: parseUserMessagePresentation(block.text).text)
            else if (block is AiAttachmentBlock)
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Tooltip(
                  message: block.name,
                  child: InkWell(
                    onTap: () => _preview(context, block),
                    child: Padding(
                      padding: const EdgeInsets.all(RevericSpacing.xxs),
                      child: block.isImage
                          ? Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(
                                    RevericRadius.small,
                                  ),
                                  child: _thumbnail(
                                    block,
                                    unavailable: Text(
                                      context.t(
                                        LocaleKeys.aiAttachmentUnavailable,
                                      ),
                                      style: typo.uiSmall.copyWith(
                                        color: colors.textMuted,
                                      ),
                                    ),
                                  ),
                                ),
                                if (block.imageNumber != null)
                                  Text(
                                    context.t(
                                      LocaleKeys.aiImageAttachmentLabel,
                                      namedArgs: {
                                        'number': '${block.imageNumber}',
                                      },
                                    ),
                                    style: typo.uiTiny.copyWith(
                                      color: colors.textMuted,
                                    ),
                                  ),
                              ],
                            )
                          : Text(
                              '[${block.name}]',
                              style: typo.ui.copyWith(color: colors.accent),
                            ),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }

  Widget _thumbnail(AiAttachmentBlock block, {required Widget unavailable}) {
    final image = media?.thumbnail(block, published: readOnly);
    if (image == null) {
      return unavailable;
    }
    return Image(
      image: image,
      width: 96,
      height: 72,
      fit: BoxFit.cover,
      semanticLabel: block.name,
      errorBuilder: (_, _, _) => unavailable,
    );
  }

  Future<void> _preview(BuildContext context, AiAttachmentBlock block) async {
    final mobile = isMobilePlatform(Theme.of(context).platform);
    final theme = RevericTheme.of(context);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    try {
      final reader = media;
      if (reader == null) {
        throw StateError('workspace.source_unavailable');
      }
      if (block.isAudio) {
        final player = await reader.audio(block);
        try {
          await player.initialize();
          if (context.mounted) {
            if (mobile) {
              await showMobileSheet<void>(
                context: context,
                wide: true,
                builder: (sheetContext) => RevericTheme(
                  data: theme,
                  child: MobileSheetScaffold(
                    header: MobileSheetHeader(
                      title: block.name,
                      closeButton: RevericIconButton(
                        icon: RevericIcons.close,
                        tooltip: sheetContext.t(LocaleKeys.commonClose),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(RevericSpacing.lg),
                      child: SingleChildScrollView(
                        child: PlaybackControls(player: player),
                      ),
                    ),
                  ),
                ),
              );
            } else {
              await showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text(
                    block.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  content: SizedBox(
                    width: 480,
                    child: PlaybackControls(player: player),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(context.t(LocaleKeys.commonClose)),
                    ),
                  ],
                ),
              );
            }
          }
        } finally {
          await player.dispose();
        }
        return;
      }
      final image = block.isImage
          ? await reader.image(block, published: readOnly)
          : null;
      final textPreview = block.isImage ? null : await reader.text(block);
      if (!context.mounted) {
        return;
      }
      if (mobile && textPreview != null) {
        await showMobileSheet<void>(
          context: context,
          wide: true,
          builder: (sheetContext) {
            return RevericTheme(
              data: theme,
              child: MobileSheetScaffold(
                header: MobileSheetHeader(
                  title: block.name,
                  closeButton: RevericIconButton(
                    icon: RevericIcons.close,
                    tooltip: sheetContext.t(LocaleKeys.commonClose),
                    onPressed: () => Navigator.of(sheetContext).pop(),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(RevericSpacing.lg),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (textPreview.truncated)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: RevericSpacing.sm,
                          ),
                          child: Text(
                            sheetContext.t(
                              LocaleKeys.aiAttachmentPreviewTruncated,
                            ),
                            style: typo.uiSmall.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      Flexible(
                        child: SingleChildScrollView(
                          child: SelectableText(textPreview.text),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(block.name),
          content: SizedBox(
            width: 640,
            height: 480,
            child: image != null
                ? InteractiveViewer(
                    child: Image(
                      image: image,
                      fit: BoxFit.contain,
                      errorBuilder: (context, _, _) => Center(
                        child: Text(
                          context.t(LocaleKeys.aiAttachmentUnavailable),
                        ),
                      ),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (textPreview!.truncated)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: RevericSpacing.sm,
                          ),
                          child: Text(
                            context.t(LocaleKeys.aiAttachmentPreviewTruncated),
                            style: typo.uiSmall.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      Expanded(
                        child: SingleChildScrollView(
                          child: SelectableText(textPreview.text),
                        ),
                      ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.t(LocaleKeys.commonClose)),
            ),
          ],
        ),
      );
    } catch (error, stack) {
      _log.error(
        'chat attachment preview failed id=${block.id}',
        error: error,
        stackTrace: stack,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.t(LocaleKeys.aiAttachmentUnavailable)),
          ),
        );
      }
    }
  }
}
