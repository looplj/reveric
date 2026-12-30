// 职责: 只读查看电脑上保存的剪辑时间线，定位片段、播放源素材或合成预览。
// 关联文件:
//   lib/shared/providers/remote_previews.dart
//   lib/mobile/features/production/remote_preview.dart
//   lib/mobile/widgets/production_media_preview.dart
//   lib/shared/widgets/editing/support.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import 'dart:typed_data';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/editing/document.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/remote_access_providers.dart';
import '../../../shared/providers/remote_previews.dart';
import '../../../shared/services/remote_access/media.dart';
import '../../../shared/services/remote_access/previews.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/editing/support.dart';
import '../../widgets/production_media_preview.dart';
import '../production/remote_preview.dart';

class RemoteEditingPage extends HookConsumerWidget {
  const RemoteEditingPage({
    super.key,
    required this.target,
    required this.canvasId,
  });
  final EditingRef target;
  final String canvasId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final project = PreviewTarget(
      canvas: (work: target.work, canvasId: canvasId),
      id: target.editingId,
    );
    final state = ref.watch(editingPreviewDocumentProvider(project));
    final position = useState(0);
    final preview = useState(0);
    final pending = useRef<Future<Uint8List>?>(null);

    // 时间码随点击更新。电脑合成期间只记住最后位置，完成后再取这一帧。
    void seek(int value) {
      position.value = value;
      if (pending.value == null) {
        preview.value = value;
      }
    }

    void reading(Future<Uint8List> request) {
      pending.value = request;
      request.whenComplete(() {
        if (context.mounted && pending.value == request) {
          pending.value = null;
          preview.value = position.value;
        }
      }).ignore();
    }

    final title = state.value?.title ?? '';
    return RemotePreviewScaffold(
      title: title.isEmpty ? context.t(LocaleKeys.editingTitle) : title,
      child: state.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => Center(
          child: RevericPlaceholder.error(
            title: context.t(LocaleKeys.commonLoadFailed),
          ),
        ),
        data: (snapshot) {
          final doc = snapshot.document;
          final total = doc.totalFrames;
          if (total == 0) {
            return Center(
              child: RevericPlaceholder.empty(
                icon: RevericIcons.movie_outlined,
                title: context.t(LocaleKeys.productionNoClips),
              ),
            );
          }
          final frame = position.value.clamp(0, total - 1);
          return RemoteFramePreview(
            fps: doc.fps,
            image: RemoteImage(
              ref.watch(remoteClientProvider(target.work.source)),
              editingFrame,
              {
                ...previewArgs(project),
                'version': snapshot.version,
                'frame': preview.value.clamp(0, total - 1),
              },
              onRead: reading,
            ),
            frame: (current: frame, last: total - 1),
            onSeek: seek,
            onPlay: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => _Movie(
                  request: (target: project, version: snapshot.version),
                  start: frame,
                  fps: doc.fps,
                ),
              ),
            ),
            details: _Tracks(
              work: target.work,
              document: doc,
              frame: frame,
              onSeek: seek,
            ),
          );
        },
      ),
    );
  }
}

class _Movie extends ConsumerWidget {
  const _Movie({required this.request, required this.start, required this.fps});
  final EditingPlayback request;
  final int start, fps;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(editingPlaybackProvider(request));
    final uri = state.value;
    if (uri != null) {
      return MobileProductionMediaPage(
        key: ValueKey(uri),
        source: (
          path: uri.toString(),
          type: 'video',
          origin: PreviewOrigin.proxy,
          startAt: Duration(microseconds: editingMicroseconds(start, fps)),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(context.t(LocaleKeys.commonPreview))),
      body: Center(
        child: state.hasError
            ? RevericPlaceholder.error(
                title: context.t(LocaleKeys.editingRenderFailed),
                compact: true,
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                spacing: RevericSpacing.lg,
                children: [
                  const CircularProgressIndicator(),
                  Text(context.t(LocaleKeys.productionPreviewLoading)),
                ],
              ),
      ),
    );
  }
}

