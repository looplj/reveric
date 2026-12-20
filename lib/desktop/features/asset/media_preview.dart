// 职责: 预览单个媒体资产，支持复制图片和当前视频帧，并管理播放生命周期。
// 关联文件:
//   lib/shared/providers/asset_resources.dart
//   lib/shared/widgets/production/playback_controls.dart
//   lib/shared/providers/production_media.dart
//   lib/shared/utils/image_clipboard.dart
//   lib/shared/components/dialog_feedback.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/file-access.md

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import '../../../shared/widgets/production/platform_adapter.dart'
    show AddVideoFrameToChat;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:super_clipboard/super_clipboard.dart' as clip;
import 'package:video_player/video_player.dart';
import '../../../shared/components/dialog_feedback.dart';
import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_context_menu.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/asset_resources.dart';
import '../../../shared/providers/production_media.dart';
import '../../../shared/services/ai/chat_attachments.dart';
import '../../../shared/services/production/library_service.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/utils/image_clipboard.dart';
import '../../../shared/widgets/production/asset_thumbnail.dart';
import '../../../shared/widgets/production/playback_controls.dart';

export '../../../shared/widgets/production/platform_adapter.dart'
    show AddVideoFrameToChat;

final _log = AppLogger.forModule('MediaPreview');
const _seekStep = Duration(seconds: 5);

enum _PreviewAction { copyImage, copyFrame, attachFrame }

class AssetPreviewDialog extends ConsumerWidget {
  const AssetPreviewDialog({
    super.key,
    required this.asset,
    this.work,
    this.autoplayVideo = false,
    this.clipboard,
    this.onAddFrameToChat,
  });

  final AssetRef asset;
  final WorkRef? work;
  final bool autoplayVideo;
  final clip.ClipboardWriter? clipboard;
  final AddVideoFrameToChat? onAddFrameToChat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preview = ref.watch(assetPreviewProvider((asset: asset, work: work)));
    return preview.when(
      data: (value) => MediaPreviewDialog.asset(
        key: ObjectKey(value.media.handle),
        preview: value,
        autoplay: autoplayVideo && value.asset.type == 'video',
        clipboard: clipboard,
        onAddFrameToChat: onAddFrameToChat,
      ),
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, _) => Dialog(
        child: RevericPlaceholder.error(
          title: context.t(LocaleKeys.mediaPreviewFailed),
          action: RevericButton.secondary(
            label: context.t(LocaleKeys.commonClose),
            onPressed: () => Navigator.pop(context),
          ),
        ),
      ),
    );
  }
}

class MediaPreviewDialog extends HookConsumerWidget {
  MediaPreviewDialog.asset({
    super.key,
    required AssetPreview preview,
    required this.autoplay,
    this.clipboard,
    this.onAddFrameToChat,
  }) : media = preview.media,
       path = preview.media.file.path,
       type = preview.asset.type,
       name = preview.asset.name,
       _pathResolver = null,
       temporary = false;

  const MediaPreviewDialog.file({
    super.key,
    required this.path,
    required this.type,
    required this.name,
    required MediaPathResolver this._pathResolver,
    this.autoplay = false,
    this.temporary = false,
    this.clipboard,
    this.onAddFrameToChat,
  }) : media = null;

  final AssetFile? media;
  final String path;
  final String type;
  final String name;
  final bool autoplay;

  /// 缺省写入系统剪贴板；测试可传入替身。
  final clip.ClipboardWriter? clipboard;
  final AddVideoFrameToChat? onAddFrameToChat;

  /// 应用自己生成的临时文件（如剪辑预览渲染），不在素材库内，直接按绝对路径打开。
  final bool temporary;

