// 职责: 展示多轨时间线（工具条、刻度、轨道头、片段、播放头），把拖动、裁剪、拖入素材提交为单步命令。
// 关联文件:
//   lib/shared/widgets/editing/controller.dart
//   lib/shared/widgets/editing/clip.dart
//   lib/shared/services/editing/commands.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/performance.md
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import '../../components/horizontal_wheel_scroll.dart';
import '../../components/reveric_icon_button.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/editing/document.dart';
import '../../services/editing/commands.dart';
import '../../theme/theme.dart';
import 'auto_mix_dialog.dart';
import 'clip.dart';
import 'controller.dart';
import 'host.dart';
import 'support.dart';

const editingHeadWidth = 168.0;
const _rulerHeight = 32.0;
const _minPps = 6.0;
const _maxPps = 90.0;

double editingRowHeight(EditingTrack t) => t.main
    ? 62
    : t.kind == 'text'
    ? 32
    : t.kind == 'video'
    ? 44
    : 40;

/// 拖素材悬停在某条轨道上时的落点提示。
typedef _DropHint = ({String trackId, double x, double width, bool ok});

class EditingTimeline extends HookWidget {
  const EditingTimeline({
    super.key,
    required this.controller,
    this.presentPanel,
  });
  final EditingController controller;
  final EditingPanelPresenter? presentPanel;
  @override
  Widget build(BuildContext context) {
    useListenable(controller);
    useListenable(controller.session);
    final pps = useState<double?>(null);
    final horizontal = useScrollController();
    final hint = useValueNotifier<_DropHint?>(null);
    final doc = controller.doc;
    final tracks = doc.timelineTracks;
    final colors = RevericTheme.colorsOf(context);
    final touch = presentPanel != null;
    final headWidth = touch
        ? RevericSizes.editingTouchTrackHeadWidth
        : editingHeadWidth;
    double rowHeight(EditingTrack track) => touch
        ? math.max(editingRowHeight(track), RevericSizes.touchTargetSize)
        : editingRowHeight(track);
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = math.max(1.0, constraints.maxWidth - headWidth);
        double fit() =>
            ((viewport - 8) / (doc.totalFrames / controller.doc.fps + 8)).clamp(
              _minPps,
              _maxPps,
            );
        final secondPx = pps.value ?? fit();
        final framePx = secondPx / controller.doc.fps;
        final width = math.max(
          viewport,
          (doc.totalFrames / controller.doc.fps + 8) * secondPx,
        );
        double top(String trackId) {
          var y = 0.0;
          for (final t in tracks) {
            if (t.id == trackId) {
              return y;
            }
            y += rowHeight(t);
          }
          return y;
        }

        void zoom(double value) {
          final next = value.clamp(_minPps, _maxPps);
          if (next == secondPx) {
            return;
          }
          pps.value = next;
          if (!horizontal.hasClients) {
            return;
          }
          // 播放头可见时保持它在屏幕上的位置，否则围绕当前视口中心缩放。
          final offset = horizontal.offset;
          final head = controller.playhead.value * framePx - offset;
          final anchor = head >= 0 && head <= viewport ? head : viewport / 2;
          final target = (offset + anchor) * next / secondPx - anchor;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted && horizontal.hasClients && pps.value == next) {
              final position = horizontal.position;
              horizontal.jumpTo(
                target.clamp(
                  position.minScrollExtent,
                  position.maxScrollExtent,
                ),
              );
            }
          });
        }

        final lanesHeight = tracks.fold(0.0, (h, t) => h + rowHeight(t));
        // 拖动换轨：只能换到同类、非主轨、未锁定的轨道。
        String trackAt(String from, double dy) {
          final source = doc.track(from);
          final y = top(from) + rowHeight(source) / 2 + dy;
          var cursor = 0.0;
          for (final t in tracks) {
            final h = rowHeight(t);
            if (y >= cursor && y < cursor + h) {
              return t.kind == source.kind && !t.main && !t.locked
                  ? t.id
                  : from;
            }
            cursor += h;
          }
          return from;
        }

        return Column(
          children: [
            _Toolbar(
              controller: controller,
              pps: secondPx,
              presentPanel: presentPanel,
              onZoom: zoom,
              onFit: () => pps.value = null,
            ),
            Expanded(
              child: ColoredBox(
                color: colors.surfaceDim,
                child: SingleChildScrollView(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        key: const ValueKey('editing-track-heads'),
                        width: headWidth,
                        child: Column(
                          children: [
                            _Corner(controller: controller),
                            for (final t in tracks)
                              _TrackHead(
                                controller: controller,
                                track: t,
                                height: rowHeight(t),
                                presentPanel: presentPanel,
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: HorizontalWheelScroll(
                          controller: horizontal,
                          builder: (context, scroll) => Scrollbar(
                            controller: scroll,
                            child: SingleChildScrollView(
                              controller: scroll,
                              scrollDirection: Axis.horizontal,
                              child: _Follow(
                                controller: controller,
                                scroll: scroll,
                                framePx: framePx,
                                child: SizedBox(
                                  width: width,
                                  height: _rulerHeight + lanesHeight,
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      Positioned(
                                        left: 0,
                                        right: 0,
                                        top: 0,
                                        height: _rulerHeight,
                                        child: _Ruler(
                                          key: const ValueKey(
                                            'editing-timeline-ruler',
                                          ),
                                          controller: controller,
                                          secondPx: secondPx,
                                        ),
                                      ),
                                      for (final t in tracks)
                                        Positioned(
                                          left: 0,
                                          right: 0,
                                          top: _rulerHeight + top(t.id),
                                          height: rowHeight(t),
                                          child: _Lane(
                                            controller: controller,
                                            track: t,
                                            framePx: framePx,
                                            hint: hint,
                                            trackAt: trackAt,
                                            clipHeight: rowHeight(t) - 8,
                                            touch: touch,
                                          ),
                                        ),
                                      _Playhead(
                                        controller: controller,
                                        framePx: framePx,
                                        height: lanesHeight,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({
    required this.controller,
    required this.pps,
    required this.onZoom,
    required this.onFit,
    required this.presentPanel,
  });
  final EditingController controller;
  final double pps;
  final ValueChanged<double> onZoom;
  final VoidCallback onFit;
  final EditingPanelPresenter? presentPanel;
  bool get touch => presentPanel != null;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final session = controller.session;
    // 窄宽度下带文字的按钮收成纯图标，缩放滑块让位。
    final narrow = touch || MediaQuery.sizeOf(context).width < 900;
    Widget labeled(String icon, String label, VoidCallback? onPressed) => narrow
        ? RevericIconButton(icon: icon, tooltip: label, onPressed: onPressed)
        : _ToolbarAction(icon: icon, label: label, onPressed: onPressed);
    Widget separator() => Container(
      width: 1,
      height: 16,
      margin: const EdgeInsets.symmetric(horizontal: RevericSpacing.xs),
      color: colors.borderSubtle,
    );
    final controls = Row(
      children: [
        if (!controller.readOnly) ...[
          if (touch) ...[
            RevericIconButton(
              icon: RevericIcons.undo,
              tooltip: context.t(LocaleKeys.editingUndo),
              onPressed: session.canUndo ? session.undo : null,
            ),
            RevericIconButton(
              icon: RevericIcons.redo,
              tooltip: context.t(LocaleKeys.editingRedo),
              onPressed: session.canRedo ? session.redo : null,
            ),
            separator(),
          ],
          ValueListenableBuilder<int>(
            valueListenable: controller.playhead,
            builder: (context, _, _) => labeled(
              RevericIcons.scissors_outlined,
              context.t(LocaleKeys.editingSplit),
              controller.splitTarget == null
                  ? null
                  : () => controller.split(context),
            ),
          ),
          const SizedBox(width: 2),
          labeled(
            RevericIcons.delete_outline,
            context.t(LocaleKeys.commonDelete),
            session.selected == null ? null : () => controller.remove(context),
          ),
          separator(),
          labeled(
            RevericIcons.add,
            context.t(LocaleKeys.editingTextTrack),
            () => controller.addTextTrack(context),
          ),
          const SizedBox(width: 2),
          labeled(
            RevericIcons.add,
            context.t(LocaleKeys.editingAudioTrack),
            () => controller.addAudioTrack(context),
          ),
          RevericIconButton(
            icon: RevericIcons.waveform,
            tooltip: context.t(LocaleKeys.editingAutoMix),
            onPressed: session.commandBusy
                ? null
                : () => showEditingAutoMix(context, session, presentPanel),
          ),
        ],
        if (!touch) const Spacer(),
        if (!controller.readOnly) ...[
          if (touch) separator(),
          _Toggle(
            icon: RevericIcons.magnet,
            tooltip: context.t(
              controller.snap
                  ? LocaleKeys.editingSnapOn
                  : LocaleKeys.editingSnapOff,
            ),
            on: controller.snap,
            size: 28,
            onTap: controller.toggleSnap,
          ),
          separator(),
        ],
        RevericIconButton(
          icon: RevericIcons.remove,
          tooltip: context.t(LocaleKeys.editingZoomOut),
          onPressed: () => onZoom(pps / 1.4),
        ),
        if (!narrow)
          SizedBox(
            width: 92,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                overlayShape: SliderComponentShape.noOverlay,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 5.5,
                ),
                trackHeight: 2.5,
                activeTrackColor: colors.accent,
                inactiveTrackColor: colors.borderInput,
                thumbColor: colors.accent,
              ),
              child: Slider(
                value: math
                    .log(pps)
                    .clamp(math.log(_minPps), math.log(_maxPps)),
                min: math.log(_minPps),
                max: math.log(_maxPps),
                onChanged: (v) => onZoom(math.exp(v)),
              ),
            ),
          ),
        RevericIconButton(
          icon: RevericIcons.add,
          tooltip: context.t(LocaleKeys.editingZoomIn),
          onPressed: () => onZoom(pps * 1.4),
        ),
        RevericIconButton(
          icon: RevericIcons.arrows_in,
          tooltip: context.t(LocaleKeys.editingFit),
          onPressed: onFit,
        ),
      ],
    );
    return Container(
      height: touch ? RevericSizes.touchTargetSize : 38,
      padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.borderSubtle)),
      ),
      child: touch
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: controls,
            )
          : controls,
    );
  }
}

/// 时间线工具条里的紧凑图文按钮。
class _ToolbarAction extends StatelessWidget {
  const _ToolbarAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });
  final String icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final enabled = onPressed != null;
    final fg = enabled
        ? colors.textSecondary
        : colors.textSubtle.withValues(alpha: .55);
    return Material(
      type: MaterialType.transparency,
      borderRadius: BorderRadius.circular(RevericRadius.medium),
      child: InkWell(
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: RevericSpacing.sm,
            vertical: 5,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              RevericIcon(icon, size: 14, color: fg),
              const SizedBox(width: 5),
              Text(label, style: typo.uiSmall.copyWith(color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 轨道头与工具条上的紧凑状态开关（锁定、静音、隐藏、吸附）。
class _Toggle extends StatelessWidget {
  const _Toggle({
    required this.icon,
    required this.tooltip,
    required this.on,
    required this.onTap,
    this.size = 20,
    this.muted = false,
    this.warning = false,
  });
  final String icon, tooltip;
  final bool on;
  final VoidCallback? onTap;
  final double size;
  final bool muted;
  final bool warning;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final activeBg = warning ? colors.warningBg : colors.selected;
    final activeFg = warning ? colors.warningText : colors.accent;
    final inactiveFg = muted
        ? colors.textSubtle.withValues(alpha: .5)
        : colors.textMuted;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: on ? activeBg : Colors.transparent,
        borderRadius: BorderRadius.circular(RevericRadius.small),
        child: InkWell(
          borderRadius: BorderRadius.circular(RevericRadius.small),
          onTap: onTap,
          child: SizedBox.square(
            dimension: size,
            child: Center(
              child: RevericIcon(
                icon,
                size: size > 24 ? 15 : 12,
                color: on ? activeFg : inactiveFg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Corner extends StatelessWidget {
  const _Corner({required this.controller});
  final EditingController controller;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      height: _rulerHeight,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.md),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border(
          right: BorderSide(color: colors.border),
          bottom: BorderSide(color: colors.borderSubtle),
        ),
      ),
      child: ValueListenableBuilder<int>(
        valueListenable: controller.playhead,
        builder: (context, frame, _) => Text(
          editingTimecode(frame, controller.doc.fps),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: typo.mono.copyWith(
            fontSize: 11,
            color: colors.textMuted,
            fontWeight: FontWeight.w500,
            height: 1.2,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

class _TrackHead extends HookWidget {
  const _TrackHead({
    required this.controller,
    required this.track,
    required this.height,
    required this.presentPanel,
  });
  final EditingController controller;
  final EditingTrack track;
  final double height;
  final EditingPanelPresenter? presentPanel;

  List<Widget> _actions(
    BuildContext context,
    EditingTrack t, {
    BuildContext? sheet,
    bool hovered = false,
  }) {
    Widget action({
      required String icon,
      required String tooltip,
      required bool on,
      required VoidCallback? onTap,
      bool warning = false,
    }) {
      if (sheet == null) {
        return _Toggle(
          icon: icon,
          tooltip: tooltip,
          on: on,
          onTap: onTap,
          muted: !hovered,
          warning: warning,
        );
      }
      return ListTile(
        leading: RevericIcon(icon),
        title: Text(tooltip),
        selected: on,
        enabled: onTap != null,
        onTap: onTap == null
            ? null
            : () {
                Navigator.pop(sheet);
                onTap();
              },
      );
    }

    return [
      if (!controller.readOnly && t.kind == 'text')
        action(
          icon: RevericIcons.add,
          tooltip: context.t(
            t.role == EditingRole.subtitle
                ? LocaleKeys.editingAddSubtitle
                : LocaleKeys.editingAddText,
          ),
          on: false,
          onTap: t.locked ? null : () => controller.addText(context, t),
        ),
      if (!controller.readOnly &&
          (t.role == EditingRole.audio || t.role == EditingRole.text))
        action(
          icon: RevericIcons.close,
          tooltip: context.t(LocaleKeys.editingRemoveTrack),
          on: false,
          onTap: t.locked
              ? null
              : () => editingRun(
                  context,
                  () => controller.session.commit(
                    EditingCommands.removeTrack(controller.doc, t.id),
                  ),
                ),
        ),
      if (!controller.readOnly || t.locked)
        action(
          icon: RevericIcons.lock_simple,
          tooltip: context.t(
            t.locked ? LocaleKeys.editingUnlock : LocaleKeys.editingLock,
          ),
          on: t.locked,
          warning: true,
          onTap: controller.readOnly
              ? null
              : () => controller.changeTrack(
                  context,
                  t.copyWith(locked: !t.locked),
                ),
        ),
      if (t.kind == 'audio') ...[
        if (!controller.readOnly || t.muted)
          action(
            icon: t.muted
                ? RevericIcons.speaker_slash
                : RevericIcons.speaker_high,
            tooltip: context.t(
              t.muted ? LocaleKeys.editingUnmute : LocaleKeys.editingMute,
            ),
            on: t.muted,
            warning: true,
            onTap: controller.readOnly || t.locked
                ? null
                : () => controller.changeTrack(
                    context,
                    t.copyWith(muted: !t.muted),
                  ),
          ),
      ] else if (!controller.readOnly || t.hidden)
        action(
          icon: t.hidden
              ? RevericIcons.visibility_off
              : RevericIcons.visibility,
          tooltip: context.t(
            t.hidden ? LocaleKeys.editingShow : LocaleKeys.editingHide,
          ),
          on: t.hidden,
          warning: true,
          onTap: controller.readOnly || t.locked
              ? null
              : () => controller.changeTrack(
                  context,
                  t.copyWith(hidden: !t.hidden),
                ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final hovered = useState(false);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final t = track;
    final presenter = presentPanel;
    final tint = editingRoleColor(colors, t.role);
    final badgeBg = Color.lerp(
      colors.surface,
      tint,
      colors.isDark ? .24 : .14,
    )!;
    final badgeBorder = Color.lerp(
      colors.surface,
      tint,
      colors.isDark ? .48 : .34,
    )!;
    final badgeInk = Color.lerp(
      colors.textPrimary,
      tint,
      colors.isDark ? .2 : .42,
    )!;
    final codeBadge = Container(
      width: 24,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: badgeBg,
        border: Border.all(color: badgeBorder),
        borderRadius: BorderRadius.circular(RevericRadius.small),
      ),
      child: Text(
        editingTrackCode(t),
        style: typo.uiTinySemibold.copyWith(
          fontSize: 10,
          height: 1,
          color: badgeInk,
        ),
      ),
    );
    return MouseRegion(
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: Container(
        height: height,
        padding: EdgeInsets.only(
          left: presenter == null ? RevericSpacing.sm : RevericSpacing.xs,
          right: presenter == null ? 4 : 0,
        ),
        decoration: BoxDecoration(
          color: t.main ? colors.surfaceContainer : colors.surface,
          border: Border(
            right: BorderSide(color: colors.border),
            bottom: BorderSide(color: colors.borderSubtle),
          ),
        ),
        child: presenter != null
            ? Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      message: editingTrackName(context, t),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: codeBadge,
                      ),
                    ),
                  ),
                  if (!controller.readOnly)
                    RevericIconButton(
                      icon: RevericIcons.more_horiz,
                      tooltip: editingTrackName(context, t),
                      onPressed: () =>
                          presenter(context, controller.session, (sheet) {
                            final current = controller.doc.tracks
                                .where((track) => track.id == t.id)
                                .firstOrNull;
                            return (
                              title: editingTrackName(sheet, current ?? t),
                              body: current == null
                                  ? Center(
                                      child: Text(
                                        sheet.t(LocaleKeys.commonLoadFailed),
                                      ),
                                    )
                                  : ListView(
                                      children: _actions(
                                        context,
                                        current,
                                        sheet: sheet,
                                      ),
                                    ),
                            );
                          }),
                    ),
                ],
              )
            : Row(
                children: [
                  codeBadge,
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      editingTrackName(context, t),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: (t.main ? typo.uiSmallSemibold : typo.uiSmall)
                          .copyWith(
                            color: t.main
                                ? colors.textPrimary
                                : colors.textSecondary,
                          ),
                    ),
                  ),
                  if (t.main)
                    Tooltip(
                      message: context.t(LocaleKeys.editingMagnetHint),
                      child: SizedBox(
                        width: 18,
                        child: RevericIcon(
                          RevericIcons.magnet,
                          size: 11,
                          color: hovered.value
                              ? colors.accent
                              : colors.textSubtle,
                        ),
                      ),
                    ),
                  ..._actions(context, t, hovered: hovered.value),
                ],
              ),
      ),
    );
  }
}

/// 播放头跑出可视区时把时间线翻过去跟上。
class _Follow extends HookWidget {
  const _Follow({
    required this.controller,
    required this.scroll,
    required this.framePx,
    required this.child,
  });
  final EditingController controller;
  final ScrollController scroll;
  final double framePx;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    useOnListenableChange(controller.playhead, () {
      if (!scroll.hasClients) {
        return;
      }
      final x = controller.playhead.value * framePx;
      final position = scroll.position;
      if (x > position.pixels + position.viewportDimension - 40 ||
          x < position.pixels) {
        scroll.jumpTo(
          (x - 40).clamp(position.minScrollExtent, position.maxScrollExtent),
        );
      }
    });
    return child;
  }
}

class _Ruler extends StatelessWidget {
  const _Ruler({super.key, required this.controller, required this.secondPx});
  final EditingController controller;
  final double secondPx;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final framePx = secondPx / controller.doc.fps;
    final labelEvery = secondPx < 9
        ? 10
        : secondPx < 20
        ? 5
        : secondPx < 45
        ? 2
        : 1;
    final tickEvery = labelEvery >= 5
        ? 1.0
        : labelEvery == 2
        ? .5
        : .25;
    void scrub(Offset local) => controller.seek((local.dx / framePx).round());
    return LayoutBuilder(
      builder: (context, constraints) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => scrub(d.localPosition),
        onHorizontalDragUpdate: (d) => scrub(d.localPosition),
        child: MouseRegion(
          cursor: SystemMouseCursors.text,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceContainer,
              border: Border(bottom: BorderSide(color: colors.borderSubtle)),
            ),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _TickPainter(
                      minorColor: colors.borderInput.withValues(alpha: .6),
                      majorColor: colors.textSubtle.withValues(alpha: .65),
                      minorEvery: tickEvery * secondPx,
                      majorEvery: labelEvery * secondPx,
                    ),
                  ),
                ),
                for (
                  var s = 0;
                  s * secondPx < constraints.maxWidth;
                  s += labelEvery
                )
                  Positioned(
                    left: s * secondPx + 4,
                    top: 6,
                    child: Text(
                      '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}',
                      style: typo.mono.copyWith(
                        color: colors.textMuted,
                        fontSize: 9.5,
                        height: 1,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                for (final marker in controller.doc.markers)
                  Positioned(
                    left: marker.frame * framePx,
                    top: 0,
                    bottom: 0,
                    child: Tooltip(
                      message: marker.label,
                      child: ColoredBox(
                        color: colors.warningText,
                        child: const SizedBox(width: RevericSpacing.xxs),
                      ),
                    ),
                  ),
                for (final effect in controller.doc.effects)
                  Positioned(
                    left: effect.startFrame * framePx,
                    bottom: 0,
                    width: effect.durationFrames * framePx,
                    child: ColoredBox(
                      color: effect.compose.enabled
                          ? colors.accent
                          : colors.textMuted,
                      child: const SizedBox(height: RevericSpacing.xs),
                    ),
                  ),
                Positioned(
                  left: controller.doc.totalFrames * framePx,
                  top: 0,
                  bottom: 0,
                  child: Container(
                    width: 1,
                    color: colors.textSubtle.withValues(alpha: .6),
                  ),
                ),
                ValueListenableBuilder<int>(
                  valueListenable: controller.playhead,
                  builder: (context, frame, _) {
                    const pillWidth = 54.0;
                    final x = frame * framePx;
                    final lineLeft = math.max(1.0, x - .75);
                    final pillLeft = (x - pillWidth / 2)
                        .clamp(
                          1.0,
                          math.max(1.0, constraints.maxWidth - pillWidth - 1.0),
                        )
                        .toDouble();
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          left: lineLeft,
                          top: 20,
                          bottom: 0,
                          child: Container(width: 1.5, color: colors.accent),
                        ),
                        Positioned(
                          left: pillLeft,
                          top: 3,
                          width: pillWidth,
                          height: 20,
                          child: Container(
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: colors.accent,
                              border: Border.all(
                                color: colors.surfaceContainer,
                                width: 1.5,
                              ),
                              borderRadius: BorderRadius.circular(
                                RevericRadius.small + 1,
                              ),
                            ),
                            child: Text(
                              editingTimecode(frame, controller.doc.fps),
                              maxLines: 1,
                              softWrap: false,
                              style: typo.mono.copyWith(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                                height: 1,
                                color: colors.onAccent,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TickPainter extends CustomPainter {
  const _TickPainter({
    required this.minorColor,
    required this.majorColor,
    required this.minorEvery,
    required this.majorEvery,
  });
  final Color minorColor, majorColor;
  final double minorEvery, majorEvery;
  @override
  void paint(Canvas canvas, Size size) {
    final minorPaint = Paint()..color = minorColor;
    for (var x = 0.0; x < size.width; x += minorEvery) {
      canvas.drawRect(Rect.fromLTWH(x, size.height - 4, 1, 4), minorPaint);
    }
    final majorPaint = Paint()..color = majorColor;
    for (var x = 0.0; x < size.width; x += majorEvery) {
      canvas.drawRect(Rect.fromLTWH(x, size.height - 8, 1, 8), majorPaint);
    }
  }

  @override
  bool shouldRepaint(_TickPainter old) =>
      old.minorColor != minorColor ||
      old.majorColor != majorColor ||
      old.minorEvery != minorEvery ||
      old.majorEvery != majorEvery;
}

class _Playhead extends StatelessWidget {
  const _Playhead({
    required this.controller,
    required this.framePx,
    required this.height,
  });
  final EditingController controller;
  final double framePx;
  final double height;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return Positioned.fill(
      child: IgnorePointer(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            ValueListenableBuilder<int>(
              valueListenable: controller.playhead,
              builder: (context, frame, _) => Positioned(
                left: math.max(1.0, frame * framePx - .75),
                top: _rulerHeight,
                height: height,
                child: Container(width: 1.5, color: colors.accent),
              ),
            ),
            ValueListenableBuilder<int?>(
              valueListenable: controller.snapLine,
              builder: (context, frame, _) => frame == null
                  ? const SizedBox.shrink()
                  : Positioned(
                      left: frame * framePx,
                      top: _rulerHeight,
                      height: height,
                      child: CustomPaint(
                        size: Size(1, height),
                        painter: _DashPainter(colors.warningText),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashPainter extends CustomPainter {
  const _DashPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (var y = 0.0; y < size.height; y += 6) {
      canvas.drawRect(Rect.fromLTWH(0, y, 1, 3), paint);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}

class _Lane extends StatelessWidget {
  const _Lane({
    required this.controller,
    required this.track,
    required this.framePx,
    required this.hint,
    required this.trackAt,
    required this.clipHeight,
    required this.touch,
  });
  final EditingController controller;
  final EditingTrack track;
  final double framePx;
  final ValueNotifier<_DropHint?> hint;
  final String Function(String from, double dy) trackAt;
  final double clipHeight;
  final bool touch;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final doc = controller.doc;
    final t = track;
    final clips = doc.clips.where((c) => c.trackId == t.id).toList();
    int frameAt(Offset global) {
      final box = context.findRenderObject()! as RenderBox;
      return math.max(0, (box.globalToLocal(global).dx / framePx).round());
    }

    return DragTarget<EditingMedia>(
      onWillAcceptWithDetails: (_) => !controller.readOnly,
      onMove: (d) {
        if (controller.readOnly) {
          return;
        }
        final frame = frameAt(d.offset);
        hint.value = (
          trackId: t.id,
          x: frame * framePx,
          width: math.max(16, 3 * controller.doc.fps * framePx),
          ok: !t.locked && EditingController.accepts(t, d.data.type),
        );
      },
      onLeave: (_) {
        if (hint.value?.trackId == t.id) {
          hint.value = null;
        }
      },
      onAcceptWithDetails: (d) {
        hint.value = null;
        if (controller.readOnly) {
          return;
        }
        editingRun(
          context,
          () => controller.place(context, d.data, t.id, frameAt(d.offset)),
        );
      },
      builder: (context, _, _) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          controller.select(null);
          controller.seek((d.localPosition.dx / framePx).round());
        },
        child: Container(
          decoration: BoxDecoration(
            color: t.main ? colors.surfaceContainer : null,
            border: Border(bottom: BorderSide(color: colors.borderSubtle)),
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              if (t.locked)
                Positioned.fill(
                  child: CustomPaint(
                    painter: _HatchPainter(colors.borderSubtle),
                  ),
                ),
              if (t.main && clips.isEmpty && !controller.readOnly)
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: RevericSpacing.lg,
                      vertical: RevericSpacing.xs,
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.surface.withValues(alpha: .55),
                        border: Border.all(color: colors.borderSubtle),
                        borderRadius: BorderRadius.circular(
                          RevericRadius.medium,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          context.t(LocaleKeys.editingDragHint),
                          style: RevericTheme.typographyOf(
                            context,
                          ).uiSmall.copyWith(color: colors.textSubtle),
                        ),
                      ),
                    ),
                  ),
                ),
              for (final c in clips)
                EditingTimelineClip(
                  key: ValueKey(c.id),
                  controller: controller,
                  clip: c,
                  track: t,
                  framePx: framePx,
                  height: clipHeight,
                  touch: touch,
                  trackAt: trackAt,
                ),
              for (final tr in doc.transitions.where(
                (tr) => tr.trackId == t.id,
              ))
                Positioned(
                  left:
                      tr.startAt(clips.firstWhere((c) => c.id == tr.toClipId)) *
                      framePx,
                  top: RevericSpacing.xs,
                  width: tr.durationFrames * framePx,
                  child: IgnorePointer(
                    child: ColoredBox(
                      color: colors.accent,
                      child: const SizedBox(height: RevericSpacing.xs),
                    ),
                  ),
                ),
              ValueListenableBuilder<_DropHint?>(
                valueListenable: hint,
                builder: (context, h, _) => h == null || h.trackId != t.id
                    ? const SizedBox.shrink()
                    : Positioned(
                        left: h.x,
                        top: 4,
                        bottom: 4,
                        width: h.width,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: (h.ok ? colors.accent : colors.error)
                                  .withValues(alpha: .12),
                              border: Border.all(
                                color: h.ok ? colors.accent : colors.error,
                              ),
                              borderRadius: BorderRadius.circular(
                                RevericRadius.medium,
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HatchPainter extends CustomPainter {
  const _HatchPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    canvas.clipRect(Offset.zero & size);
    for (var x = -size.height; x < size.width; x += 7) {
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x + size.height, 0),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_HatchPainter old) => old.color != color;
}
