// 职责: 预览区与走带条：实时显示时间线合成帧，提供播放控制和当前帧截图。
// 关联文件:
//   lib/shared/widgets/editing/controller.dart
//   lib/shared/services/editing/render_service.dart
//   lib/shared/widgets/editing/playback.dart
//   lib/shared/services/compose/library.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../components/reveric_icon_button.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../providers/production_media.dart';
import '../../services/compose/library.dart';
import '../../services/editing/compose_sources.dart';
import '../../services/editing/render_service.dart';
import '../../logger/app_logger.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../production/platform_adapter.dart' show AddVideoFrameToChat;
import '../../theme/theme.dart';
import 'controller.dart';
import 'frame_chat.dart';
import 'playback.dart';
import 'support.dart';

final _log = AppLogger.forModule('EditingPreview');

class EditingPreview extends HookConsumerWidget {
  const EditingPreview({
    super.key,
    required this.controller,
    required this.renderer,
    this.touch = false,
    this.autoplay = false,
    this.onAddFrame,
  });
  final EditingController controller;
  final EditingRenderer renderer;
  final bool touch;
  final bool autoplay;
  final AddVideoFrameToChat? onAddFrame;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(playbackServiceProvider);
    final session = controller.session;
    final playhead = controller.playhead;
    final document = session.document!;
    final publications = useMemoized(() {
      final ids = {
        for (final (ref, _) in document.scripts)
          if (ref.revision == null) ref.composeId,
      };
      if (ids.isEmpty) {
        return null;
      }
      return ComposeLibrary.publicationsFor(
        session.projects.work.workId,
      ).where(ids.contains).map((_) => Object());
    }, [document, session.projects]);
    final publication = useStream(publications).data;
    final resolution = useValueListenable(controller.previewResolution);
    final live = useMemoized(
      () => EditingPlayback(document, renderer, player, playhead, resolution),
      [document, renderer, player, playhead, publication, resolution],
    );
    useEffect(() {
      void toggle() => unawaited(live.toggle());
      controller.togglePlay = toggle;
      return () {
        if (identical(controller.togglePlay, toggle)) {
          controller.togglePlay = null;
        }
        live.dispose();
      };
    }, [controller, live]);
    useEffect(() {
      if (autoplay) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) {
            controller.togglePlay?.call();
          }
        });
      }
      return null;
    }, [controller, autoplay]);
    useListenable(live);
    final lifecycle = useAppLifecycleState();
    final visible = TickerMode.valuesOf(context).enabled;
    useEffect(() {
      if (!visible ||
          lifecycle == AppLifecycleState.paused ||
          lifecycle == AppLifecycleState.hidden) {
        scheduleMicrotask(live.pause);
      }
      return null;
    }, [live, lifecycle, visible]);
    final still = _useStill(
      publication,
      controller,
      renderer,
      live,
      enabled: !live.active && visible,
    );
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final ratio = document.ratio.split(':').map(double.parse).toList();
    final empty = document.totalFrames == 0;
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
                      onTap: empty ? null : live.toggle,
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
                              ValueListenableBuilder<EditingPicture?>(
                                valueListenable: live.picture,
                                builder: (_, frame, _) => frame != null
                                    ? RawImage(
                                        image: frame.image,
                                        fit: BoxFit.contain,
                                      )
                                    : still != null
                                    ? Image.memory(
                                        still,
                                        fit: BoxFit.contain,
                                        gaplessPlayback: true,
                                      )
                                    : const SizedBox.shrink(),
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
                              else if (live.preparing ||
                                  live.failed ||
                                  (!live.active && still == null))
                                Center(
                                  child: Text(
                                    context.t(
                                      live.failed
                                          ? LocaleKeys.editingRenderFailed
                                          : live.preparing
                                          ? LocaleKeys.editingPreparing
                                          : LocaleKeys.editingPreviewStale,
                                    ),
                                    textAlign: TextAlign.center,
                                    style: typo.uiSmall.copyWith(
                                      color: viewportFg,
                                      backgroundColor: viewportBg.withValues(
                                        alpha: .7,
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
            playing: live.playing || live.preparing,
            touch: touch,
            frameChat: EditingFrameChat(
              controller: controller,
              renderer: renderer,
              preparing: live.preparing,
              onAddFrame: onAddFrame,
              capturePreview: live.active ? live.capture : null,
              compact: constraints.maxWidth < 560,
            ),
            onToggle: live.toggle,
          ),
        ),
      ],
    );
  }
}

/// 只提交停止拖动后的最新请求，旧任务即使晚返回也不能覆盖新帧。
Uint8List? _useStill(
  Object? publication,
  EditingController controller,
  EditingRenderer renderer,
  EditingPlayback live, {
  required bool enabled,
}) {
  final doc = controller.doc;
  final bytes = useState<Uint8List?>(null);
  useEffect(
    () {
      if (!enabled || doc.totalFrames == 0) {
        return null;
      }
      // 缓存只在工程、素材版本和脚本快照都未变时复用。
      final cache = <int, Uint8List>{};
      Timer? timer;
      MediaCancellation? pending;
      void cancel() {
        timer?.cancel();
        unawaited(pending?.cancel());
      }

      void schedule() {
        cancel();
        timer = Timer(const Duration(milliseconds: 80), () async {
          final token = pending = MediaCancellation();
          final frame = controller.playhead.value.clamp(0, doc.totalFrames - 1);
          final hit = cache.remove(frame);
          if (hit != null) {
            cache[frame] = hit;
            bytes.value = hit;
            live.finishStillRequest();
            return;
          }
          try {
            final png = await renderer.frameAt(
              doc,
              frame,
              cancellation: token,
              resolution: '${controller.previewResolution.value}p',
            );
            if (!token.cancelled) {
              if (cache.length >= 12) {
                cache.remove(cache.keys.first);
              }
              cache[frame] = png;
              bytes.value = png;
              live.finishStillRequest();
            }
          } catch (error, stack) {
            if (!token.cancelled) {
              bytes.value = null;
              live.finishStillRequest();
              _log.error(
                'composite preview failed frame=$frame',
                error: error,
                stackTrace: stack,
              );
            }
          }
        });
      }

      controller.playhead.addListener(schedule);
      schedule();
      return () {
        controller.playhead.removeListener(schedule);
        cancel();
      };
    },
    [
      enabled,
      live,
      controller,
      doc,
      controller.sources,
      renderer,
      publication,
      controller.previewResolution.value,
    ],
  );
  return doc.totalFrames == 0 ? null : bytes.value;
}

class _Transport extends StatelessWidget {
  const _Transport({
    required this.controller,
    required this.playing,
    required this.frameChat,
    required this.onToggle,
    required this.touch,
  });
  final EditingController controller;
  final bool playing;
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
              Tooltip(
                message: context.t(
                  playing ? LocaleKeys.commonPause : LocaleKeys.commonPlay,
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
                          playing
                              ? RevericIcons.pause
                              : RevericIcons.play_arrow,
                          size: 14,
                          color: colors.onAccent,
                        ),
                      ),
                    ),
                  ),
                ),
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
                                text: editingTimecode(frame, doc.fps),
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
                                text:
                                    ' / ${editingTimecode(doc.totalFrames, doc.fps)}',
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
