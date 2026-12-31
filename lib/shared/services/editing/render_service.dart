// 职责: 为剪辑时间线提供实时播放、文件渲染、单帧及音频检查。
// 关联文件:
//   lib/shared/models/editing/document.dart
//   lib/shared/services/editing/service.dart
//   lib/shared/services/production/ffmpeg_runner.dart
//   lib/shared/services/editing/render_task.dart
//   lib/shared/services/editing/timeline_evaluator.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md
//   .agents/rules/service-naming.md
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data' show Float32List;
import 'dart:ui' as ui;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../../logger/app_logger.dart';
import '../../utils/random_id.dart';
import '../../models/editing/document.dart';
import '../../models/production/settings.dart';
import '../../models/production/media.dart';
import '../compose/canvas_renderer.dart';
import '../compose/draw_list.dart';
import '../compose/frame_decoder.dart';
import '../compose/video_encoder.dart';
import '../production/runtime.dart';
import '../production/ffmpeg_runner.dart';
import '../production/media_service.dart';
import '../production/contact_sheet.dart';
import '../production/audio_inspection.dart';
import '../production/frame_capture.dart';
import '../remote_access/playback.dart' show RemoteMediaProxy;
import 'service.dart';
import 'auto_mix.dart';
import 'disk_space.dart';
import 'compose_bridge.dart';
import 'compose_sources.dart';
import 'timeline_evaluator.dart';

part 'render_task.dart';
part 'live_preview.dart';

final _log = AppLogger.forModule('EditingRender');

typedef _BlockRange = ({
  int start,
  int count,
  (int, int) size,
  String subtitles,
});

typedef EditingProgress = void Function(String stage, double progress);

enum EditingWatermarkCorner { top_left, top_right, bottom_left, bottom_right }

/// 字幕轨的导出方式：烧录进画面、另存 SRT（标题仍烧录）、不导出。普通文字轨总是烧录。
abstract final class EditingSubtitles {
  static const burn = 'burn';
  static const srt = 'srt';
  static const none = 'none';
}

enum EditingRenderPart {
  video('video.mp4'),
  audio('audio.f32');

  const EditingRenderPart(this.filename);
  final String filename;
}

class EditingInsufficientSpace implements Exception {
  const EditingInsufficientSpace();
}

/// 一次工作台预览或独立任务使用一条渲染队列。调用方持有并释放生成的媒体。
abstract interface class EditingRenderer {
  Future<EditingLivePreview> openPreview(
    EditingDocument document,
    int start, {
    int resolution = 480,
  });
  Future<void> get whenIdle;
  Future<void> dispose();

  Future<Uint8List> sourceFrame(
    File input,
    MediaCancellation cancellation, {
    required int timestampUs,
  });

  Future<EncodedMedia> render(
    EditingDocument document, {
    required MediaCancellation cancellation,
    required EditingProgress progress,
    String resolution = ProductionSettings.defaultResolution,
    String subtitles = EditingSubtitles.burn,
    String videoCodec = 'h264',
    EditingWatermarkCorner? watermark,
    bool preview = false,
  });

  Future<Uint8List> firstFrame(
    EditingDocument document, {
    required MediaCancellation cancellation,
  });

  Future<Uint8List> frameAt(
    EditingDocument document,
    int frame, {
    required MediaCancellation cancellation,
    String resolution = '720p',
  });

  Future<({InspectionAudio mix, List<Map<String, dynamic>> clips})>
  inspectAudio(
    EditingDocument document,
    int start,
    int end, {
    String? clipId,
    required MediaCancellation cancellation,
  });

  Future<Uint8List> previewAudio(
    EditingDocument document,
    int start,
    int end, {
    String? soloClipId,
    required MediaCancellation cancellation,
  });

  Future<ContactSheet> frames(
    EditingDocument document,
    List<int> frames, {
    required MediaCancellation cancellation,
    required EditingProgress progress,
  });
}

typedef _OpenEncoder =
    Future<ComposeVideoEncoder> Function(
      File output,
      (int, int) size,
      int fps,
      int crf,
      MediaCancellation token,
    );

class EditingRenderService implements EditingRenderer {
  EditingRenderService(this.projects, this.runner) : _openEncoder = null;
  @visibleForTesting
  EditingRenderService.withEncoder(
    this.projects,
    this.runner,
    this._openEncoder,
  );

  final _OpenEncoder? _openEncoder;