  /// 必选路径解析器，避免隐式耦合全局素材库，便于画廊沙箱与测试隔离。
  final MediaPathResolver? _pathResolver;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playback = ref.watch(playbackServiceProvider);
    final owner = useMemoized(() => UniqueKey().toString(), [
      playback,
      path,
      media?.handle,
    ]);
    final ready = useState(false);
    final failed = useState(false);
    final frameAction = useState<_PreviewAction?>(null);
    final activeOwner = useValueListenable(playback.active);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final file = useMemoized(
      () =>
          media?.file ??
          File(temporary ? path : _pathResolver!.resolvePath(path)),
      [media, path, temporary, _pathResolver],
    );
    useEffect(() {
      var active = true;
      final releaseFile = media?.handle.retain();
      if (type != 'image') {
        Future<void>(() async {
          if (!active) {
            return;
          }
          try {
            await playback.open(owner: owner, path: file.path, play: autoplay);
            if (active) {
              ready.value = true;
            }
          } catch (error, stack) {
            _log.error(
              'preview open failed type=$type',
              error: error,
              stackTrace: stack,
            );
            if (active) {
              failed.value = true;
            }
          }
        });
      }
      return () {
        active = false;
        unawaited(
          playback.release(owner).whenComplete(() => releaseFile?.call()),
        );
      };
    }, [type, file, media, playback, owner, autoplay]);
    final player = ready.value && activeOwner == owner ? playback.player : null;
    useOnAppLifecycleStateChange((previous, current) {
      if (current != AppLifecycleState.resumed && player != null) {
        unawaited(player.pause());
      }
    });
    final isImage = type == 'image';
    const double? storedAspect = null;
    final imageFile = useMemoized(
      () => !isImage
          ? null
          : media == null
          ? FileImage(file)
          : AssetFileImage(file, media!.resource),
      [file, media, isImage],
    );
    // Older images may lack stored dimensions; read the decoded size so the
    // stage still matches the picture instead of falling back to 16:9.
    final decodedSize = useState<Size?>(null);
    useEffect(() {
      if (imageFile == null || storedAspect != null) {
        return null;
      }
      final stream = imageFile.resolve(ImageConfiguration.empty);
      final listener = ImageStreamListener((info, _) {
        decodedSize.value = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        info.dispose();
      }, onError: (_, _) {});
      stream.addListener(listener);
      return () => stream.removeListener(listener);
    }, [imageFile, storedAspect]);
    final isVideo = type == 'video';
    final videoSize = player?.value.size;
    // Fit the stage to the media's own ratio so portrait clips are not
    // squeezed into a wide box with heavy letterboxing.
    final aspect =
        storedAspect ??
        _aspect(
          decodedSize.value?.width.round(),
          decodedSize.value?.height.round(),
        ) ??
        _aspect(videoSize?.width.round(), videoSize?.height.round()) ??
        16 / 9;
    final screen = MediaQuery.sizeOf(context);
    final maxWidth = math.min(
      RevericSizes.mediaPreviewMaxWidth,
      screen.width * 0.8,
    );
    final maxHeight = math.min(
      RevericSizes.mediaPreviewMaxHeight,
      screen.height * 0.6,
    );
    var mediaHeight = isImage || isVideo
        ? maxHeight
        : RevericSizes.mediaPreviewAudioHeight;
    var mediaWidth = isImage || isVideo
        ? mediaHeight * aspect
        : RevericSizes.dialogWidth;
    if (mediaWidth > maxWidth) {
      mediaWidth = maxWidth;
      mediaHeight = maxWidth / aspect;
    }
    final stageWidth = math.max(mediaWidth, RevericSizes.dialogWidth);
    final Widget stage = isImage
        ? Image(
            image: imageFile!,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => RevericPlaceholder.error(
              title: context.t(LocaleKeys.mediaPreviewFailed),
            ),
          )
        : failed.value
        ? RevericPlaceholder.error(
            title: context.t(LocaleKeys.mediaPreviewFailed),
          )
        : player == null
        ? const Center(child: CircularProgressIndicator())
        : isVideo
        ? GestureDetector(
            onTap: playback.playOrPause,
            child: VideoPlayer(player),
          )
        : Center(
            child: RevericIcon(
              RevericIcons.play_circle_outline,
              size: 64,
              color: colors.accent,
            ),
          );
    return Dialog(
      child: SizedBox(
        width: stageWidth + RevericSpacing.x2l * 2,
        child: DialogFeedback.intrinsic(
          builder: (context) {
            Future<void> export(_PreviewAction action) async {
              final frame = action != _PreviewAction.copyImage;
              final attach = action == _PreviewAction.attachFrame;
              if (frame &&
                  (player == null ||
                      frameAction.value != null ||
                      playback.active.value != owner)) {
                return;
              }
              if (frame) {
                frameAction.value = action;
              }
              try {
                if (frame) {
                  final capture = await playback.captureFrame(owner);
                  try {
                    if (!context.mounted ||
                        ModalRoute.isCurrentOf(context) != true ||
                        playback.active.value != owner) {
                      return;
                    }
                    if (attach) {
                      final png = await encodeImagePng(capture.image);
                      if (!context.mounted ||
                          ModalRoute.isCurrentOf(context) != true ||
                          playback.active.value != owner) {
                        return;
                      }
                      await onAddFrameToChat!(
                        _frameCaption(
                          context,
                          timestamp: capture.timestamp,
                          frameNumber: capture.frameNumber,
                        ),
                        NamedChatFile.data(
                          png,
                          name:
                              '${p.basenameWithoutExtension(name)}_frame_${capture.timestamp.inMilliseconds}.png',
                        ),
                      );
                      if (context.mounted &&
                          ModalRoute.isCurrentOf(context) == true) {
                        Navigator.pop(context);
                      }
                      return;
                    }
                    await copyDecodedImageToClipboard(
                      capture.image,
                      name: name,
                      clipboard: clipboard,
                    );
                  } finally {
                    capture.image.dispose();
                  }
                } else {
                  final releaseFile = media?.handle.retain();
                  try {
                    await copyImageToClipboard(
                      file,
                      name: name,
                      clipboard: clipboard,
                    );
                  } finally {
                    await releaseFile?.call();
                  }
                }
                if (!context.mounted) {
                  return;
                }
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: DialogToast(
                      variant: DialogToastVariant.success,
                      child: Text(context.t(LocaleKeys.commonCopied)),
                    ),
                  ),
                );
              } catch (error, stackTrace) {
                _log.error(
                  '${action.name} failed',
                  error: error,
                  stackTrace: stackTrace,
                );
                if (!context.mounted) {
                  return;
                }
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: DialogToast(
                      variant: DialogToastVariant.error,
                      child: Text(
                        context.t(
                          error is ChatAttachmentException
                              ? error.messageKey
                              : attach
                              ? LocaleKeys.mediaAddFrameToChatFailed
                              : LocaleKeys.commonCopyFailed,
                        ),
                      ),
                    ),
                  ),
                );
              } finally {
                if (frame && context.mounted) {
                  frameAction.value = null;
                }
              }
            }

