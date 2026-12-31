// 职责: 右栏「属性」：未选中时显示工程概况，选中片段时按轨道类型编辑文字、倍速、音量、不透明度、大小、位置与淡入淡出。
// 关联文件:
//   lib/shared/widgets/editing/controller.dart
//   lib/shared/services/editing/commands.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/text-input-ime.md
import 'dart:io';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import '../../components/reveric_button.dart';
import '../../components/reveric_checkbox.dart';
import '../../components/reveric_segmented_control.dart';
import '../../components/reveric_text_field.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/editing/document.dart';
import '../../models/production/library_asset.dart';
import '../production/asset_thumbnail.dart';
import '../../services/editing/commands.dart';
import '../../theme/theme.dart';
import 'controller.dart';
import 'support.dart';
import 'script_controls.dart';
import '../../services/editing/service.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../../services/tracking/orchestrator.dart';
import '../../services/tracking/effect.dart';
import '../production/subject_dialog.dart';

class EditingInspector extends StatelessWidget {
  const EditingInspector({
    super.key,
    required this.controller,
    required this.title,
    required this.spec,
  });
  final EditingController controller;

  /// 剧集名，用在未选中时的标题。
  final String title;

  /// 画面规格，如「9:16 · 1080P · 24 fps」。
  final String spec;
  @override
  Widget build(BuildContext context) {
    final clip = controller.session.selected;
    final doc = controller.doc;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.lg,
        0,
        RevericSpacing.lg,
        RevericSpacing.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: clip == null
            ? _overview(context, doc)
            : _clip(context, doc, clip),
      ),
    );
  }

  List<Widget> _overview(BuildContext context, EditingDocument doc) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    Widget key(String keyLabel, String action) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: colors.surfaceContainer,
            border: Border.all(color: colors.borderInput),
            borderRadius: BorderRadius.circular(RevericRadius.small),
          ),
          child: Text(
            keyLabel,
            style: typo.uiTinySemibold.copyWith(
              color: colors.textSecondary,
              fontSize: 10.5,
            ),
          ),
        ),
        const SizedBox(width: 5),
        Text(action, style: typo.uiTiny.copyWith(color: colors.textMuted)),
      ],
    );
    Widget metaRow(String label, Widget value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Text(label, style: typo.uiSmall.copyWith(color: colors.textMuted)),
          const SizedBox(width: RevericSpacing.md),
          Expanded(
            child: Align(alignment: Alignment.centerRight, child: value),
          ),
        ],
      ),
    );
    return [
      _Head(
        icon: RevericIcons.film_slate,
        title: context.t(
          LocaleKeys.editingOverviewTitle,
          namedArgs: {'episode': title},
        ),
        subtitle: context.t(LocaleKeys.editingSelectHint),
      ),
      const SizedBox(height: RevericSpacing.xs),
      metaRow(
        context.t(LocaleKeys.editingDuration),
        Text(
          editingTimecode(doc.totalFrames, doc.fps),
          style: typo.mono.copyWith(
            fontSize: 12,
            color: colors.textPrimary,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
      metaRow(
        context.t(LocaleKeys.editingPicture),
        Text(
          spec,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: typo.uiSmall.copyWith(color: colors.textPrimary),
        ),
      ),
      metaRow(
        context.t(LocaleKeys.editingTracks),
        Text(
          context.t(
            LocaleKeys.editingTrackSummary,
            namedArgs: {
              'tracks': '${doc.tracks.length}',
              'clips': '${doc.clips.length}',
            },
          ),
          style: typo.uiSmall.copyWith(
            color: colors.textPrimary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
      if (!controller.readOnly)
        RevericSegmentedControl<int>(
          selected: doc.fps,
          segments: [
            for (final fps in editingFrameRates)
              RevericSegment(value: fps, label: '$fps'),
          ],
          onChanged: (fps) => editingRun(
            context,
            () => controller.session.commit(
              EditingCommands.setFrameRate(doc, fps),
            ),
          ),
        ),
      const SizedBox(height: RevericSpacing.md),
      Text(
        context.t(LocaleKeys.commonPreview),
        style: typo.uiSmall.copyWith(color: colors.textMuted),
      ),
      const SizedBox(height: RevericSpacing.xs),
      ValueListenableBuilder<int>(
        valueListenable: controller.previewResolution,
        builder: (_, resolution, _) => RevericSegmentedControl<int>(
          selected: resolution,
          segments: [
            for (final height in [480, 720, 1080])
              RevericSegment(value: height, label: '${height}p'),
          ],
          onChanged: (v) => controller.previewResolution.value = v,
        ),
      ),
      for (final range in doc.effects) ...[
        Text(
          '${editingTimecode(range.startFrame, doc.fps)} – ${editingTimecode(range.endFrame, doc.fps)}',
          style: typo.mono,
        ),
        EditingScriptControls(
          key: ValueKey(range.id),
          library: controller.session.projects.composeLibrary,
          binding: range.compose,
          onCommit: controller.readOnly
              ? null
              : (next) => controller.session.commit(
                  doc.copyWith(
                    effects: [
                      for (final e in doc.effects)
                        if (e.id != range.id)
                          e
                        else
                          EditingRangeEffect(
                            id: e.id,
                            startFrame: e.startFrame,
                            durationFrames: e.durationFrames,
                            compose: next,
                          ),
                    ],
                  ),
                ),
        ),
      ],
      Container(
        margin: const EdgeInsets.only(top: RevericSpacing.md),
        padding: const EdgeInsets.only(top: RevericSpacing.md),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.borderSubtle)),
        ),
        child: Wrap(
          spacing: RevericSpacing.lg,
          runSpacing: RevericSpacing.sm,
          children: [
            key(
              context.t(LocaleKeys.editingKeySpace),
              context.t(LocaleKeys.commonPlay),
            ),
            if (!controller.readOnly) ...[
              key('S', context.t(LocaleKeys.editingSplit)),
              key('⌫', context.t(LocaleKeys.commonDelete)),
              key(
                Platform.isMacOS ? '⌘Z' : 'Ctrl+Z',
                context.t(LocaleKeys.editingUndo),
              ),
            ],
          ],
        ),
      ),
    ];
  }

  List<Widget> _clip(BuildContext context, EditingDocument doc, EditingClip c) {
    final track = doc.track(c.trackId);
    final content = c.content;
    final locked = track.locked || controller.readOnly;
    void set(EditingClip next) => editingRun(
      context,
      () => controller.session.commit(EditingCommands.update(doc, next)),
    );
    void setContent(EditingContent next) => set(c.copyWith(content: next));
    String db(double v) => '${v > 0 ? '+' : ''}${v.round()} dB';
    String secs(double v) => '${v.toStringAsFixed(1)}s';
    int frames(double seconds) => (seconds * doc.fps).round();
    double seconds(int frames) => frames / doc.fps;
    final head = _Head(
      icon: editingTrackIcon(track),
      accentColor: editingRoleColor(RevericTheme.colorsOf(context), track.role),
      title: content is EditingTextContent
          ? context.t(
              content.style == 'title'
                  ? LocaleKeys.editingStyleTitle
                  : LocaleKeys.editingStyleSubtitle,
            )
          : editingClipLabel(controller, c),
      subtitle: context.t(
        LocaleKeys.editingClipPosition,
        namedArgs: {
          'track':
              '${editingTrackName(context, track)} ${editingTrackCode(track)}',
          'time': editingTimecode(c.startFrame, doc.fps),
          'seconds': editingDurationLabel(c.durationFrames, doc.fps),
        },
      ),
    );
    Widget fade(
      String label,
      int value,
      double cap,
      EditingClip Function(int) apply,
    ) {
      final max = math.min(cap, seconds(c.durationFrames) / 2);
      return _Row(
        label: label,
        child: _Range(
          value: math.min(seconds(value), max),
          min: 0,
          max: max,
          step: .1,
          format: secs,
          onCommit: locked ? null : (v) => set(apply(frames(v))),
        ),
      );
    }

    /// 九宫格按锚点贴边摆放，水平、垂直滑块再微调锚点所在的画面坐标。
    List<Widget> placement(
      EditingTransform t,
      double edgeY,
      void Function(EditingTransform) apply,
    ) {
      String percent(double v) => '${v.round()}%';
      return [
        _Row(
          label: context.t(LocaleKeys.editingPosition),
          child: _AnchorGrid(
            anchorX: t.anchorX,
            anchorY: t.anchorY,
            onSelect: locked
                ? null
                : (ax, ay) => apply(
                    t.copyWith(
                      anchorX: ax,
                      anchorY: ay,
                      x: .06 + ax * .88,
                      y: edgeY + ay * (1 - 2 * edgeY),
                    ),
                  ),
          ),
        ),
        _Row(
          label: context.t(LocaleKeys.editingHorizontal),
          child: _Range(
            value: t.x * 100,
            min: 0,
            max: 100,
            step: 1,
            format: percent,
            onCommit: locked ? null : (v) => apply(t.copyWith(x: v / 100)),
          ),
        ),
        _Row(
          label: context.t(LocaleKeys.editingVertical),
          child: _Range(
            value: t.y * 100,
            min: 0,
            max: 100,
            step: 1,
            format: percent,
            onCommit: locked ? null : (v) => apply(t.copyWith(y: v / 100)),
          ),
        ),
      ];
    }

    Widget opacity(double value, void Function(double) apply) => _Row(
      label: context.t(LocaleKeys.editingOpacity),
      child: _Range(
        value: value * 100,
        min: 0,
        max: 100,
        step: 1,
        format: (v) => '${v.round()}%',
        onCommit: locked ? null : (v) => apply(v / 100),
      ),
    );

    void updateJoin(EditingTransition join, Map<String, dynamic> fields) =>
        editingRun(
          context,
          () => controller.session.commit(
            EditingCommands.setTransition(
              doc,
              EditingTransition.fromJson({...join.toJson(), ...fields}),
            ),
          ),
        );
    final bindings = <Widget>[
      for (final (i, ref) in c.effects.indexed)
        EditingScriptControls(
          key: ValueKey((c.id, i)),
          library: controller.session.projects.composeLibrary,
          binding: ref,
          onCommit: locked
              ? null
              : (next) => set(c.copyWith(effects: [...c.effects]..[i] = next)),
        ),
      for (final join in doc.transitions.where(
        (t) => t.fromClipId == c.id,
      )) ...[
        Text(
          '${join.type} · ${editingDurationLabel(join.durationFrames, doc.fps)}',
          style: RevericTheme.typographyOf(context).uiSmall,
        ),
        _Row(
          label: context.t(LocaleKeys.editingTransitionTime),
          child: RevericSegmentedControl<String>(
            selected: join.timeMode,
            segments: [
              RevericSegment(
                value: 'handles',
                label: context.t(LocaleKeys.editingTransitionHandles),
              ),
              RevericSegment(
                value: 'overlap',
                label: context.t(LocaleKeys.editingTransitionOverlap),
              ),
              RevericSegment(
                value: 'freeze',
                label: context.t(LocaleKeys.editingTransitionFreeze),
              ),
            ],
            onChanged: (mode) {
              if (!locked && mode != join.timeMode) {
                updateJoin(join, {'time_mode': mode});
              }
            },
          ),
        ),
        _Row(
          label: context.t(LocaleKeys.editingDuration),
          child: _Range(
            min: 2,
            max: math.max(join.durationFrames, doc.fps * 3).toDouble(),
            step: 1,
            value: join.durationFrames.toDouble(),
            format: (v) => secs(v / doc.fps),
            onCommit: locked
                ? null
                : (v) => updateJoin(join, {'duration_frames': v.round()}),
          ),
        ),
        _Row(
          label: context.t(LocaleKeys.editingCrossfade),
          child: Align(
            alignment: Alignment.centerLeft,
            child: RevericCheckbox(
              value: join.audioCrossfade,
              semanticLabel: context.t(LocaleKeys.editingCrossfade),
              onChanged: locked
                  ? null
                  : (enabled) => updateJoin(join, {'audio_crossfade': enabled}),
            ),
          ),
        ),
        if (join.compose case final ref?)
          EditingScriptControls(
            key: ValueKey(join.id),
            library: controller.session.projects.composeLibrary,
            binding: ref,
            onCommit: locked
                ? null
                : (next) => updateJoin(join, {'compose': next.toJson()}),
          ),
        if (!locked)
          RevericButton.text(
            label: context.t(LocaleKeys.editingRemoveTransition),
            size: RevericButtonSize.compact,
            onPressed: () => editingRun(
              context,
              () => controller.session.commit(
                EditingCommands.removeTransition(doc, join.id),
              ),
            ),
          ),
      ],
    ];
    if (content is EditingTextContent) {
      return [
        head,
        ...bindings,
        _TextField(
          key: ValueKey('text:${c.id}'),
          label: context.t(LocaleKeys.editingText),
          value: content.text,
          enabled: !locked,
          onCommit: (text) => setContent(content.copyWith(text: text)),
        ),
        _Row(
          label: context.t(LocaleKeys.editingStyle),
          child: RevericSegmentedControl<String>(
            selected: content.style,
            segments: [
              RevericSegment(
                value: 'subtitle',
                label: context.t(LocaleKeys.editingStyleSubtitle),
              ),
              RevericSegment(
                value: 'title',
                label: context.t(LocaleKeys.editingStyleTitle),
              ),
            ],
            onChanged: (v) =>
                locked ? null : setContent(content.copyWith(style: v)),
          ),
        ),
        _Row(
          label: context.t(LocaleKeys.editingSize),
          child: _Range(
            value: content.transform.scale * 100,
            min: 20,
            max: 400,
            step: 5,
            format: (v) => '${v.round()}%',
            onCommit: locked
                ? null
                : (v) => setContent(
                    content.copyWith(
                      transform: content.transform.copyWith(scale: v / 100),
                    ),
                  ),
          ),
        ),
        opacity(
          content.opacity,
          (v) => setContent(content.copyWith(opacity: v)),
        ),
        ...placement(
          content.transform,
          .09,
          (t) => setContent(content.copyWith(transform: t)),
        ),
      ];
    }

    final media = content as EditingSourceContent;
    final source = media.source;
    final used = source.mediaType == 'image'
        ? null
        : context.t(
            LocaleKeys.editingSourceRange,
            namedArgs: {
              'from': secs(media.sourceInUs / 1000000),
              'to': secs(c.sourceEndUsAt(doc.fps)! / 1000000),
              'total': secs(source.durationUs / 1000000),
            },
          );
    final volume = _Row(
      label: context.t(
        track.kind == 'audio'
            ? LocaleKeys.editingVolume
            : LocaleKeys.editingOriginalSound,
      ),
      hint: track.kind == 'video' && !source.hasAudio
          ? context.t(LocaleKeys.editingNoSound)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Range(
            value: media.gainDb.clamp(-30, 6),
            min: -30,
            max: 6,
            step: 1,
            format: db,
            onCommit: locked || (track.kind == 'video' && !source.hasAudio)
                ? null
                : (v) => setContent(media.copyWith(gainDb: v)),
          ),
          if (!controller.readOnly &&
              media is EditingVideoContent &&
              source.mediaType == "video" &&
              source.hasAudio &&
              !media.audioDetached)
            RevericButton.text(
              key: const ValueKey('editing-detach-audio'),
              label: context.t(LocaleKeys.editingDetachAudio),
              size: RevericButtonSize.compact,
              onPressed: locked
                  ? null
                  : () => editingRun(
                      context,
                      () => controller.session.commit(
                        EditingCommands.extractAudio(doc, c.id),
                      ),
                    ),
            ),
        ],
      ),
    );
    final sourceRow = _SourceRow(
      controller: controller,
      source: source,
      name: c.name.isEmpty ? controller.sourceName(source) : c.name,
      detail: used,
    );
    final speed = source.mediaType == 'image'
        ? null
        : _Row(
            label: context.t(LocaleKeys.editingSpeed),
            child: _Range(
              value: media.speed,
              min: EditingSourceContent.minSpeed,
              max: EditingSourceContent.maxSpeed,
              step: .05,
              format: editingSpeedLabel,
              onCommit: locked
                  ? null
                  : (v) => editingRun(
                      context,
                      () => controller.session.commit(
                        EditingCommands.retime(
                          doc,
                          c.id,
                          (v * 100).round() / 100,
                        ),
                      ),
                    ),
            ),
          );
    if (media is EditingAudioContent) {
      return [
        head,
        sourceRow,
        ?speed,
        volume,
        fade(
          context.t(LocaleKeys.editingFadeIn),
          media.fadeInFrames,
          5,
          (f) => c.copyWith(content: media.copyWith(fadeInFrames: f)),
        ),
        fade(
          context.t(LocaleKeys.editingFadeOut),
          media.fadeOutFrames,
          5,
          (f) => c.copyWith(content: media.copyWith(fadeOutFrames: f)),
        ),
      ];
    }
    final video = media as EditingVideoContent;
    return [
      head,
      sourceRow,
      if (c.origin case final link? when link.type == 'timeline')
        Text(
          context.t(
            link.follow
                ? LocaleKeys.editingNestLatest
                : LocaleKeys.editingNestFixed,
          ),
        ),
      if (source.mediaType == 'video' &&
          c.origin?.type != 'timeline' &&
          controller.session.projects is EditingService &&
          TrackingOrchestrator.supported)
        RevericButton.secondary(
          label: context.t(LocaleKeys.productionSubjectTitle),
          onPressed: locked
              ? null
              : () => editingRun(context, () async {
                  final session = controller.session;
                  final projects = session.projects as EditingService;
                  final release = session.retain();
                  try {
                    final path = projects.library.resolvePath(
                      await projects.sourcePath(source.assetId),
                    );
                    if (!context.mounted) {
                      return;
                    }
                    final choice = await showSubjectDialog(
                      context,
                      input: path,
                      ffmpeg: FfmpegRunner(),
                      transparent: true,
                    );
                    if (choice == null || !context.mounted) {
                      return;
                    }
                    final next = await showSubjectProgress<EditingDocument>(
                      context,
                      choice,
                      (operation, token) => applySubjectEffect(
                        projects,
                        doc,
                        c.id,
                        operation.effect,
                        token,
                        keys: operation.keys,
                        progress: operation.progress,
                      ),
                    );
                    if (next == null || !context.mounted) {
                      return;
                    }
                    if (session.document != doc || session.commandBusy) {
                      throw const EditingConflict();
                    }
                    session.commit(next);
                  } finally {
                    release();
                  }
                }),
        ),
      if (video.subject != null)
        RevericButton.text(
          label: context.t(LocaleKeys.productionSubjectClear),
          onPressed: locked
              ? null
              : () => setContent(video.copyWith(subject: null)),
        ),
      ?speed,
      if (source.mediaType != 'image' && !video.audioDetached) volume,
      if (video.compose case final ref?)
        EditingScriptControls(
          key: ValueKey(c.id),
          library: controller.session.projects.composeLibrary,
          binding: ref,
          onCommit: locked
              ? null
              : (next) => setContent(video.copyWith(compose: next)),
        ),
      ...bindings,
      opacity(video.opacity, (v) => setContent(video.copyWith(opacity: v))),
      _Row(
        label: context.t(LocaleKeys.editingSize),
        child: _Range(
          value: video.transform.scale * 100,
          min: 20,
          max: 400,
          step: 1,
          format: (v) => v.round() == 100
              ? context.t(LocaleKeys.editingFill)
              : '${v.round()}%',
          onCommit: locked
              ? null
              : (v) => setContent(
                  video.copyWith(
                    transform: video.transform.copyWith(scale: v / 100),
                  ),
                ),
        ),
      ),
      _Row(
        label: context.t(LocaleKeys.editingRotate),
        child: _Range(
          value: (video.transform.rotationDeg + 180) % 360 - 180,
          min: -180,
          max: 180,
          step: 1,
          format: (v) => '${v.round()}°',
          onCommit: locked
              ? null
              : (value) => setContent(
                  video.copyWith(
                    transform: video.transform.copyWith(rotationDeg: value),
                  ),
                ),
        ),
      ),
      ...placement(
        video.transform,
        .06,
        (t) => setContent(video.copyWith(transform: t)),
      ),
      fade(
        context.t(LocaleKeys.editingFadeIn),
        media.fadeInFrames,
        3,
        (f) => c.copyWith(content: media.copyWith(fadeInFrames: f)),
      ),
      fade(
        context.t(LocaleKeys.editingFadeOut),
        media.fadeOutFrames,
        3,
        (f) => c.copyWith(content: media.copyWith(fadeOutFrames: f)),
      ),
      if (track.main && !controller.readOnly)
        Padding(
          padding: const EdgeInsets.only(top: RevericSpacing.md),
          child: Align(
            alignment: Alignment.centerLeft,
            child: RevericButton.secondary(
              icon: RevericIcons.arrows_clockwise,
              label: context.t(LocaleKeys.editingReplace),
              size: RevericButtonSize.compact,
              onPressed: locked ? null : () => controller.startReplace(c.id),
            ),
          ),
        ),
    ];
  }
}