class _Tracks extends HookWidget {
  const _Tracks({
    required this.work,
    required this.document,
    required this.frame,
    required this.onSeek,
  });
  final WorkRef work;
  final EditingDocument document;
  final int frame;
  final ValueChanged<int> onSeek;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final tracks = useMemoized(() => document.timelineTracks, [document]);
    final byTrack = useMemoized(() {
      final groups = <String, List<EditingClip>>{};
      for (final clip in document.clips) {
        (groups[clip.trackId] ??= []).add(clip);
      }
      for (final clips in groups.values) {
        clips.sort((a, b) => a.startFrame.compareTo(b.startFrame));
      }
      return groups;
    }, [document]);
    final selected = useState<String?>(null);
    final track =
        tracks.where((t) => t.id == selected.value).firstOrNull ??
        document.mainTrack;
    final clips = byTrack[track.id] ?? const <EditingClip>[];
    final total = document.totalFrames;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.md),
      children: [
        Text(
          '${context.t(LocaleKeys.editingTracks)}  ·  ${document.ratio}  ·  ${editingTimecode(total, document.fps)}',
          style: typo.uiSemibold,
        ),
        for (final row in tracks)
          InkWell(
            onTap: () => selected.value = row.id,
            child: SizedBox(
              height: RevericSizes.buttonHeight,
              child: Row(
                children: [
                  RevericIcon(
                    editingTrackIcon(row),
                    size: RevericSizes.buttonIconSize,
                    color: row == track ? colors.accent : colors.textSecondary,
                  ),
                  const SizedBox(width: RevericSpacing.xs),
                  Text(
                    editingTrackCode(row),
                    style: row == track ? typo.uiSemibold : typo.uiSmall,
                  ),
                  const SizedBox(width: RevericSpacing.sm),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final scale = box.maxWidth / total;
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (tap) {
                            selected.value = row.id;
                            onSeek(
                              (tap.localPosition.dx / scale).floor().clamp(
                                0,
                                total - 1,
                              ),
                            );
                          },
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: RevericSpacing.xs,
                                ),
                                child: ColoredBox(
                                  color: colors.surfaceContainer,
                                ),
                              ),
                              for (final c
                                  in byTrack[row.id] ?? const <EditingClip>[])
                                Positioned(
                                  left: c.startFrame * scale,
                                  width: c.durationFrames * scale,
                                  top: RevericSpacing.xs,
                                  bottom: RevericSpacing.xs,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      border: Border.all(color: colors.canvas),
                                      borderRadius: BorderRadius.circular(
                                        RevericRadius.small,
                                      ),
                                      color: editingRoleColor(colors, row.role)
                                          .withValues(
                                            alpha: (row.hidden || row.muted)
                                                ? 0.25
                                                : 0.8,
                                          ),
                                    ),
                                  ),
                                ),
                              Positioned(
                                left: frame * scale,
                                top: 0,
                                bottom: 0,
                                width: 2,
                                child: ColoredBox(color: colors.accent),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        const Divider(),
        Text(editingTrackName(context, track), style: typo.uiSemibold),
        if (clips.isEmpty)
          Text(context.t(LocaleKeys.productionNoClips), style: typo.uiSmall),
        for (final clip in clips)
          ListTile(
            contentPadding: EdgeInsets.zero,
            selected: frame >= clip.startFrame && frame < clip.endFrame,
            title: Text(
              switch (clip.content) {
                EditingTextContent(:final text) => text,
                EditingSourceContent(:final source) =>
                  clip.name.isEmpty ? source.assetId : clip.name,
              },
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${editingTimecode(clip.startFrame, document.fps)} – ${editingTimecode(clip.endFrame, document.fps)}',
            ),
            onTap: () => onSeek(clip.startFrame),
            trailing:
                clip.media != null && clip.media!.source.mediaType != "compose"
                ? RevericIconButton(
                    icon: RevericIcons.play_circle_outline,
                    tooltip: context.t(LocaleKeys.commonPreview),
                    onPressed: () {
                      final source = clip.content as EditingSourceContent;
                      final offset =
                          frame >= clip.startFrame && frame < clip.endFrame
                          ? frame - clip.startFrame
                          : 0;
                      Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => MobileAssetPreviewPage(
                            work: work,
                            asset: (
                              source: work.source,
                              assetId: source.source.assetId,
                            ),
                            startAt: Duration(
                              microseconds: source.sourceUsAt(
                                offset,
                                document.fps,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  )
                : null,
          ),
      ],
    );
  }
}
