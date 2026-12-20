// 职责: 预览区与走带条：为冻结工程准备连续预览并播放，修改后停在旧预览的最后一帧，暂停时显示播放头处的源素材画面。
// 关联文件:
//   lib/shared/widgets/editing/controller.dart
//   lib/shared/services/editing/render_service.dart
//   lib/shared/services/production/playback_service.dart
//   lib/shared/services/production/frame_capture.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:video_player/video_player.dart';
import '../../components/reveric_icon_button.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../providers/production_media.dart';
import '../../services/editing/render_service.dart';
import '../../logger/app_logger.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../../services/production/frame_capture.dart';
import '../../services/production/media_service.dart';
import '../../models/editing/document.dart';
import '../../models/production/media.dart';
import '../../theme/theme.dart';
import 'controller.dart';
import 'frame_chat.dart';
import 'support.dart';

final _log = AppLogger.forModule('EditingPreview');

class EditingPreview extends HookConsumerWidget {
  const EditingPreview({
    super.key,
    required this.controller,
    required this.renderer,
    this.touch = false,
  });
  final EditingController controller;
  final EditingRenderService renderer;
  final bool touch;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(playbackServiceProvider);
    final session = controller.session;
    final playhead = controller.playhead;
    final document = session.document!;
    final token = useRef<MediaCancellation?>(null);
    final output = useRef<EncodedMedia?>(null);
    final ready = useState(false);
    // 工程改动后停在旧预览的最后一帧，直到重新生成或时间线清空。
    final frozen = useState(false);
    final active = useValueListenable(player.active);
    final busy = useState(false);
    final progress = useState(0.0);
    final generation = useRef(0);
    final syncingPosition = useRef(false);
    final owner = useMemoized(() => Object().hashCode.toString());
    final still = _useStill(
      controller,
      renderer.runner,
      enabled: !ready.value || active != owner,
    );
    useEffect(() {
      generation.value++;
      busy.value = false;
      final keep =
          (ready.value || frozen.value) &&
          document.totalFrames > 0 &&
          player.active.value == owner;
      ready.value = false;
      frozen.value = keep;
      if (keep) {
        unawaited(player.player.pause());
        unawaited(token.value?.cancel());
        return null;
      }
      final old = output.value;
      output.value = null;
      unawaited(() async {
        await token.value?.cancel();
        await player.release(owner);
        await old?.dispose();
      }());
      return null;
    }, [document]);
    final readyPlayer = ready.value && active == owner ? player.player : null;
    useEffect(() {
      if (readyPlayer == null) {
        return null;
      }
      void updatePosition() {
        final position = readyPlayer.value.position;
        if (ready.value && player.active.value == owner) {
          syncingPosition.value = true;
          playhead.value = editingFrames(
            position.inMicroseconds,
          ).clamp(0, session.document!.totalFrames);
          syncingPosition.value = false;
        }
      }

      readyPlayer.addListener(updatePosition);
      return () => readyPlayer.removeListener(updatePosition);
    }, [readyPlayer]);
    useEffect(
      () => () {
        generation.value++;
        final pendingToken = token.value;
        final old = output.value;
        output.value = null;
        unawaited(() async {
          await pendingToken?.cancel();
          await player.release(owner);
          await old?.dispose();
        }());
      },
      [player, owner],
    );
    useOnListenableChange(playhead, () {
      if (!ready.value && frozen.value) {
        // 旧预览的画面跟不上新的播放头，改看源素材的帧。
        frozen.value = false;
      }
      if (ready.value &&
          player.active.value == owner &&
          !syncingPosition.value) {
        unawaited(
          editingRun(
            context,
            () => player.player.seekTo(
              Duration(microseconds: editingMicroseconds(playhead.value)),
            ),
          ),
        );
      }
    });
    Future<void> prepare() async {
      final run = ++generation.value;
      final cancellation = MediaCancellation();
      token.value = cancellation;
      busy.value = true;
      try {
        final result = await renderer.render(
          document,
          cancellation: cancellation,
          preview: true,
          progress: (stage, value) {
            if (context.mounted && generation.value == run) {
              progress.value = value;
            }
          },
        );
        if (!context.mounted || generation.value != run) {
          await result.dispose();
          return;
        }
        await player.release(owner);
        await output.value?.dispose();
        output.value = result;
        await player.open(owner: owner, path: result.file.path);
        if (!context.mounted || generation.value != run) {
          await player.release(owner);
          return;
        }
        if (player.active.value != owner) {
          return;
        }
        final openedPlayer = player.player;
        await openedPlayer.seekTo(
          Duration(microseconds: editingMicroseconds(playhead.value)),
        );
        if (!context.mounted ||
            generation.value != run ||
            player.active.value != owner) {
          return;
        }
        ready.value = true;
        frozen.value = false;
        await openedPlayer.play();
      } on MediaException catch (error) {
        if (error.reason != MediaFailure.cancelled) {
          rethrow;
        }
        // Export cancels the active preview encode. Resume only the same
        // outstanding preview request once the export has released the renderer.
        await renderer.whenIdle;
        if (context.mounted && generation.value == run) {
          await prepare();
        }
      } finally {
        if (context.mounted && generation.value == run) {
          busy.value = false;
        }
      }
    }