class _Head extends StatelessWidget {
  const _Head({
    required this.title,
    required this.subtitle,
    this.icon,
    this.accentColor,
  });
  final String title, subtitle;
  final String? icon;
  final Color? accentColor;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final tint = accentColor;
    return Container(
      padding: const EdgeInsets.only(
        top: RevericSpacing.md,
        bottom: RevericSpacing.md,
      ),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.borderSubtle)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Container(
              width: 28,
              height: 28,
              margin: const EdgeInsets.only(top: 1, right: RevericSpacing.sm),
              decoration: BoxDecoration(
                color: tint == null
                    ? colors.surfaceContainer
                    : Color.lerp(
                        colors.surface,
                        tint,
                        colors.isDark ? .22 : .14,
                      ),
                border: Border.all(
                  color: tint == null
                      ? colors.borderSubtle
                      : Color.lerp(
                          colors.surface,
                          tint,
                          colors.isDark ? .45 : .32,
                        )!,
                ),
                borderRadius: BorderRadius.circular(RevericRadius.medium),
              ),
              child: Center(
                child: RevericIcon(
                  icon!,
                  size: 14,
                  color: tint == null
                      ? colors.textSecondary
                      : Color.lerp(
                          colors.textPrimary,
                          tint,
                          colors.isDark ? .25 : .4,
                        ),
                ),
              ),
            ),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: typo.uiTiny.copyWith(color: colors.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 一行属性：左侧 64px 标签，右侧控件，可带一行提示。
class _Row extends StatelessWidget {
  const _Row({required this.label, required this.child, this.hint});
  final String label;
  final Widget child;
  final String? hint;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: RevericSpacing.sm),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.borderSubtle)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 64,
                child: Text(
                  label,
                  style: typo.uiSmall.copyWith(color: colors.textMuted),
                ),
              ),
              const SizedBox(width: RevericSpacing.md),
              Expanded(
                child: Align(alignment: Alignment.centerLeft, child: child),
              ),
            ],
          ),
          if (hint != null)
            Padding(
              padding: const EdgeInsets.only(left: 64 + RevericSpacing.md),
              child: Text(
                hint!,
                style: typo.uiTiny.copyWith(color: colors.textSubtle),
              ),
            ),
        ],
      ),
    );
  }
}

