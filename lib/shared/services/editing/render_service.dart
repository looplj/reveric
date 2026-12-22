// 职责: 复用分块合成规则生成完整时间线预览与指定帧检查拼图。
// 关联文件:
//   lib/shared/models/editing/document.dart
//   lib/shared/services/editing/service.dart
//   lib/shared/services/production/ffmpeg_runner.dart
//   lib/shared/services/production/media_service.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md
//   .agents/rules/service-naming.md
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../../logger/app_logger.dart';
import '../../utils/random_id.dart';
import '../../models/editing/document.dart';
import '../../models/production/settings.dart';
import '../../models/production/media.dart';
import '../production/bundled_font.dart';
import '../production/ffmpeg_runner.dart';
import '../production/media_service.dart';
import '../production/contact_sheet.dart';
import '../production/audio_inspection.dart';
import '../production/frame_capture.dart';
import 'service.dart';
import 'disk_space.dart';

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

class EditingRenderService implements EditingRenderer {
  EditingRenderService(this.projects, this.runner);
  final EditingService projects;
  final FfmpegRunner runner;
  Future<void> _tail = Future.value();
  @override
  Future<void> get whenIdle => _tail;
  MediaCancellation? _preview;
  Future<Directory>? _cache;
  static const _masterLimiter =
      'alimiter=limit=0.95:attack=5:release=50:level=false:latency=true';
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
  Future<EncodedMedia> render(
    EditingDocument document, {
    required MediaCancellation cancellation,
    required EditingProgress progress,
    String resolution = ProductionSettings.defaultResolution,
    String subtitles = EditingSubtitles.burn,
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
      return _render(
        document,
        (
          resolution: resolution,
          subtitles: subtitles,
          watermark: preview ? null : watermark,
          preview: preview,
        ),
        cancellation,
        progress,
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
      await projects.verify(document, cancellation);
      final size = ProductionSettings.dimensions(document.ratio, resolution);
      final temporary = await Directory.systemTemp.createTemp(
        'reveric_editing_poster_',
      );
      try {
        await _block(
          document,
          (
            start: frame,
            count: 1,
            size: size,
            subtitles: EditingSubtitles.burn,
          ),
          temporary,
          cancellation,
          (_, _) {},
          part: EditingRenderPart.video,
        );
        return await captureMediaFrame(
          runner,
          '${temporary.path}/video.mp4',
          File('${temporary.path}/frame.png'),
          cancellation,
          detailMaxSide: resolution == '480p' ? null : contactSheetMaxSide,
        );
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
      inspectClip: (clip, file) async {
        if (clipId != null && clip.id != clipId) {
          return;
        }
        final bytes = await file.readAsBytes();
        final first = math.max(start, clip.startFrame);
        final last = math.min(end, clip.endFrame);
        final bytesPerFrame = editingSamplesPerFrame * 8;
        final interval = InspectionAudio(
          Uint8List.sublistView(
            bytes,
            (first - start) * bytesPerFrame,
            (last - start) * bytesPerFrame,
          ),
        );
        clips.add({
          'clip_id': clip.id,
          'track_id': clip.trackId,
          'asset_id': clip.media!.source.assetId,
          ...interval.levels(
            origin: first,
            samplesPerUnit: editingSamplesPerFrame,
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
        end - start > maxSeconds * editingFps) {
      throw FormatException(
        'Expected a timeline interval of at most $maxSeconds seconds.',
      );
    }
    if (clipId != null &&
        !document.clips.any(
          (clip) =>
              clip.id == clipId &&
              clip.startFrame < end &&
              clip.endFrame > start &&
              _hasAudio(document.track(clip.trackId), clip.content),
        )) {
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
    Future<void> Function(EditingClip clip, File pcm)? inspectClip,
  }) async {
    _check(cancellation);
    final dir = await Directory.systemTemp.createTemp('reveric_editing_audio_');
    try {
      await _block(
        soloClipId == null
            ? document
            : document.copyWith(
                clips: document.clips
                    .where((clip) => clip.id == soloClipId)
                    .toList(),
              ),
        (
          start: start,
          count: end - start,
          size: (0, 0),
          subtitles: EditingSubtitles.none,
        ),
        dir,
        cancellation,
        (_, _) {},
        part: EditingRenderPart.audio,
        inspectClip: inspectClip,
      );
      final limited = File('${dir.path}/limited.f32');
      await runner.execute(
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
          _masterLimiter,
          if (inspectClip == null) ...['-ar', '$audioPreviewRate'],
          '-f',
          inspectClip == null ? 's16le' : 'f32le',
          limited.path,
        ],
        probe: false,
        cancellation: cancellation,
      );
      _check(cancellation);
      return await limited.readAsBytes();
    } finally {
      cancellation.onProgress = null;
      await dir.delete(recursive: true);
    }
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
      await projects.verify(document, cancellation);
      final size = ProductionSettings.dimensions(
        document.ratio,
        positions.length == 1 ? '1080p' : '480p',
      );
      final temporary = await Directory.systemTemp.createTemp(
        'reveric_editing_frames_',
      );
      final captures = <Uint8List>[];
      try {
        for (var i = 0; i < positions.length; i++) {
          _check(cancellation);
          final block = await temporary.createTemp('frame-');
          await _block(
            document,
            (
              start: positions[i],
              count: 1,
              size: size,
              subtitles: EditingSubtitles.burn,
            ),
            block,
            cancellation,
            (stage, value) => progress(stage, (i + value) / positions.length),
            part: EditingRenderPart.video,
          );
          captures.add(
            await captureMediaFrame(
              runner,
              '${block.path}/video.mp4',
              File('${block.path}/frame.png'),
              cancellation,
              detailMaxSide: positions.length == 1 ? contactSheetMaxSide : null,
            ),
          );
          await block.delete(recursive: true);
        }
        _check(cancellation);
        return await composeContactSheet(
          captures,
          [
            for (final frame in positions)
              {
                'label': 'F$frame',
                'frame': frame,
                'timestamp_ms': editingMicroseconds(frame) / 1000,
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
      final ms = (frame * 1000 / editingFps).round();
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
    final active =
        doc.clips
            .where((c) => c.startFrame < start + count && c.endFrame > start)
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
              'renderer': 7,
              'part': part?.name,
              'start': start,
              'count': count,
              if (part != EditingRenderPart.audio) ...{
                'size': [size.$1, size.$2],
                'subtitles': subtitles,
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
              content.source.mediaType == 'video' &&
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
      EditingWatermarkCorner? watermark,
      bool preview,
    })
    options,
    MediaCancellation token,
    EditingProgress progress,
  ) async {
    final (:resolution, :subtitles, :watermark, :preview) = options;
    doc.validate();
    if (doc.totalFrames == 0) {
      throw StateError('Empty timeline');
    }
    progress('verify', 0);
    await projects.verify(doc, token);
    final fingerprints = preview
        ? await projects.fingerprints(doc, token)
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
      final seconds = editingSeconds(doc.totalFrames);
      final requiredBytes =
          ((seconds * (editingSampleRate * 8 * 2 + size.$1 * size.$2 * .5) +
                      size.$1 * size.$2 * 120 * 2) *
                  1.1)
              .ceil();
      if (editingFreeBytes(temporary.path) < requiredBytes) {
        throw const EditingInsufficientSpace();
      }
      final videos = <File>[];
      final audio = File('${temporary.path}/audio.f32');
      final sink = audio.openWrite();
      try {
        for (var start = 0; start < doc.totalFrames; start += chunkFrames) {
          _check(token);
          final count = math.min(chunkFrames, doc.totalFrames - start);
          final range = (
            start: start,
            count: count,
            size: size,
            subtitles: subtitles,
          );
          final video = File('${temporary.path}/part-${videos.length}.mp4');
          void report(String stage, double fraction) => progress(
            stage,
            (start + count * fraction) / doc.totalFrames * .85,
          );
          if (cache == null) {
            final block = await temporary.createTemp('block-');
            await _block(doc, range, block, token, report);
            await File('${block.path}/video.mp4').rename(video.path);
            await sink.addStream(File('${block.path}/audio.f32').openRead());
          } else {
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
                doc,
                range,
                cache,
                key,
                part,
                part == EditingRenderPart.video ? video : pcm,
                token,
                (stage, fraction) => report(stage, (part.index + fraction) / 2),
              );
            }
            await sink.addStream(pcm.openRead());
            await pcm.delete();
          }
          videos.add(video);
          progress('render', (start + count) / doc.totalFrames * .85);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (cache != null) {
        await _evict(cache);
      }
      _check(token);
      final list = File('${temporary.path}/concat.txt');
      await list.writeAsString(
        [
          for (var i = 0; i < videos.length; i++) "file 'part-$i.mp4'",
        ].join('\n'),
      );
      final edge = math.min(size.$1, size.$2);
      final margin = (edge * .025).round();
      final watermarkWidth = (edge * .30).round() * 2;
      final right = 'W-w-$margin';
      final bottom = 'H-h-$margin';
      final position = switch (watermark) {
        null => null,
        EditingWatermarkCorner.top_left => '$margin:$margin',
        EditingWatermarkCorner.top_right => '$right:$margin',
        EditingWatermarkCorner.bottom_left => '$margin:$bottom',
        EditingWatermarkCorner.bottom_right => '$right:$bottom',
      };
      final watermarkPath = p.join(temporary.path, 'watermark.png');
      if (position != null) {
        final asset = await rootBundle.load(
          'assets/logo/reveric_production_watermark.png',
        );
        await File(watermarkPath).writeAsBytes(
          asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes),
        );
      }
      _check(token);
      final output = File('${temporary.path}/result.mp4');
      token.onProgress = (d) => progress(
        'assemble',
        .85 +
            .1 *
                (d.inMicroseconds / editingMicroseconds(doc.totalFrames)).clamp(
                  0,
                  1,
                ),
      );
      await runner.execute(
        [
          '-y',
          '-f',
          'concat',
          '-safe',
          '1',
          '-i',
          list.path,
          '-f',
          'f32le',
          '-ar',
          '$editingSampleRate',
          '-ac',
          '2',
          '-i',
          audio.path,
          if (position != null) ...[
            '-i',
            watermarkPath,
            '-filter_complex',
            '[2:v]scale=$watermarkWidth:-2,format=rgba[credit];'
                '[0:v][credit]overlay=$position:eof_action=repeat[marked]',
          ],
          '-map',
          position == null ? '0:v:0' : '[marked]',
          '-map',
          '1:a:0',
          if (position == null) ...['-c:v', 'copy'] else ..._videoEncoding(),
          '-af',
          _masterLimiter,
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
      _validate(info, size, doc.totalFrames, audio: true);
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
    EditingDocument doc,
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
      await _block(
        doc,
        range,
        block,
        token,
        progress,
        part: part,
        preview: true,
      );
      await File('${block.path}/${part.filename}').copy(destination.path);
      await _store(block, cached);
    } finally {
      if (await block.exists()) {
        await block.delete(recursive: true);
      }
    }
  }

  static List<String> _videoEncoding({bool preview = false}) => [
    '-c:v',
    'libx264',
    '-preset',
    preview ? 'ultrafast' : 'veryfast',
    '-crf',
    preview ? '23' : '20',
    '-pix_fmt',
    'yuv420p',
    '-video_track_timescale',
    '${editingFps * 1000}',
  ];

  /// 预览块使用最快档编码。
  List<String> _videoOutput(
    (int, int) size,
    int count,
    String path, {
    bool preview = false,
  }) => [
    '-an',
    ..._videoEncoding(preview: preview),
    '-r',
    '$editingFps',
    '-frames:v',
    '$count',
    '-g',
    '120',
    '-keyint_min',
    '120',
    '-sc_threshold',
    '0',
    '-bf',
    '0',
    '-flags',
    '+cgop',
    path,
  ];

  /// 滤镜参数里的路径：统一正斜杠并转义冒号（Windows 盘符）。
  static String _filterPath(String path) =>
      path.replaceAll('\\', '/').replaceAll(':', '\\:').replaceAll("'", '');

  /// 按画面宽度折行；中日韩字符按一个字宽、其他按半个字宽估算。
  static List<String> _wrap(String text, double limit) {
    final lines = <String>[];
    for (final paragraph in text.trim().split('\n')) {
      var line = StringBuffer();
      var width = 0.0;
      for (final rune in paragraph.runes) {
        final w = rune < 0x2E80 ? .55 : 1.0;
        if (width + w > limit && line.isNotEmpty) {
          lines.add(line.toString());
          line = StringBuffer();
          width = 0;
        }
        line.writeCharCode(rune);
        width += w;
      }
      lines.add(line.toString());
    }
    return lines.where((l) => l.trim().isNotEmpty).toList();
  }

  Future<void> _block(
    EditingDocument doc,
    _BlockRange range,
    Directory dir,
    MediaCancellation token,
    EditingProgress progress, {
    EditingRenderPart? part,
    bool preview = false,
    Future<void> Function(EditingClip clip, File pcm)? inspectClip,
  }) async {
    final (:start, :count, :size, :subtitles) = range;
    final includeVideo = part != EditingRenderPart.audio;
    final includeAudio = part != EditingRenderPart.video;
    final seconds = editingSeconds(count);
    var video = '${dir.path}/base.mp4';
    var audio = '${dir.path}/base.f32';
    Future<void> run(List<String> args) =>
        runner.execute(args, probe: false, cancellation: token);
    if (includeVideo) {
      await run([
        '-y',
        '-f',
        'lavfi',
        '-i',
        'color=c=black:s=${size.$1}x${size.$2}:r=$editingFps:d=$seconds',
        ..._videoOutput(size, count, video, preview: preview),
      ]);
    }
    if (includeAudio) {
      await run([
        '-y',
        '-f',
        'lavfi',
        '-i',
        'anullsrc=r=$editingSampleRate:cl=stereo',
        '-af',
        'atrim=end_sample=${count * editingSamplesPerFrame}',
        '-f',
        'f32le',
        audio,
      ]);
    }
    // 画面自下而上叠：视频轨按层级，字幕最后压在最上面；音频顺序不影响混音。
    int rank(EditingTrack t) => switch (t.kind) {
      'video' => t.order,
      'text' => 1000 + t.order,
      _ => 2000 + t.order,
    };
    final clips =
        doc.clips
            .where((c) => c.startFrame < start + count && c.endFrame > start)
            .toList()
          ..sort(
            (a, b) => rank(
              doc.track(a.trackId),
            ).compareTo(rank(doc.track(b.trackId))),
          );
    for (var i = 0; i < clips.length; i++) {
      _check(token);
      final c = clips[i];
      final content = c.content;
      final media = c.media;
      final track = doc.track(c.trackId);
      final mixAudio = includeAudio && _hasAudio(track, content);
      final drawVideo =
          includeVideo && !track.hidden && content is! EditingAudioContent;
      if (!mixAudio && !drawVideo) {
        continue;
      }
      final first = math.max(start, c.startFrame);
      final frames = math.min(start + count, c.endFrame) - first;
      final elapsed = first - c.startFrame;
      final delay = first - start;
      // FFmpeg 由时间戳换算出的 t 可能比整帧秒数小一点浮点误差，
      // 两端都按半帧取界，否则片段首帧会被漏掉而露出底下的黑底。
      final window =
          'between(t,${editingSeconds(delay) - 1 / (2 * editingFps)},${editingSeconds(delay + frames) - 1 / (2 * editingFps)})';
      token.onProgress = (d) => progress(
        'render',
        (i + (d.inMicroseconds / 1000000 / seconds).clamp(0, 1)) /
            (clips.length + 1),
      );
      // 淡入淡出按片段内帧号计算，跨块时从已过去的帧数接着算。
      String fade(String n, int samplesPerFrame) {
        final scale = samplesPerFrame;
        final fadeIn = media!.fadeInFrames == 0
            ? '1'
            : 'min(1,($n+${elapsed * scale})/${media.fadeInFrames * scale})';
        final fadeOut = media.fadeOutFrames == 0
            ? '1'
            : 'min(1,(${(c.durationFrames - elapsed) * scale}-$n)/${media.fadeOutFrames * scale})';
        return '$fadeIn*$fadeOut';
      }

      Future<void> mix(String path, double inputStart) async {
        final next = '${dir.path}/mix-$i.f32';
        final stem = File('${dir.path}/stem-$i.f32');
        final tap = inspectClip == null
            ? '[a];'
            : ',asplit[a][tap];[tap]apad,atrim=end_sample=${count * editingSamplesPerFrame}[stem];';
        final envelope =
            '${math.pow(10, media!.gainDb / 20)}*${fade('n', editingSamplesPerFrame)}';
        await run([
          '-y',
          '-f',
          'f32le',
          '-ar',
          '$editingSampleRate',
          '-ac',
          '2',
          '-i',
          audio,
          '-ss',
          '$inputStart',
          '-i',
          path,
          '-filter_complex',
          '[1:a:0]asetpts=PTS-STARTPTS,aresample=$editingSampleRate,aformat=sample_fmts=flt:channel_layouts=stereo,'
              '${_tempo(media.speed)}apad,atrim=end_sample=${frames * editingSamplesPerFrame},aeval=\'val(0)*$envelope|val(1)*$envelope\','
              'adelay=${delay * editingSamplesPerFrame}S:all=1$tap[0:a][a]amix=inputs=2:duration=first:normalize=0,'
              'atrim=end_sample=${count * editingSamplesPerFrame}[out]',
          '-map',
          '[out]',
          '-f',
          'f32le',
          next,
          if (inspectClip != null) ...[
            '-map',
            '[stem]',
            '-f',
            'f32le',
            stem.path,
          ],
        ]);
        if (inspectClip != null) {
          await inspectClip(c, stem);
          await stem.delete();
        }
        await File(audio).delete();
        audio = next;
      }

      if (content is EditingTextContent) {
        if (!burns(track, c, subtitles)) {
          continue;
        }
        final title = content.style == 'title';
        final transform = content.transform;
        final short = math.min(size.$1, size.$2);
        final fontSize = math.max(
          1,
          (short * (title ? .075 : .05) * transform.scale).round(),
        );
        final lineHeight = fontSize * 1.4;
        final lines = _wrap(content.text, size.$1 * .84 / fontSize);
        final block = lines.length * lineHeight;
        // 锚点按文字块定位；每行按 anchorX 对齐，左/中/右对齐无需知道整块宽度。
        final left = (size.$1 * transform.x).round();
        final top = size.$2 * transform.y - block * transform.anchorY;
        final opacity = content.opacity;
        final font = _filterPath(await bundledFontFile());
        final filters = <String>[];
        for (var j = 0; j < lines.length; j++) {
          final file = File('${dir.path}/text-$i-$j.txt');
          await file.writeAsString(lines[j]);
          filters.add(
            "drawtext=fontfile='$font':textfile='${_filterPath(file.path)}':"
            'expansion=none:fontsize=$fontSize:fontcolor=white@$opacity:'
            'borderw=${math.max(1, fontSize ~/ 18)}:'
            'bordercolor=black@${.6 * opacity}:'
            'shadowcolor=black@${.5 * opacity}:shadowx=0:shadowy=1:'
            'x=$left-text_w*${transform.anchorX}:'
            'y=${(top + j * lineHeight).round()}:'
            "enable='$window'",
          );
        }
        final next = '${dir.path}/layer-$i.mp4';
        await run([
          '-y',
          '-i',
          video,
          '-vf',
          filters.join(','),
          ..._videoOutput(size, count, next, preview: preview),
        ]);
        await File(video).delete();
        video = next;
        continue;
      }
      final source = media!.source;
      final path = projects.library.resolvePath(
        await projects.sourcePath(source.assetId),
      );
      final inputStart = media.sourceUsAt(elapsed) / 1000000;
      if (drawVideo && content is EditingVideoContent) {
        final next = '${dir.path}/layer-$i.mp4';
        final w = math.max(
          2,
          (size.$1 * content.transform.scale / 2).round() * 2,
        );
        final h = math.max(
          2,
          (size.$2 * content.transform.scale / 2).round() * 2,
        );
        // 图层框的锚点落在归一化坐标上，素材在框内等比居中。
        final t = content.transform;
        final position =
            'x=W*${t.x}-$w*${t.anchorX}+($w-w)/2:'
            'y=H*${t.y}-$h*${t.anchorY}+($h-h)/2';
        final alpha = media.fadeInFrames == 0 && media.fadeOutFrames == 0
            ? 'colorchannelmixer=aa=${content.opacity}'
            : "geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':"
                  "a='alpha(X,Y)*${content.opacity}*${fade('N', 1)}'";
        await run([
          '-y',
          '-i',
          video,
          if (source.mediaType == 'image') ...[
            '-loop',
            '1',
          ] else ...[
            '-ss',
            '$inputStart',
          ],
          '-i',
          path,
          '-filter_complex',
          '[1:v:0]setpts=(PTS-STARTPTS)/${media.speed},fps=$editingFps,trim=end_frame=$frames,'
              'scale=$w:$h:force_original_aspect_ratio=decrease,setsar=1,format=rgba,'
              '$alpha,setpts=PTS+$delay/$editingFps/TB[fg];'
              '[0:v][fg]overlay=$position:'
              "eof_action=pass:repeatlast=0:enable='$window'[v]",
          '-map',
          '[v]',
          ..._videoOutput(size, count, next, preview: preview),
        ]);
        await File(video).delete();
        video = next;
      }
      if (mixAudio) {
        await mix(path, inputStart);
      }
    }
    if (includeVideo) {
      final output = await File(video).rename('${dir.path}/video.mp4');
      final info = await projects.library.media.probe(
        output.path,
        cancellation: token,
      );
      _validate(info, size, count, audio: false);
    }
    if (includeAudio) {
      final output = await File(audio).rename('${dir.path}/audio.f32');
      if (await output.length() != count * editingSamplesPerFrame * 2 * 4) {
        throw const MediaException(MediaFailure.encoding_failed);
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
    int frames, {
    required bool audio,
  }) {
    if (info.width != size.$1 ||
        info.height != size.$2 ||
        info.frameRate != editingFps ||
        info.videoCodec != 'h264' ||
        info.pixelFormat != 'yuv420p' ||
        info.frameCount != frames ||
        info.timeBase != '1/${editingFps * 1000}' ||
        (info.duration.inMicroseconds - editingMicroseconds(frames)).abs() >
            1000000 / editingFps ||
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
  Future<void> dispose() async {
    await _preview?.cancel();
    await _tail;
  }
}