    Future<void> toggle() async {
      if (ready.value && player.active.value == owner) {
        await player.playOrPause();
      } else if (!busy.value && document.totalFrames > 0) {
        ready.value = false;
        if (playhead.value >= document.totalFrames) {
          playhead.value = 0;
        }
        await prepare();
      }
    }

    final latest = useRef(toggle)..value = toggle;
    useEffect(() {
      controller.togglePlay = () => editingRun(context, latest.value);
      return () => controller.togglePlay = null;
    }, [controller]);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final ratio = document.ratio.split(':').map(double.parse).toList();
    final showing = (ready.value || frozen.value) && active == owner;
    final empty = document.totalFrames == 0;
    Future<({ui.Image image, int frame})> capturePreview() async {
      if (readyPlayer!.value.isPlaying) {
        await readyPlayer.pause();
      }
      final before = playhead.value;
      final snapshot = await player.captureFrame(owner);
      // 播放头定期采样，暂停时让时间码与实际截到的画面对齐。期间手动拖动则保留新位置。
      final frame =
          (snapshot.timestamp.inMicroseconds *
                  editingFps /
                  Duration.microsecondsPerSecond)
              .round()
              .clamp(0, document.totalFrames - 1);
      if (context.mounted &&
          ready.value &&
          player.active.value == owner &&
          session.document == document &&
          !readyPlayer.value.isPlaying &&
          playhead.value == before) {
        syncingPosition.value = true;
        playhead.value = frame;
        syncingPosition.value = false;
      }
      return (image: snapshot.image, frame: frame);
    }