/// 锚点九宫格：选中格对应图层框上落在画面坐标处的那个点。
class _AnchorGrid extends StatelessWidget {
  const _AnchorGrid({
    required this.anchorX,
    required this.anchorY,
    required this.onSelect,
  });
  final double anchorX, anchorY;
  final void Function(double anchorX, double anchorY)? onSelect;
  static const _labels = [
    [
      LocaleKeys.editingPositionTopLeft,
      LocaleKeys.editingPositionTop,
      LocaleKeys.editingPositionTopRight,
    ],
    [
      LocaleKeys.editingPositionLeft,
      LocaleKeys.editingPositionCenter,
      LocaleKeys.editingPositionRight,
    ],
    [
      LocaleKeys.editingPositionBottomLeft,
      LocaleKeys.editingPositionBottom,
      LocaleKeys.editingPositionBottomRight,
    ],
  ];
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    Widget cell(int row, int column) {
      final ax = column / 2, ay = row / 2;
      final selected = ax == anchorX && ay == anchorY;
      return Tooltip(
        message: context.t(_labels[row][column]),
        child: InkWell(
          key: ValueKey('editing-anchor-$column-$row'),
          onTap: onSelect == null ? null : () => onSelect!(ax, ay),
          borderRadius: BorderRadius.circular(RevericRadius.small),
          child: SizedBox.square(
            dimension: 20,
            child: Center(
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: selected ? colors.accent : colors.surfaceContainerHigh,
                  border: Border.all(
                    color: selected ? colors.accent : colors.borderInput,
                  ),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        border: Border.all(color: colors.borderInput),
        borderRadius: BorderRadius.circular(RevericRadius.small),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var row = 0; row < 3; row++)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var column = 0; column < 3; column++) cell(row, column),
              ],
            ),
        ],
      ),
    );
  }
}