            void openCopyMenu(Offset position) {
              unawaited(
                showRevericContextMenu(
                  context: context,
                  position: position,
                  entries: [
                    RevericMenuItem(
                      icon: RevericIcons.copy,
                      label: context.t(LocaleKeys.commonCopy),
                      onTap: () => unawaited(export(_PreviewAction.copyImage)),
                    ),
                  ],
                ),
              );
            }

            Future<void> controlVideo([Duration? offset]) async {
              if (player == null ||
                  failed.value ||
                  playback.active.value != owner) {
                return;
              }
              final value = player.value;
              if (value.hasError) {
                return;
              }
              try {
                if (offset == null) {
                  await playback.playOrPause();
                } else if (value.duration > Duration.zero) {
                  final position = value.isCompleted
                      ? value.duration
                      : value.position;
                  final target = position + offset;
                  await player.seekTo(
                    target.isNegative
                        ? Duration.zero
                        : target > value.duration
                        ? value.duration
                        : target,
                  );
                }
              } catch (error, stackTrace) {
                _log.error(
                  'video shortcut failed',
                  error: error,
                  stackTrace: stackTrace,
                );
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: DialogToast(
                        variant: DialogToastVariant.error,
                        child: Text(context.t(LocaleKeys.mediaPreviewFailed)),
                      ),
                    ),
                  );
                }
              }
            }

            final canExportFrame =
                player != null && !failed.value && frameAction.value == null;
            final content = Padding(
              padding: const EdgeInsets.fromLTRB(
                RevericSpacing.x2l,
                RevericSpacing.lg,
                RevericSpacing.x2l,
                RevericSpacing.x2l,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          style: typo.uiSemibold,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: RevericSpacing.sm),
                      if (isVideo) ...[
                        RevericButton.secondary(
                          icon: RevericIcons.copy,
                          label: context.t(LocaleKeys.mediaCopyCurrentFrame),
                          size: RevericButtonSize.compact,
                          loading:
                              frameAction.value == _PreviewAction.copyFrame,
                          onPressed: canExportFrame
                              ? () =>
                                    unawaited(export(_PreviewAction.copyFrame))
                              : null,
                        ),
                        const SizedBox(width: RevericSpacing.sm),
                        if (onAddFrameToChat != null) ...[
                          RevericButton.primary(
                            icon: RevericIcons.add_comment_outlined,
                            label: context.t(LocaleKeys.productionAddToChat),
                            size: RevericButtonSize.compact,
                            loading:
                                frameAction.value == _PreviewAction.attachFrame,
                            onPressed: canExportFrame
                                ? () => unawaited(
                                    export(_PreviewAction.attachFrame),
                                  )
                                : null,
                          ),
                          const SizedBox(width: RevericSpacing.sm),
                        ],
                      ],
                      RevericIconButton(
                        icon: RevericIcons.close,
                        tooltip: context.t(LocaleKeys.commonClose),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: RevericSpacing.md),
                  GestureDetector(
                    onSecondaryTapDown: isImage
                        ? (details) => openCopyMenu(details.globalPosition)
                        : null,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(RevericRadius.x2l),
                      child: ColoredBox(
                        color: colors.surfaceDim,
                        child: SizedBox(
                          height: mediaHeight,
                          child: Center(
                            child: SizedBox(
                              width: mediaWidth,
                              height: mediaHeight,
                              child: stage,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (player != null && !failed.value) ...[
                    const SizedBox(height: RevericSpacing.sm),
                    PlaybackControls(player: player),
                    if (isVideo)
                      Text(
                        context.t(
                          LocaleKeys.mediaVideoShortcuts,
                          namedArgs: {'seconds': '${_seekStep.inSeconds}'},
                        ),
                        style: typo.uiTiny.copyWith(color: colors.textMuted),
                        textAlign: TextAlign.center,
                      ),
                  ],
                ],
              ),
            );
            if (!isVideo) {
              return content;
            }
            return CallbackShortcuts(
              bindings: {
                const SingleActivator(
                  LogicalKeyboardKey.space,
                  includeRepeats: false,
                ): controlVideo,
                const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                    unawaited(controlVideo(-_seekStep)),
                const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                    unawaited(controlVideo(_seekStep)),
              },
              child: Focus(autofocus: true, child: content),
            );
          },
        ),
      ),
    );
  }
}

double? _aspect(int? width, int? height) =>
    width != null && height != null && width > 0 && height > 0
    ? width / height
    : null;

String _frameCaption(
  BuildContext context, {
  required Duration timestamp,
  required int? frameNumber,
}) {
  final time =
      '${timestamp.inMinutes.toString().padLeft(2, '0')}:'
      '${(timestamp.inSeconds % 60).toString().padLeft(2, '0')}.'
      '${(timestamp.inMilliseconds % 1000).toString().padLeft(3, '0')}';
  return context.t(
    frameNumber == null
        ? LocaleKeys.mediaFrameCaptionWithoutNumber
        : LocaleKeys.mediaFrameCaption,
    namedArgs: {
      'time': time,
      if (frameNumber != null) 'number': '$frameNumber',
    },
  );
}
