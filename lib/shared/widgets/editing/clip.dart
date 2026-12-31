// 职责: 时间线上的单个片段：按轨道角色绘制画面／包络／文字，拖动只在本地预览，松手提交一步命令。
// 关联文件:
//   lib/shared/widgets/editing/timeline.dart
//   lib/shared/widgets/editing/controller.dart
//   lib/shared/services/editing/commands.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
import 'dart:math' as math;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/editing/document.dart';
import '../../models/work_ref.dart';
import '../../providers/asset_resources.dart';
import '../production/asset_thumbnail.dart' show AssetFileImage;
import '../../services/editing/commands.dart';
import '../../theme/theme.dart';
import 'controller.dart';
import 'nested_timeline.dart';
import 'support.dart';

enum _Drag { move, reorder, left, right }

class EditingTimelineClip extends HookWidget {
  const EditingTimelineClip({
    super.key,
    required this.controller,
    required this.clip,
    required this.track,
    required this.framePx,
    required this.height,
    required this.trackAt,
    this.touch = false,
  });
  final EditingController controller;
  final EditingClip clip;
  final EditingTrack track;
  final double framePx;
  final double height;
  final String Function(String from, double dy) trackAt;
  final bool touch;
  @override
  Widget build(BuildContext context) {
    final mode = useState<_Drag?>(null);
    final delta = useState(Offset.zero);
    final hovered = useState(false);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final doc = controller.doc;
    final c = clip;
    final media = c.media;
    final source = media?.source;
    final video = c.content is EditingVideoContent
        ? c.content as EditingVideoContent
        : null;
    final text = c.content is EditingTextContent
        ? c.content as EditingTextContent
        : null;
    final selected = controller.session.selectedId == c.id;
    final locked = track.locked || controller.readOnly;
    // 触屏先点选再编辑，未选中的片段让出滑动手势给时间线。
    final draggable = !locked && (!touch || selected);

    // 源素材能提供的区间：左边最多拉回到源头，右边到源尾。
    final headroom = source == null || source.mediaType == 'image'
        ? null
        : media!.framesFromSourceStartAt(doc.fps);
    final tailroom = source == null || source.mediaType == 'image'
        ? null
        : media!.framesToSourceEndAt(doc.fps) - c.durationFrames;
    final neighbours = doc.clips.where(
      (o) => o.trackId == c.trackId && o.id != c.id,
    );
    final previousEnd = track.main
        ? 0
        : neighbours
              .where((o) => o.endFrame <= c.startFrame)
              .fold(0, (n, o) => math.max(n, o.endFrame));
    final nextStart = track.main
        ? null
        : neighbours
              .where((o) => o.startFrame >= c.endFrame)
              .fold<int?>(
                null,
                (n, o) => n == null ? o.startFrame : math.min(n, o.startFrame),
              );

    int snapped(int frame) {
      if (!controller.snap || HardwareKeyboard.instance.isAltPressed) {
        return frame;
      }
      return EditingCommands.snap(
        doc,
        frame,
        framePx,
        controller.playhead.value,
        excluding: {c.id},
      );
    }

    // 拖动中的帧偏移（已吸附、已夹在合法范围内）及是否顶到素材边缘。
    // 回调里按最新的拖动量现算，不读上一帧 build 的结果（松手和最后一次移动可能在同一帧）。
    ({int frames, bool atLimit, int? snapAt}) measure(_Drag? drag, double dx) {
      final raw = (dx / framePx).round();
      var frames = 0;
      var atLimit = false;
      int? snapAt;
      switch (drag) {
        case _Drag.move:
          final start = math.max(0, c.startFrame + raw);
          final a = snapped(start);
          final b = snapped(start + c.durationFrames) - c.durationFrames;
          final next = a != start
              ? a
              : b != start
              ? b
              : start;
          snapAt = a != start
              ? a
              : b != start
              ? b + c.durationFrames
              : null;
          frames = math.max(0, next) - c.startFrame;
        case _Drag.left:
          var lower = headroom == null ? -(1 << 30) : -headroom;
          if (!track.main) {
            lower = math.max(lower, previousEnd - c.startFrame);
          }
          final target = track.main
              ? raw
              : snapped(c.startFrame + raw) - c.startFrame;
          frames = target.clamp(lower, c.durationFrames - 1);
          atLimit = headroom != null && frames == -headroom;
          if (!track.main && target != raw) {
            snapAt = c.startFrame + frames;
          }
        case _Drag.right:
          final end = snapped(c.endFrame + raw);
          var upper = tailroom ?? 1 << 30;
          if (nextStart != null) {
            upper = math.min(upper, nextStart - c.endFrame);
          }
          frames = (end - c.endFrame).clamp(1 - c.durationFrames, upper);
          atLimit = tailroom != null && frames == tailroom;
          if (end != c.endFrame + raw) {
            snapAt = end;
          }
        case _Drag.reorder:
        case null:
          break;
      }
      return (frames: frames, atLimit: atLimit, snapAt: snapAt);
    }

    final (:frames, :atLimit, snapAt: _) = measure(mode.value, delta.value.dx);

    void begin(_Drag next) {
      controller.select(c.id);
      if (locked) {
        return;
      }
      mode.value = next;
      delta.value = Offset.zero;
    }

    void update(Offset d) {
      if (mode.value == null) {
        return;
      }
      delta.value += d;
      controller.snapLine.value = measure(mode.value, delta.value.dx).snapAt;
    }

    void cancel() {
      mode.value = null;
      delta.value = Offset.zero;
      controller.snapLine.value = null;
    }

    void end() {
      final current = mode.value;
      final dy = delta.value.dy;
      final moved = delta.value.distance > 3;
      final offset = measure(current, delta.value.dx).frames;
      final centre =
          c.startFrame + delta.value.dx / framePx + c.durationFrames / 2;
      cancel();
      if (current == null || !moved) {
        return;
      }
      editingRun(context, () async {
        final schemas = current == _Drag.left || current == _Drag.right
            ? await controller.parameterSchemas(c)
            : null;
        if (!context.mounted || !identical(doc, controller.session.document)) {
          return;
        }
        final next = switch (current) {
          _Drag.move => EditingCommands.move(
            doc,
            c.id,
            c.startFrame + offset,
            trackId: trackAt(c.trackId, dy),
          ),
          _Drag.reorder => EditingCommands.reorder(
            doc,
            c.id,
            EditingCommands.mainIndexAt(
              EditingCommands.remove(doc, c.id),
              centre.round(),
            ),
          ),
          _Drag.left => EditingCommands.trim(
            doc,
            c.id,
            c.startFrame + offset,
            c.endFrame,
            schemas: schemas!,
          ),
          _Drag.right => EditingCommands.trim(
            doc,
            c.id,
            c.startFrame,
            c.endFrame + offset,
            schemas: schemas!,
          ),
        };
        if (!identical(next, doc)) {
          controller.session.commit(next);
        }
      });
    }

    var left = c.startFrame * framePx;
    var width = c.durationFrames * framePx;
    var dy = 0.0;
    switch (mode.value) {
      case _Drag.move:
        left += frames * framePx;
        dy = delta.value.dy;
      case _Drag.reorder:
        left += delta.value.dx;
        dy = delta.value.dy.clamp(-6, 6);
      case _Drag.left:
        if (!track.main) {
          left += frames * framePx;
        }
        width -= frames * framePx;
      case _Drag.right:
        width += frames * framePx;
      case null:
        break;
    }
    final dragging = mode.value == _Drag.move || mode.value == _Drag.reorder;
    final trimming = mode.value == _Drag.left || mode.value == _Drag.right;
    final overlapping =
        mode.value == _Drag.move &&
        neighbours
            .where((o) => o.trackId == trackAt(c.trackId, dy))
            .any(
              (o) =>
                  o.startFrame < c.endFrame + frames &&
                  c.startFrame + frames < o.endFrame,
            );
    final tint = editingRoleColor(colors, track.role);
    final baseSurface = colors.isDark
        ? colors.surfaceContainer
        : colors.surface;
    final background = Color.lerp(
      baseSurface,
      tint,
      colors.isDark ? (hovered.value ? .34 : .26) : (hovered.value ? .22 : .15),
    )!;
    final line = overlapping
        ? colors.error
        : selected
        ? colors.accent
        : hovered.value
        ? Color.lerp(baseSurface, tint, colors.isDark ? .72 : .6)!
        : Color.lerp(baseSurface, tint, colors.isDark ? .52 : .4)!;
    final ink = Color.lerp(
      colors.textPrimary,
      tint,
      colors.isDark ? .14 : .35,
    )!;
    final nested = c.origin?.type == 'timeline'
        ? NestedTimelineScope.maybeOf(context)
        : null;
    final visual = source != null && track.kind == 'video';

    Widget handle(_Drag side) => Positioned(
      left: side == _Drag.left ? .5 : null,
      right: side == _Drag.right ? .5 : null,
      top: 0,
      bottom: 0,
      width: touch
          ? math.min(RevericSizes.touchTargetSize / 2, math.max(4.0, width) / 3)
          : (selected ? 7 : 8),
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeLeftRight,
        child: GestureDetector(
          dragStartBehavior: DragStartBehavior.down,
          behavior: HitTestBehavior.opaque,
          onTap: touch ? () => controller.select(c.id) : null,
          onHorizontalDragStart: (_) => begin(side),
          onHorizontalDragUpdate: (d) => update(Offset(d.delta.dx, 0)),
          onHorizontalDragEnd: (_) => end(),
          onHorizontalDragCancel: cancel,
          child: selected
              ? Align(
                  alignment: side == _Drag.left
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  child: Container(
                    width: 7,
                    height: double.infinity,
                    decoration: BoxDecoration(
                      color: colors.accent,
                      borderRadius: BorderRadius.horizontal(
                        left: side == _Drag.left
                            ? const Radius.circular(RevericRadius.medium)
                            : Radius.zero,
                        right: side == _Drag.right
                            ? const Radius.circular(RevericRadius.medium)
                            : Radius.zero,
                      ),
                    ),
                    child: Center(
                      child: Container(
                        width: 2,
                        height: 14,
                        decoration: BoxDecoration(
                          color: colors.onAccent,
                          borderRadius: BorderRadius.circular(1),
                        ),
                      ),
                    ),
                  ),
                )
              : hovered.value && !touch
              ? Align(
                  alignment: side == _Drag.left
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  child: Container(
                    width: 3,
                    margin: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      color: line.withValues(alpha: .75),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                )
              : const SizedBox.expand(),
        ),
      ),
    );

    return Positioned(
      left: left,
      top: 4 + dy,
      width: math.max(4, width),
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Tooltip(
              message:
                  '${editingClipLabel(controller, c)} · ${editingDurationLabel(c.durationFrames, doc.fps)}',
              waitDuration: const Duration(milliseconds: 600),
              child: GestureDetector(
                dragStartBehavior: DragStartBehavior.down,
                onTap: () => controller.select(c.id),
                onDoubleTap: nested == null
                    ? null
                    : () => editingRun(
                        context,
                        () => nested.open(
                          context,
                          controller.session,
                          c.origin!.id,
                        ),
                      ),
                onPanStart: draggable
                    ? (_) => begin(track.main ? _Drag.reorder : _Drag.move)
                    : null,
                onPanUpdate: draggable ? (d) => update(d.delta) : null,
                onPanEnd: draggable ? (_) => end() : null,
                onPanCancel: draggable ? cancel : null,
                child: MouseRegion(
                  onEnter: (_) => hovered.value = true,
                  onExit: (_) => hovered.value = false,
                  cursor: locked
                      ? SystemMouseCursors.basic
                      : dragging
                      ? SystemMouseCursors.grabbing
                      : SystemMouseCursors.grab,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 120),
                    opacity: track.hidden || track.muted ? .4 : 1,
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: .5),
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: background,
                        borderRadius: BorderRadius.circular(
                          RevericRadius.medium,
                        ),
                        border: Border.all(
                          color: line,
                          width: selected || overlapping ? 2 : 1,
                        ),
                        boxShadow: dragging
                            ? [
                                BoxShadow(
                                  color: colors.textPrimary.withValues(
                                    alpha: .18,
                                  ),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ]
                            : null,
                      ),
                      child: Stack(
                        children: [
                          if (visual && source.mediaType == 'image')
                            if (controller.sources[source.assetId]?.resource
                                case final resource?)
                              Positioned.fill(
                                child: _ImageStrip(
                                  resource: resource,
                                  work: controller.session.projects.work,
                                  height: height,
                                ),
                              ),
                          if (visual && height >= 44)
                            Positioned(
                              left: 0,
                              right: 0,
                              top: 0,
                              height: 22,
                              child: ColoredBox(
                                color: tint.withValues(
                                  alpha: colors.isDark ? .14 : .08,
                                ),
                              ),
                            ),
                          if (track.kind == 'audio' ||
                              (visual &&
                                  !video!.audioDetached &&
                                  media!.gainDb != 0 &&
                                  source.hasAudio))
                            Positioned.fill(
                              child: CustomPaint(
                                painter: _EnvelopePainter(
                                  color: tint,
                                  gainDb: media!.gainDb,
                                  fadeIn: media.fadeInFrames * framePx,
                                  fadeOut: media.fadeOutFrames * framePx,
                                ),
                              ),
                            ),
                          if (visual &&
                              (media!.fadeInFrames + media.fadeOutFrames) > 0)
                            Positioned.fill(
                              child: CustomPaint(
                                painter: _FadePainter(
                                  color: colors.textPrimary.withValues(
                                    alpha: .3,
                                  ),
                                  fadeIn: media.fadeInFrames * framePx,
                                  fadeOut: media.fadeOutFrames * framePx,
                                ),
                              ),
                            ),
                          if (width > 20)
                            Positioned(
                              left: selected ? 9 : 6,
                              right: selected ? 9 : 6,
                              top: track.kind == 'text' ? 0 : 4,
                              bottom: track.kind == 'text' ? 0 : null,
                              child: Row(
                                children: [
                                  if (width > 34 &&
                                      visual &&
                                      source.mediaType == 'video')
                                    Padding(
                                      padding: const EdgeInsets.only(right: 4),
                                      child: RevericIcon(
                                        RevericIcons.movie_outlined,
                                        size: 11,
                                        color: ink.withValues(alpha: .8),
                                      ),
                                    ),
                                  if (width > 34 && text?.style == 'title')
                                    Padding(
                                      padding: const EdgeInsets.only(right: 4),
                                      child: RevericIcon(
                                        RevericIcons.title,
                                        size: 11,
                                        color: ink.withValues(alpha: .8),
                                      ),
                                    ),
                                  Flexible(
                                    child: Text(
                                      editingClipLabel(controller, c),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: typo.uiTiny.copyWith(
                                        fontWeight: FontWeight.w500,
                                        color: text != null
                                            ? colors.textPrimary
                                            : ink,
                                      ),
                                    ),
                                  ),
                                  if (width > 52 &&
                                      media != null &&
                                      media.speed != 1)
                                    Container(
                                      margin: const EdgeInsets.only(left: 4),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: baseSurface.withValues(
                                          alpha: .65,
                                        ),
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                      child: Text(
                                        editingSpeedLabel(media.speed),
                                        style: typo.mono.copyWith(
                                          fontSize: 9.5,
                                          height: 1.1,
                                          color: ink,
                                        ),
                                      ),
                                    ),
                                  if (width > 68 &&
                                      visual &&
                                      !track.main &&
                                      video!.opacity < 1)
                                    Container(
                                      margin: const EdgeInsets.only(left: 4),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: baseSurface.withValues(
                                          alpha: .65,
                                        ),
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                      child: Text(
                                        '${(video.opacity * 100).round()}%',
                                        style: typo.mono.copyWith(
                                          fontSize: 9.5,
                                          height: 1.1,
                                          color: ink,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          if (width > 52 && text == null)
                            Positioned(
                              right: selected ? 9 : 6,
                              bottom: 4,
                              child: Text(
                                editingDurationLabel(c.durationFrames, doc.fps),
                                style: typo.mono.copyWith(
                                  color: ink.withValues(alpha: .78),
                                  fontSize: 9.5,
                                  height: 1.1,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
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
          if (draggable) ...[handle(_Drag.left), handle(_Drag.right)],
          if (trimming)
            Positioned(
              left: mode.value == _Drag.left ? -40 : null,
              right: mode.value == _Drag.right ? -40 : null,
              top: -22,
              width: 80,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: atLimit ? colors.warningText : colors.textPrimary,
                    borderRadius: BorderRadius.circular(RevericRadius.small),
                  ),
                  child: Text(
                    atLimit
                        ? context.t(
                            LocaleKeys.editingSourceEdge,
                            namedArgs: {
                              'seconds': editingDurationLabel(
                                c.durationFrames +
                                    (mode.value == _Drag.left
                                        ? -frames
                                        : frames),
                                doc.fps,
                              ),
                            },
                          )
                        : editingDurationLabel(
                            c.durationFrames +
                                (mode.value == _Drag.left ? -frames : frames),
                            doc.fps,
                          ),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                    style: typo.uiTinySemibold.copyWith(
                      color: colors.surface,
                      fontSize: 10,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 图片片段：沿片段宽度平铺缩略图。
class _ImageStrip extends ConsumerWidget {
  const _ImageStrip({
    required this.resource,
    required this.work,
    required this.height,
  });
  final AssetResourceRef resource;
  final WorkRef work;
  final double height;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final media = ref
        .watch(workAssetFileProvider((resource: resource, work: work)))
        .value;
    if (media == null) {
      return const SizedBox.shrink();
    }
    final tile = math.max(18.0, height * 9 / 16);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          for (var x = 0.0; x < constraints.maxWidth; x += tile)
            SizedBox(
              width: math.min(tile, constraints.maxWidth - x),
              height: height,
              child: Image(
                image: ResizeImage(
                  AssetFileImage(media.file, resource),
                  height: (height * dpr).round(),
                ),
                fit: BoxFit.cover,
                alignment: Alignment.centerLeft,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
        ],
      ),
    );
  }
}

/// 音量包络：0 dB 在 30% 高度，-30 dB 贴底；淡入淡出从底部斜上。
class _EnvelopePainter extends CustomPainter {
  const _EnvelopePainter({
    required this.color,
    required this.gainDb,
    required this.fadeIn,
    required this.fadeOut,
  });
  final Color color;
  final double gainDb, fadeIn, fadeOut;
  @override
  void paint(Canvas canvas, Size size) {
    double y(double db) => (size.height * .3 + (-db / 30) * size.height * .65)
        .clamp(2, size.height - 2);
    final path = Path()..moveTo(0, y(gainDb - (fadeIn > 0 ? 30 : 0)));
    if (fadeIn > 0) {
      path.lineTo(fadeIn, y(gainDb));
    }
    if (fadeOut > 0) {
      path.lineTo(size.width - fadeOut, y(gainDb));
    }
    path.lineTo(size.width, y(gainDb - (fadeOut > 0 ? 30 : 0)));
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25,
    );
  }

  @override
  bool shouldRepaint(_EnvelopePainter old) =>
      old.color != color ||
      old.gainDb != gainDb ||
      old.fadeIn != fadeIn ||
      old.fadeOut != fadeOut;
}

/// 画面淡入淡出：片段两端的三角暗角。
class _FadePainter extends CustomPainter {
  const _FadePainter({
    required this.color,
    required this.fadeIn,
    required this.fadeOut,
  });
  final Color color;
  final double fadeIn, fadeOut;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    if (fadeIn > 0) {
      canvas.drawPath(
        Path()
          ..moveTo(0, 0)
          ..lineTo(fadeIn, 0)
          ..lineTo(0, size.height)
          ..close(),
        paint,
      );
    }
    if (fadeOut > 0) {
      canvas.drawPath(
        Path()
          ..moveTo(size.width, 0)
          ..lineTo(size.width - fadeOut, 0)
          ..lineTo(size.width, size.height)
          ..close(),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_FadePainter old) =>
      old.color != color || old.fadeIn != fadeIn || old.fadeOut != fadeOut;
}