/// 滑块：拖动只改本地显示，松手提交一次（一次拖动 = 一步撤销）。
class _Range extends HookWidget {
  const _Range({
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.format,
    required this.onCommit,
  });
  final double value, min, max, step;
  final String Function(double) format;
  final ValueChanged<double>? onCommit;
  @override
  Widget build(BuildContext context) {
    final draft = useState(value);
    useEffect(() {
      draft.value = value;
      return null;
    }, [value]);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final divisions = max <= min ? null : ((max - min) / step).round();
    return Row(
      children: [
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              overlayShape: SliderComponentShape.noOverlay,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              trackHeight: 2.5,
              activeTrackColor: colors.accent,
              inactiveTrackColor: colors.borderInput,
              thumbColor: colors.accent,
            ),
            child: Slider(
              value: draft.value.clamp(min, math.max(min, max)),
              min: min,
              max: math.max(min + .001, max),
              divisions: divisions == null || divisions < 1 ? null : divisions,
              onChanged: onCommit == null || max <= min
                  ? null
                  : (v) => draft.value = v,
              onChangeEnd: onCommit == null || max <= min
                  ? null
                  : (v) {
                      if (v != value) {
                        onCommit!(v);
                      }
                    },
            ),
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(
            format(draft.value),
            textAlign: TextAlign.right,
            style: typo.mono.copyWith(
              fontSize: 11,
              color: colors.textSecondary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

/// 字幕文字：输入期间只改本地 controller，失焦或回车时提交一次。
class _TextField extends HookWidget {
  const _TextField({
    super.key,
    required this.label,
    required this.value,
    required this.enabled,
    required this.onCommit,
  });
  final String label, value;
  final bool enabled;
  final ValueChanged<String> onCommit;
  @override
  Widget build(BuildContext context) {
    final controller = useTextEditingController(text: value);
    final focus = useFocusNode();
    void submit() {
      if (controller.text != value) {
        onCommit(controller.text);
      }
    }

    useEffect(() {
      void listener() {
        if (!focus.hasFocus) {
          submit();
        }
      }

      focus.addListener(listener);
      return () => focus.removeListener(listener);
    }, [focus, value]);
    useEffect(() {
      if (!focus.hasFocus && controller.text != value) {
        controller.text = value;
      }
      return null;
    }, [value]);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: RevericSpacing.sm),
      child: RevericTextField(
        controller: controller,
        focusNode: focus,
        label: label,
        enabled: enabled,
        multiline: true,
        minLines: 3,
        maxLines: 6,
        autocorrect: false,
      ),
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    required this.controller,
    required this.source,
    required this.name,
    required this.detail,
  });
  final EditingController controller;
  final EditingSource source;
  final String name;
  final String? detail;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: RevericSpacing.md),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.borderSubtle)),
      ),
      child: Row(
        children: [
          EditingMediaThumb(
            asset: controller.sources[source.assetId],
            type: source.mediaType,
            size: const Size(30, 40),
          ),
          const SizedBox(width: RevericSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiSmallSemibold.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
                if (detail != null)
                  Text(
                    detail!,
                    style: typo.uiTiny.copyWith(color: colors.textMuted),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 素材缩略：图片读文件，视频和音频画类型图标。
class EditingMediaThumb extends StatelessWidget {
  const EditingMediaThumb({
    super.key,
    required this.asset,
    required this.type,
    required this.size,
  });
  final LibraryAsset? asset;
  final String type;
  final Size size;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(RevericRadius.small),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(RevericRadius.small - 1),
        child: SizedBox.fromSize(
          size: size,
          child: type == 'image' && asset != null
              ? AssetLibraryThumbnail(asset: asset!)
              : ColoredBox(
                  color: colors.surfaceDim,
                  child: Center(
                    child: RevericIcon(
                      switch (type) {
                        'video' => RevericIcons.movie_outlined,
                        'audio' => RevericIcons.waveform,
                        _ => RevericIcons.image_outlined,
                      },
                      size: 14,
                      color: colors.textMuted,
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