    final viewportBg = editingViewportColor(colors);
    final viewportFg = editingViewportForeground(colors);
    return Column(
      children: [
        Expanded(
          child: ColoredBox(
            color: colors.surfaceDim,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: touch ? RevericSpacing.sm : RevericSpacing.x2l,
                vertical: touch ? RevericSpacing.xs : RevericSpacing.lg,
              ),
              child: Center(
                child: AspectRatio(
                  aspectRatio: ratio[0] / ratio[1],
                  child: MouseRegion(
                    cursor: empty
                        ? SystemMouseCursors.basic
                        : SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: empty ? null : () => editingRun(context, toggle),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: viewportBg,
                          borderRadius: BorderRadius.circular(
                            RevericRadius.large,
                          ),
                          border: Border.all(
                            color: colors.isDark
                                ? colors.border
                                : colors.textPrimary.withValues(alpha: .14),
                          ),
                          boxShadow: revericCardShadows(colors),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(
                            RevericRadius.large,
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (showing)
                                VideoPlayer(player.player)
                              else if (still != null)
                                Image.memory(
                                  still,
                                  fit: BoxFit.contain,
                                  gaplessPlayback: true,
                                ),
                              if (empty)
                                Center(
                                  child: Padding(
                                    padding: EdgeInsets.all(
                                      touch
                                          ? RevericSpacing.xs
                                          : RevericSpacing.lg,
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (!touch) ...[
                                          Container(
                                            width: 40,
                                            height: 40,
                                            decoration: BoxDecoration(
                                              color: viewportFg.withValues(
                                                alpha: .08,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(
                                                    RevericRadius.xl,
                                                  ),
                                            ),
                                            child: Center(
                                              child: RevericIcon(
                                                RevericIcons.movie_outlined,
                                                size: 18,
                                                color: viewportFg.withValues(
                                                  alpha: .65,
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(
                                            height: RevericSpacing.md,
                                          ),
                                        ],
                                        Flexible(
                                          child: Text(
                                            context.t(
                                              LocaleKeys.editingDragHint,
                                            ),
                                            textAlign: TextAlign.center,
                                            maxLines: touch ? 2 : null,
                                            overflow: TextOverflow.ellipsis,
                                            style: typo.uiSmall.copyWith(
                                              color: viewportFg.withValues(
                                                alpha: .68,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              else if (readyPlayer == null &&
                                  (busy.value || showing || still == null))
                                ColoredBox(
                                  color: showing || still != null
                                      ? viewportBg.withValues(alpha: .64)
                                      : Colors.transparent,
                                  child: Center(
                                    child: Padding(
                                      padding: EdgeInsets.all(
                                        touch
                                            ? RevericSpacing.xs
                                            : RevericSpacing.lg,
                                      ),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (!touch && !busy.value) ...[
                                            Container(
                                              width: 40,
                                              height: 40,
                                              decoration: BoxDecoration(
                                                color: viewportFg.withValues(
                                                  alpha: .1,
                                                ),
                                                shape: BoxShape.circle,
                                                border: Border.all(
                                                  color: viewportFg.withValues(
                                                    alpha: .16,
                                                  ),
                                                ),
                                              ),
                                              child: Center(
                                                child: RevericIcon(
                                                  RevericIcons.play_arrow,
                                                  size: 16,
                                                  color: viewportFg.withValues(
                                                    alpha: .88,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(
                                              height: RevericSpacing.md,
                                            ),
                                          ],
                                          Flexible(
                                            child: Text(
                                              context.t(
                                                busy.value
                                                    ? LocaleKeys
                                                          .editingPreparing
                                                    : LocaleKeys
                                                          .editingPreviewStale,
                                                namedArgs: {
                                                  'percent':
                                                      '${(progress.value * 100).floor()}',
                                                },
                                              ),
                                              textAlign: TextAlign.center,
                                              maxLines: touch ? 2 : null,
                                              overflow: touch
                                                  ? TextOverflow.ellipsis
                                                  : null,
                                              style: typo.uiSmall.copyWith(
                                                color: viewportFg.withValues(
                                                  alpha: .82,
                                                ),
                                              ),
                                            ),
                                          ),
                                          if (busy.value) ...[
                                            const SizedBox(
                                              height: RevericSpacing.sm,
                                            ),
                                            SizedBox(
                                              width: 136,
                                              child: ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(
                                                      RevericRadius.capsule,
                                                    ),
                                                child: LinearProgressIndicator(
                                                  value: progress.value,
                                                  minHeight: 3,
                                                  backgroundColor: viewportFg
                                                      .withValues(alpha: .18),
                                                  valueColor:
                                                      AlwaysStoppedAnimation(
                                                        viewportFg,
                                                      ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) => _Transport(
            controller: controller,
            player: readyPlayer,
            touch: touch,
            frameChat: EditingFrameChat(
              controller: controller,
              renderer: renderer,
              preparing: busy.value,
              capturePreview: readyPlayer == null ? null : capturePreview,
              compact: constraints.maxWidth < 560,
            ),
            onToggle: () => editingRun(context, toggle),
          ),
        ),
      ],
    );
  }
}

/// 暂停时按播放头从主轨源素材抽一帧；不含叠加层和字幕，只保证拖动播放头时有画面可看。
Uint8List? _useStill(
  EditingController controller,
  FfmpegRunner runner, {
  required bool enabled,
}) {
  final still = useState<Uint8List?>(null);
  final frames = useMemoized(() => <String, Uint8List>{});
  final folder = useMemoized(
    () => Directory.systemTemp.createTemp('reveric_editing_still_'),
  );
  final pending = useRef<MediaCancellation?>(null);
  final timer = useRef<Timer?>(null);
  final serial = useRef(0);
  final live = useRef(true);
  final on = useRef(enabled)..value = enabled;
  final document = controller.session.document;

  void reportIo(String message, FileSystemException error, StackTrace stack) {
    _log.error(
      message,
      error: FileSystemException(error.message, null, error.osError),
      stackTrace: stack,
    );
  }

  Future<void> load(int ticket) async {
    bool isCurrent() => live.value && on.value && ticket == serial.value;
    final doc = controller.session.document;
    if (!isCurrent() || doc == null) {
      return;
    }
    final previous = pending.value;
    pending.value = null;
    await previous?.cancel();
    if (!isCurrent()) {
      return;
    }
    final frame = controller.playhead.value;
    final clip = doc.mainClips
        .where((c) => frame >= c.startFrame && frame < c.endFrame)
        .firstOrNull;
    final media = clip?.media;
    final path = clip == null || media == null || doc.mainTrack.hidden
        ? null
        : controller.sourceFile(media.source);
    if (clip == null || media == null || path == null) {
      still.value = null;
      return;
    }
    final image = media.source.mediaType == 'image';
    final at = image ? 0 : media.sourceUsAt(frame - clip.startFrame);
    final key = '$path@$at';
    final hit = frames.remove(key);
    if (hit != null) {
      frames[key] = hit;
      still.value = hit;
      return;
    }
    final token = MediaCancellation();
    pending.value = token;
    File? output;
    try {
      final Uint8List bytes;
      if (image) {
        bytes = await File(path).readAsBytes();
      } else {
        output = File('${(await folder).path}/$ticket.png');
        bytes = await captureMediaFrame(
          runner,
          path,
          output,
          token,
          timestampUs: at,
        );
      }
      if (!isCurrent()) {
        return;
      }
      frames[key] = bytes;
      if (frames.length > 32) {
        frames.remove(frames.keys.first);
      }
      still.value = bytes;
    } on MediaException catch (error) {
      if (error.reason != MediaFailure.cancelled) {
        _log.warning('still frame failed: $error');
      }
    } on FormatException catch (error) {
      // 源素材在该位置没有画面（例如超出实际时长）。
      _log.warning('still frame missing: $error');
      if (isCurrent()) {
        still.value = null;
      }
    } on FileSystemException catch (error, stack) {
      reportIo('still frame read failed', error, stack);
      if (isCurrent()) {
        still.value = null;
      }
    } finally {
      try {
        if (output != null && await output.exists()) {
          await output.delete();
        }
      } on FileSystemException catch (error, stack) {
        reportIo('still frame cleanup failed', error, stack);
      }
    }
  }

  void request() {
    timer.value?.cancel();
    final ticket = ++serial.value;
    timer.value = Timer(const Duration(milliseconds: 80), () {
      unawaited(load(ticket));
    });
  }

  useOnListenableChange(controller.playhead, () {
    if (on.value) {
      request();
    }
  });
  useEffect(() {
    if (enabled) {
      request();
    }
    return null;
  }, [enabled, document]);
  useEffect(
    () => () {
      live.value = false;
      timer.value?.cancel();
      unawaited(() async {
        await pending.value?.cancel();
        await (await folder).delete(recursive: true);
      }());
    },
    const [],
  );
  return still.value;
}

class _Transport extends StatelessWidget {
  const _Transport({
    required this.controller,
    required this.player,
    required this.frameChat,
    required this.onToggle,
    required this.touch,
  });
  final EditingController controller;
  final VideoPlayerController? player;
  final Widget frameChat;
  final VoidCallback onToggle;
  final bool touch;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final doc = controller.doc;
    return Container(
      height: touch ? RevericSizes.touchTargetSize : 44,
      padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.borderSubtle)),
      ),
      child: ValueListenableBuilder<int>(
        valueListenable: controller.playhead,
        builder: (context, frame, _) {
          final current = doc.mainClips
              .where((c) => frame >= c.startFrame && frame < c.endFrame)
              .firstOrNull;
          final clipLabel = doc.totalFrames == 0
              ? ''
              : current == null
              ? context.t(LocaleKeys.editingEnd)
              : editingClipLabel(controller, current);
          return Row(
            children: [
              Expanded(
                child: clipLabel.isEmpty
                    ? const SizedBox.shrink()
                    : Row(
                        children: [
                          if (current != null) ...[
                            RevericIcon(
                              RevericIcons.movie_outlined,
                              size: 13,
                              color: colors.textSubtle,
                            ),
                            const SizedBox(width: RevericSpacing.xs),
                          ],
                          Flexible(
                            child: Text(
                              clipLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: typo.uiSmall.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
              RevericIconButton(
                icon: RevericIcons.skip_back,
                tooltip: context.t(LocaleKeys.editingPreviousCut),
                onPressed: controller.previousCut,
              ),
              const SizedBox(width: RevericSpacing.xs),
              ListenableBuilder(
                listenable: player ?? controller.playhead,
                builder: (context, _) {
                  final on = player?.value.isPlaying ?? false;
                  return Tooltip(
                    message: context.t(
                      on ? LocaleKeys.commonPause : LocaleKeys.commonPlay,
                    ),
                    child: Material(
                      color: doc.totalFrames == 0
                          ? colors.accent.withValues(alpha: .35)
                          : colors.accent,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: doc.totalFrames == 0 ? null : onToggle,
                        child: SizedBox.square(
                          dimension: 32,
                          child: Center(
                            child: RevericIcon(
                              on ? RevericIcons.pause : RevericIcons.play_arrow,
                              size: 14,
                              color: colors.onAccent,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(width: RevericSpacing.xs),
              RevericIconButton(
                icon: RevericIcons.skip_forward,
                tooltip: context.t(LocaleKeys.editingNextCut),
                onPressed: controller.nextCut,
              ),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    frameChat,
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: editingTimecode(frame),
                                style: typo.mono.copyWith(
                                  fontSize: 12.5,
                                  color: colors.textPrimary,
                                  fontWeight: FontWeight.w600,
                                  height: 1.2,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              TextSpan(
                                text: ' / ${editingTimecode(doc.totalFrames)}',
                                style: typo.mono.copyWith(
                                  fontSize: 11,
                                  color: colors.textMuted,
                                  height: 1.2,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