  final EditingService projects;
  final FfmpegRunner runner;
  final _live = <_LivePreview>{};
  final _opening = <Future<void>>{};
  Future<void>? _disposing;
  Future<void> _tail = Future.value();
  @override
  Future<void> get whenIdle => _tail;
  MediaCancellation? _preview;
  Future<Directory>? _cache;
  static String _masterLimiter(EditingDocument doc) => doc.autoMix == null
      ? 'alimiter=limit=0.95:attack=5:release=50:level=false:latency=true'
      : 'aresample=192000,alimiter=limit=0.89125:attack=5:release=50:level=false:latency=true,aresample=$editingSampleRate';
  static const chunkFrames = 120;
  static const cacheLimit = 2 * 1024 * 1024 * 1024;

  /// 预览块缓存放在 App 私有目录里跨启动复用，所有实例共用一份；
  /// 按缓存媒体文件的最后使用时间统一淘汰。
  Future<Directory> _cacheDirectory() => _cache ??= () async {
    final dir = Directory(
      p.join(projects.library.root.path, 'cache', 'editing_preview'),
    );
    await dir.create(recursive: true);
    await _sweep(dir);
    return dir;
  }();

  /// 清掉崩溃或强杀留下的半成品块。
  /// 只删一段时间没动过的，避免碰到另一个实例正在写的目录。
  static Future<void> _sweep(Directory cache) async {
    final now = DateTime.now();
    Future<void> clear(Directory dir, String prefix, Duration age) async {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! Directory ||
            !p.basename(entity.path).startsWith(prefix)) {
          continue;
        }
        try {
          final stat = await entity.stat();
          if (now.difference(stat.modified) > age) {
            await entity.delete(recursive: true);
          }
        } on FileSystemException catch (error) {
          _log.warning('stale cache sweep: $error');
        }
      }
    }

    await clear(cache, '.block-', const Duration(hours: 1));
  }

  @override
  Future<EditingLivePreview> openPreview(
    EditingDocument document,
    int start, {
    int resolution = 480,
  }) async {
    if (_disposing != null) {
      throw StateError('Renderer disposed');
    }
    final opened = Completer<void>();
    _opening.add(opened.future);
    try {
      final preview = await _openPreview(document, start, resolution);
      _live.add(preview);
      if (_disposing != null) {
        await preview.dispose();
        throw StateError('Renderer disposed during preview startup');
      }
      return preview;
    } finally {
      _opening.remove(opened.future);
      opened.complete();
    }
  }

  Future<_LivePreview> _openPreview(
    EditingDocument document,
    int start,
    int resolution,
  ) async {
    document.validate();
    RangeError.checkValueInInterval(start, 0, document.totalFrames - 1);
    if (!const {360, 480, 720, 1080}.contains(resolution)) {
      throw ArgumentError.value(resolution, 'resolution');
    }
    final doc = await projects.pinCompose(document);
    final temp = await Directory.systemTemp.createTemp('reveric_playback_');
    final task = _RenderTask(doc, projects, runner, temp, MediaCancellation());
    try {
      final scripts = doc.scripts.isEmpty
          ? null
          : EditingScripts(projects.composeLibrary);
      await task.open(scripts: scripts);
      final preview = _LivePreview(
        task,
        start,
        resolution,
        scripts,
        _live.remove,
      );
      try {
        await preview.serve();
        return preview;
      } catch (_) {
        await task.dispose();
        rethrow;
      }
    } catch (_) {
      await temp.delete(recursive: true);
      rethrow;
    }
  }

  @override
  Future<EncodedMedia> render(
    EditingDocument document, {
    required MediaCancellation cancellation,
    required EditingProgress progress,
    String resolution = ProductionSettings.defaultResolution,
    String subtitles = EditingSubtitles.burn,
    String videoCodec = 'h264',
    EditingWatermarkCorner? watermark,
    bool preview = false,
  }) {
    final previous = _preview;
    if (preview) {
      _preview = cancellation;
    } else {
      _preview = null;
    }
    final result = _tail.then((_) async {
      _check(cancellation);
      return withVideoExportActivity(
        () async => _render(
          await projects.pinCompose(document, cancellation: cancellation),
          (
            resolution: resolution,
            subtitles: subtitles,
            videoCodec: preview ? 'h264' : videoCodec,
            watermark: preview ? null : watermark,
            preview: preview,
          ),
          cancellation,
          progress,
        ),
      );
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    if (previous != null) {
      unawaited(previous.cancel());
    }
    return result;
  }

  void _check(MediaCancellation token) {
    if (token.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
  }

  @override
  Future<Uint8List> sourceFrame(
    File input,
    MediaCancellation cancellation, {
    required int timestampUs,
  }) async {
    final output = File(
      p.join(
        Directory.systemTemp.path,
        "${buildRandomId('reveric_editing_still')}.png",
      ),
    );
    try {
      return await captureMediaFrame(
        runner,
        input.path,
        output,
        cancellation,
        timestampUs: timestampUs,
      );
    } finally {
      try {
        if (await output.exists()) {
          await output.delete();
        }
      } on FileSystemException catch (error, stack) {
        _log.error(
          'still frame cleanup failed',
          error: FileSystemException(error.message, null, error.osError),
          stackTrace: stack,
        );
      }
    }
  }

  /// 节点封面复用时间线的单帧合成规则，包含裁切、叠层与字幕，不提交整段预览。
  @override
  Future<Uint8List> firstFrame(
    EditingDocument document, {
    required MediaCancellation cancellation,
  }) => frameAt(document, 0, cancellation: cancellation, resolution: '480p');

  @override
  Future<Uint8List> frameAt(
    EditingDocument document,
    int frame, {
    required MediaCancellation cancellation,
    String resolution = '720p',
  }) {
    final result = _tail.then((_) async {
      document.validate();
      _check(cancellation);
      if (document.totalFrames == 0) {
        throw StateError('Empty timeline');
      }
      RangeError.checkValueInInterval(frame, 0, document.totalFrames - 1);
      final pinned = await projects.pinCompose(
        document,
        cancellation: cancellation,
      );
      final size = ProductionSettings.dimensions(document.ratio, resolution);
      final temporary = await Directory.systemTemp.createTemp(
        'reveric_editing_poster_',
      );
      try {
        final task = _RenderTask(
          pinned,
          projects,
          runner,
          temporary,
          cancellation,
        );
        await task.open();
        try {
          return await task.still(frame, size);
        } finally {
          await task.dispose();
        }
      } catch (error, stack) {
        if (!cancellation.cancelled) {
          _log.error('Frame $frame failed', error: error, stackTrace: stack);
        }
        rethrow;
      } finally {
        cancellation.onProgress = null;
        await temporary.delete(recursive: true);
      }
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  /// Render only the requested interval. Capture each participating clip during
  /// the same mix pass, after its source offset, gain and fades are applied.
  @override
  Future<({InspectionAudio mix, List<Map<String, dynamic>> clips})>
  inspectAudio(
    EditingDocument document,
    int start,
    int end, {
    String? clipId,
    required MediaCancellation cancellation,
  }) async {
    _validateAudioRange(
      document,
      start,
      end,
      audioInspectionMaxSeconds,
      clipId,
    );
    final clips = <Map<String, dynamic>>[];
    final bytes = await _audioInterval(
      document,
      start,
      end,
      cancellation,
      inspectClip: (clip, first, bytes) {
        if (clipId != null && clip.id != clipId) {
          return;
        }
        final interval = InspectionAudio(bytes);
        clips.add({
          'clip_id': clip.id,
          'track_id': clip.trackId,
          if (clip.media!.source.mediaType == 'compose')
            'compose_id': clip.media!.source.assetId
          else
            'asset_id': clip.media!.source.assetId,
          ...interval.levels(
            origin: first,
            samplesPerUnit: editingSampleRate ~/ document.fps,
            window: 1,
            unit: 'frame',
          ),
        });
      },
    );
    return (mix: InspectionAudio(bytes), clips: clips);
  }

  @override
  Future<Uint8List> previewAudio(
    EditingDocument document,
    int start,
    int end, {
    String? soloClipId,
    required MediaCancellation cancellation,
  }) {
    _validateAudioRange(
      document,
      start,
      end,
      audioListenMaxSeconds,
      soloClipId,
    );
    return _audioInterval(
      document,
      start,
      end,
      cancellation,
      soloClipId: soloClipId,
    );
  }

  void _validateAudioRange(
    EditingDocument document,
    int start,
    int end,
    int maxSeconds,
    String? clipId,
  ) {
    if (start < 0 ||
        end <= start ||
        end > document.totalFrames ||
        end - start > maxSeconds * document.fps) {
      throw FormatException(
        'Expected a timeline interval of at most $maxSeconds seconds.',
      );
    }
    if (clipId != null &&
        !document.clips.any((clip) {
          if (clip.id != clipId ||
              !_hasAudio(document.track(clip.trackId), clip.content)) {
            return false;
          }
          final window = EditingAudioWindow(document, clip);
          return window.first < end && window.end > start;
        })) {
      throw const FormatException(
        'clip_id must contribute audio in the selected interval.',
      );
    }
  }

  Future<Uint8List> _audioInterval(
    EditingDocument document,
    int start,
    int end,
    MediaCancellation cancellation, {
    String? soloClipId,
    void Function(EditingClip clip, int first, Uint8List pcm)? inspectClip,
  }) async {
    _check(cancellation);
    final dir = await Directory.systemTemp.createTemp('reveric_editing_audio_');
    try {
      final task = _RenderTask(
        await projects.pinCompose(document, cancellation: cancellation),
        projects,
        runner,
        dir,
        cancellation,
      );
      await task.open();
      try {
        return await _mixInterval(
          task,
          dir,
          start,
          end,
          soloClipId: soloClipId,
          inspectClip: inspectClip,
        );
      } finally {
        await task.dispose();
      }
    } finally {
      cancellation.onProgress = null;
      await dir.delete(recursive: true);
    }
  }

  static Future<Uint8List> _mixInterval(
    _RenderTask task,
    Directory dir,
    int start,
    int end, {
    String? soloClipId,
    void Function(EditingClip clip, int first, Uint8List pcm)? inspectClip,
  }) async {
    task._check();
    await task.mix(
      (
        start: start,
        count: end - start,
        size: (0, 0),
        subtitles: EditingSubtitles.none,
      ),
      dir,
      (_) {},
      soloClipId: soloClipId,
      inspectClip: inspectClip,
    );
    final limited = File('${dir.path}/limited.f32');
    await task.runner.execute(
      [
        '-f',
        'f32le',
        '-ar',
        '$editingSampleRate',
        '-ac',
        '2',
        '-i',
        '${dir.path}/audio.f32',
        '-af',
        _masterLimiter(task.document),
        if (inspectClip == null) ...['-ar', '$audioPreviewRate'],
        '-f',
        inspectClip == null ? 's16le' : 'f32le',
        limited.path,
      ],
      probe: false,
      cancellation: task.token,
    );
    task._check();
    return await limited.readAsBytes();
  }

  @override
  Future<ContactSheet> frames(
    EditingDocument document,
    List<int> frames, {
    required MediaCancellation cancellation,
    required EditingProgress progress,
  }) {
    final positions = contactSheetPositions(
      frames,
      'frames',
      end: document.totalFrames,
    );
    final result = _tail.then((_) async {
      document.validate();
      _check(cancellation);
      final pinned = await projects.pinCompose(
        document,
        cancellation: cancellation,
      );
      final size = ProductionSettings.dimensions(
        document.ratio,
        positions.length == 1 ? '1080p' : '480p',
      );
      final temporary = await Directory.systemTemp.createTemp(
        'reveric_editing_frames_',
      );
      final captures = <Uint8List>[];
      try {
        final task = _RenderTask(
          pinned,
          projects,
          runner,
          temporary,
          cancellation,
        );
        await task.open();
        try {
          for (final (index, frame) in positions.indexed) {
            captures.add(await task.still(frame, size));
            progress('render', (index + 1) / positions.length);
          }
        } finally {
          await task.dispose();
        }
        _check(cancellation);
        return await composeContactSheet(
          captures,
          [
            for (final frame in positions)
              {
                'label': 'F$frame',
                'frame': frame,
                'timestamp_ms': editingMicroseconds(frame, document.fps) / 1000,
              },
          ],
          size.$1,
          size.$2,
        );
      } catch (error, stack) {
        _log.error('frames failed', error: error, stackTrace: stack);
        rethrow;
      } finally {
        cancellation.onProgress = null;
        await temporary.delete(recursive: true);
      }
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  /// 该方式下要烧录进画面的文字片段。
  static bool burns(EditingTrack track, EditingClip clip, String subtitles) {
    final content = clip.content;
    return content is EditingTextContent &&
        content.text.trim().isNotEmpty &&
        (track.role != EditingRole.subtitle ||
            subtitles == EditingSubtitles.burn ||
            (subtitles == EditingSubtitles.srt && content.style == 'title'));
  }

  /// 字幕轨上字幕样式的片段，SRT 导出的就是它们。
  static bool isSubtitleCue(EditingDocument doc, EditingClip clip) {
    final track = doc.track(clip.trackId);
    final content = clip.content;
    return track.role == EditingRole.subtitle &&
        !track.hidden &&
        content is EditingTextContent &&
        content.style == 'subtitle' &&
        content.text.trim().isNotEmpty;
  }

  /// 字幕轨上字幕样式的片段按时间顺序写成 SRT。
  static String srt(EditingDocument doc) {
    String time(int frame) {
      final ms = (frame * 1000 / doc.fps).round();
      String two(int v) => v.toString().padLeft(2, '0');
      return '${two(ms ~/ 3600000)}:${two(ms ~/ 60000 % 60)}:${two(ms ~/ 1000 % 60)},${(ms % 1000).toString().padLeft(3, '0')}';
    }

    final cues = doc.clips.where((c) => isSubtitleCue(doc, c)).toList()
      ..sort((a, b) => a.startFrame.compareTo(b.startFrame));
    return [
      for (var i = 0; i < cues.length; i++)
        '${i + 1}\n${time(cues[i].startFrame)} --> ${time(cues[i].endFrame)}\n${(cues[i].content as EditingTextContent).text.trim()}\n',
    ].join('\n');
  }

  static String cacheKey(
    EditingDocument doc,
    int start,
    int count,
    (int, int) size, {
    String subtitles = EditingSubtitles.burn,
    Map<String, String> sourceFingerprints = const {},
    EditingRenderPart? part,
  }) {
    final clips = <Map<String, dynamic>>[];
    final neighbors = <String>{};
    final joins = <Map<String, dynamic>>[];
    final dependencies = <String, String?>{};
    void depend(EditingComposeRef ref) {
      if (ref.enabled) {
        final key = 'compose:${ref.composeId}.${ref.revision}';
        dependencies[key] = sourceFingerprints[key];
      }
    }

    final effects = <Map<String, dynamic>>[];
    if (part != EditingRenderPart.audio) {
      for (final e in doc.effects) {
        if (e.startFrame < start + count &&
            e.endFrame > start &&
            e.compose.enabled) {
          effects.add(e.toJson());
          depend(e.compose);
        }
      }
    }
    final byId = {for (final c in doc.clips) c.id: c};
    for (final t in doc.transitions) {
      final first = t.startAt(byId[t.toClipId]!);
      if (first >= start + count || first + t.durationFrames <= start) {
        continue;
      }
      if (part != EditingRenderPart.audio && t.compose != null) {
        depend(t.compose!);
      }
      neighbors.addAll([t.fromClipId, t.toClipId]);
      joins.add(
        part == EditingRenderPart.audio
            ? {
                'from': t.fromClipId,
                'to': t.toClipId,
                'first': first,
                'duration': t.durationFrames,
                'mode': t.timeMode,
                'crossfade': t.audioCrossfade,
              }
            : t.toJson(),
      );
    }
    final active =
        doc.clips
            .where(
              (c) =>
                  neighbors.contains(c.id) ||
                  (c.startFrame < start + count && c.endFrame > start),
            )
            .toList()
          ..sort((a, b) => a.id.compareTo(b.id));
    for (final clip in active) {
      final track = doc.track(clip.trackId);
      final content = clip.content;
      if (part == EditingRenderPart.video &&
          (track.hidden ||
              content is EditingAudioContent ||
              (content is EditingTextContent &&
                  !burns(track, clip, subtitles)))) {
        continue;
      }
      if (part == EditingRenderPart.audio && !_hasAudio(track, content)) {
        continue;
      }
      if (content case EditingVideoContent(:final compose?)) {
        depend(compose);
      }
      if (part != EditingRenderPart.audio) {
        clip.effects.forEach(depend);
      }
      final properties = content.toJson();
      if (part == EditingRenderPart.video) {
        properties.remove('gain_db');
        properties.remove('audio_detached');
      } else if (part == EditingRenderPart.audio) {
        properties.remove('transform');
        properties.remove('opacity');
      }
      clips.add({
        'id': clip.id,
        'start': clip.startFrame,
        'duration': clip.durationFrames,
        'content': properties,
        if (part != EditingRenderPart.audio) ...{
          if (content case EditingVideoContent(:final subject?))
            'subject_media': [
              sourceFingerprints[subject.maskId],
              if (subject.visualId != null)
                sourceFingerprints[subject.visualId],
            ],
          'effects': clip.effects.map((e) => e.toJson()).toList(),
          'grade': clip.colorGrade,
          'blend': clip.blendMode,
        },
        'keyframes': EditingKeyframe.encode({
          for (final e in clip.keyframes.entries)
            if (part == null ||
                (e.key == 'gain_db') == (part == EditingRenderPart.audio))
              e.key: e.value,
        }),
        if (clip.media != null)
          'sourceFingerprint': sourceFingerprints[clip.media!.source.assetId],
        'track': {
          'id': track.id,
          'kind': track.kind,
          'role': track.role,
          'order': track.order,
          if (part == null) 'hidden': track.hidden,
          if (part == null) 'muted': track.muted,
        },
      });
    }
    return sha256
        .convert(
          utf8.encode(
            jsonEncode({
              'renderer': part == EditingRenderPart.audio ? 8 : 10,
              if (part != EditingRenderPart.video && doc.autoMix != null) ...{
                'auto_mix': doc.autoMix!.toJson(),
                // 相邻块的对白也影响此块内的提前压低和延迟恢复。
                'mix_tracks': [
                  for (final t in doc.tracks)
                    if (t.role == EditingRole.music ||
                        t.role == EditingRole.dialogue)
                      t.toJson(),
                ],
                'dialogue': [
                  for (final c in doc.clips)
                    if (doc.track(c.trackId).role == EditingRole.dialogue)
                      c.toJson(),
                ],
              },
              'fps': doc.fps,
              'transitions': joins,
              'dependencies': dependencies,
              'part': part?.name,
              'start': start,
              'count': count,
              if (part != EditingRenderPart.audio) ...{
                'size': [size.$1, size.$2],
                'subtitles': subtitles,
                'grade': doc.colorGrade,
                'effects': effects,
              },
              'clips': clips,
            }),
          ),
        )
        .toString();
  }

  static bool _hasAudio(EditingTrack track, EditingContent content) =>
      switch (content) {
        EditingVideoContent() =>
          !track.hidden &&
              content.source.mediaType != 'image' &&
              (content.compose?.enabled ?? true) &&
              content.source.hasAudio &&
              !content.audioDetached,
        EditingAudioContent() => !track.muted,
        EditingTextContent() => false,
      };

  Future<EncodedMedia> _render(
    EditingDocument doc,
    ({
      String resolution,
      String subtitles,
      String videoCodec,
      EditingWatermarkCorner? watermark,
      bool preview,
    })
    options,
    MediaCancellation token,
    EditingProgress progress,
  ) async {
    final (:resolution, :subtitles, :watermark, :preview, :videoCodec) =
        options;
    if (!const {'h264', 'hevc'}.contains(videoCodec)) {
      throw ArgumentError.value(videoCodec, 'videoCodec');
    }
    doc.validate();
    if (doc.totalFrames == 0) {
      throw StateError('Empty timeline');
    }
    progress('verify', 0);
    final scripts = doc.scripts.isEmpty
        ? null
        : EditingScripts(projects.composeLibrary);
    if (scripts == null) {
      await projects.verify(doc, token);
    } else {
      await projects.verifyWithScripts(doc, token, scripts: scripts);
    }
    final fingerprints = preview
        ? await projects.fingerprints(doc, token, scripts: scripts)
        : const <String, String>{};
    _check(token);
    final size = ProductionSettings.dimensions(
      doc.ratio,
      preview ? '480p' : resolution,
    );
    final temporary = await Directory.systemTemp.createTemp(
      'reveric_editing_render_',
    );
    try {
      final cache = preview ? await _cacheDirectory() : null;
      // Float stereo PCM plus retained/copy video and one layer's scratch space.
      final seconds = editingSeconds(doc.totalFrames, doc.fps);
      final requiredBytes =
          ((seconds * (editingSampleRate * 8 * 2 + size.$1 * size.$2 * .5) +
                      size.$1 * size.$2 * 120 * 2) *
                  1.1)
              .ceil();
      if (editingFreeBytes(temporary.path) < requiredBytes) {
        throw const EditingInsufficientSpace();
      }
      final video = File('${temporary.path}/video.mp4');
      var parts = 0;
      final audio = File('${temporary.path}/audio.f32');
      final task = _RenderTask(
        doc,
        projects,
        runner,
        temporary,
        token,
        videoCodec: videoCodec,
        watermark: watermark,
      );
      await task.open(scripts: scripts);
      final sink = audio.openWrite();
      ComposeVideoEncoder? encoder;
      try {
        // Windows 真机创建 MF 会话有明显冷启动开销。正式导出全片共用一个编码会话，
        // 音频、解码和绘制仍按块处理，只有需要缓存复用的文件预览才独立编码分块。
        if (cache == null) {
          encoder = await task.openEncoder(
            _openEncoder,
            video,
            size,
            preview: false,
          );
        }
        for (var start = 0; start < doc.totalFrames; start += chunkFrames) {
          _check(token);
          final count = math.min(chunkFrames, doc.totalFrames - start);
          final range = (
            start: start,
            count: count,
            size: size,
            subtitles: subtitles,
          );
          void report(String stage, double fraction) => progress(
            stage,
            (start + count * fraction) / doc.totalFrames * .85,
          );
          if (cache == null) {
            final block = await temporary.createTemp('block-');
            await task.encode(
              encoder!,
              range,
              (fraction) => report('render', fraction * .85),
            );
            await task.mix(
              range,
              block,
              (fraction) => report('render', .85 + fraction * .15),
            );
            await sink.addStream(File('${block.path}/audio.f32').openRead());
            await block.delete(recursive: true);
          } else {
            final partVideo = File('${temporary.path}/part-${parts++}.mp4');
            final pcm = File('${temporary.path}/part.f32');
            for (final part in EditingRenderPart.values) {
              final key = cacheKey(
                doc,
                start,
                count,
                size,
                subtitles: subtitles,
                sourceFingerprints: fingerprints,
                part: part,
              );
              await _previewPart(
                task,
                range,
                cache,
                key,
                part,
                part == EditingRenderPart.video ? partVideo : pcm,
                token,
                (stage, fraction) => report(stage, (part.index + fraction) / 2),
              );
            }
            await sink.addStream(pcm.openRead());
            await pcm.delete();
          }
          progress('render', (start + count) / doc.totalFrames * .85);
        }
        await encoder?.finish();
        await sink.flush();
      } finally {
        await Future.wait([
          sink.close(),
          task.dispose(),
          if (encoder != null) encoder.dispose(),
        ]);
      }
      if (cache != null) {
        await _evict(cache);
      }
      _check(token);
      final list = File('${temporary.path}/concat.txt');
      if (preview) {
        await list.writeAsString(
          [for (var i = 0; i < parts; i++) "file 'part-$i.mp4'"].join('\n'),
        );
      }
      final output = File('${temporary.path}/result.mp4');
      token.onProgress = (d) => progress(
        'assemble',
        .85 +
            .1 *
                (d.inMicroseconds /
                        editingMicroseconds(doc.totalFrames, doc.fps))
                    .clamp(0, 1),
      );
      await runner.execute(
        [
          '-y',
          if (preview) ...['-f', 'concat', '-safe', '1'],
          '-i',
          preview ? list.path : video.path,
          '-f',
          'f32le',
          '-ar',
          '$editingSampleRate',
          '-ac',
          '2',
          '-i',
          audio.path,
          '-map',
          '0:v:0',
          '-map',
          '1:a:0',
          '-c:v',
          'copy',
          if (videoCodec == 'hevc') ...['-tag:v', 'hvc1'],
          '-af',
          _masterLimiter(doc),
          '-c:a',
          'aac',
          '-b:a',
          '192k',
          '-movflags',
          '+faststart',
          output.path,
        ],
        probe: false,
        cancellation: token,
      );
      progress('validate', .95);
      final info = await projects.library.media.probe(
        output.path,
        cancellation: token,
      );
      _validate(
        info,
        size,
        doc.totalFrames,
        doc.fps,
        videoCodec: videoCodec,
        audio: true,
      );
      // 预览马上就会被播放器读到，不再额外整片解码一遍。
      if (!preview) {
        await runner.execute(
          ['-v', 'error', '-xerror', '-i', output.path, '-f', 'null', '-'],
          probe: false,
          cancellation: token,
        );
      }
      _check(token);
      progress('done', 1);
      return EncodedMedia(output, info, temporary);
    } catch (error, stack) {
      _log.error('composition failed', error: error, stackTrace: stack);
      await temporary.delete(recursive: true);
      rethrow;
    } finally {
      token.onProgress = null;
    }
  }

  Future<void> _previewPart(
    _RenderTask task,
    _BlockRange range,
    Directory cache,
    String key,
    EditingRenderPart part,
    File destination,
    MediaCancellation token,
    EditingProgress progress,
  ) async {
    _check(token);
    final cached = Directory('${cache.path}/$key');
    final file = File('${cached.path}/${part.filename}');
    if (await file.exists()) {
      try {
        await file.setLastModified(DateTime.now());
        await file.copy(destination.path);
        return;
      } on PathNotFoundException {
        // 另一个实例可能在命中后淘汰了这一块。
        if (await file.exists()) {
          rethrow;
        }
      }
    }
    final block = await cache.createTemp('.block-');
    try {
      if (part == EditingRenderPart.video) {
        final output = File('${block.path}/video.mp4');
        final encoder = await task.openEncoder(
          _openEncoder,
          output,
          range.size,
          preview: true,
        );
        try {
          await task.encode(
            encoder,
            range,
            (fraction) => progress('render', fraction),
          );
          await encoder.finish();
        } finally {
          await encoder.dispose();
        }
        final info = await projects.library.media.probe(
          output.path,
          cancellation: token,
        );
        _validate(
          info,
          range.size,
          range.count,
          task.document.fps,
          videoCodec: task.videoCodec,
          audio: false,
        );
      } else {
        await task.mix(
          range,
          block,
          (fraction) => progress('render', fraction),
        );
      }
      await File('${block.path}/${part.filename}').copy(destination.path);
      await _store(block, cached);
    } finally {
      if (await block.exists()) {
        await block.delete(recursive: true);
      }
    }
  }

  /// 变速不变调；atempo 单级只保证 0.5–2 倍，超出时串联。
  static String _tempo(double speed) {
    if (speed == 1) {
      return '';
    }
    final stages = <double>[];
    var rest = speed;
    while (rest > 2) {
      stages.add(2);
      rest /= 2;
    }
    while (rest < .5) {
      stages.add(.5);
      rest /= .5;
    }
    return [...stages, rest].map((s) => 'atempo=$s,').join();
  }

  void _validate(
    MediaInfo info,
    (int, int) size,
    int frames,
    int fps, {
    required bool audio,
    required String videoCodec,
  }) {
    if (info.width != size.$1 ||
        info.height != size.$2 ||
        info.frameRate != fps ||
        info.videoCodec != videoCodec ||
        info.pixelFormat != 'yuv420p' ||
        info.frameCount != frames ||
        info.timeBase != '1/${fps * 1000}' ||
        (info.duration.inMicroseconds - editingMicroseconds(frames, fps))
                .abs() >
            1000000 / fps ||
        (audio && (!info.hasAudio || info.audioCodec != 'aac'))) {
      throw const MediaException(MediaFailure.encoding_failed);
    }
  }

  /// 同一块可能被另一个实例抢先写入缓存，此时丢掉自己这份。
  static Future<void> _store(Directory block, Directory cached) async {
    try {
      await block.rename(cached.path);
    } on FileSystemException {
      if (!await cached.exists()) {
        rethrow;
      }
      await block.delete(recursive: true);
    }
  }

  static Future<void> _evict(Directory cache) async {
    final entries = <(Directory, int, DateTime)>[];
    var total = 0;
    await for (final entity in cache.list(followLinks: false)) {
      if (entity is! Directory || p.basename(entity.path).startsWith('.')) {
        continue;
      }
      var bytes = 0;
      var used = DateTime.fromMillisecondsSinceEpoch(0);
      try {
        await for (final file in entity.list()) {
          if (file is File) {
            final stat = await file.stat();
            bytes += stat.size;
            if (stat.modified.isAfter(used)) {
              used = stat.modified;
            }
          }
        }
      } on FileSystemException catch (error) {
        // 另一个实例刚淘汰了这一块。
        if (_log.isDebugEnabled) {
          _log.debug('cache entry vanished: $error');
        }
        continue;
      }
      total += bytes;
      entries.add((entity, bytes, used));
    }
    entries.sort((a, b) => a.$3.compareTo(b.$3));
    for (final entry in entries) {
      if (total <= cacheLimit) {
        break;
      }
      try {
        await entry.$1.delete(recursive: true);
      } on FileSystemException catch (error) {
        if (_log.isDebugEnabled) {
          _log.debug('cache entry vanished: $error');
        }
      }
      total -= entry.$2;
    }
  }

  @override
  Future<void> dispose() => _disposing ??= _dispose();

  Future<void> _dispose() async {
    await Future.wait([
      ?_preview?.cancel(),
      _tail,
      ..._opening,
      for (final preview in _live) preview.dispose(),
    ]);
  }
}
