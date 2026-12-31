// 职责: 按原素材测量对白和音乐的响度，将有声区间映射成跟随剪辑的音乐避让包络。
// 关联文件:
//   lib/shared/models/editing/auto_mix.dart
//   lib/shared/services/editing/render_task.dart
//   lib/shared/services/editing/service.dart
//   lib/shared/services/production/ffmpeg_runner.dart
// 遵循的 Rules:
//   .agents/rules/performance.md
//   .agents/rules/file-access.md
import 'dart:math' as math;
import '../../models/editing/document.dart';
import '../../models/production/media.dart';
import '../production/ffmpeg_runner.dart';
import 'service.dart';

/// 对单个文件扫描一次。静音检测只用于独立对白轨，不猜测混合原声中的语音。
Future<EditingAutoMix> analyzeEditingMix(
  EditingProjects projects,
  EditingDocument document, {
  required MediaCancellation cancellation,
  double targetLufs = -16,
  double duckDb = 10,
  FfmpegRunner? runner,
}) async {
  EditingAutoMix.checkTargets(targetLufs, duckDb);
  if (cancellation.cancelled) {
    throw const MediaException(MediaFailure.cancelled);
  }
  final sources = <String, EditingSource>{};
  for (final clip in document.clips) {
    final track = document.track(clip.trackId);
    if (track.muted ||
        (track.role != EditingRole.dialogue &&
            track.role != EditingRole.music)) {
      continue;
    }
    final source = clip.media!.source;
    sources[source.assetId] = source;
  }
  final ffmpeg = runner ?? FfmpegRunner();
  final measurements = <MeasuredAudio>[];
  for (final source in sources.values) {
    if (cancellation.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    if (projects is! EditingService) {
      throw UnsupportedError('Audio analysis requires local editing media');
    }
    final path = projects.library.resolvePath(
      await projects.sourcePath(source.assetId),
    );
    if (cancellation.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    // 补足短对白的 400 ms 响度窗口。静音检测在补齐前运行，时间戳从零开始。
    final report = await ffmpeg.execute(
      [
        '-hide_banner',
        '-nostats',
        '-loglevel',
        'info',
        '-i',
        path,
        '-map',
        '0:a:0',
        '-af',
        'asetpts=PTS-STARTPTS,aresample=$editingSampleRate,aformat=channel_layouts=stereo,'
            'silencedetect=noise=-48dB:d=0.16,apad=whole_dur=0.5,'
            'loudnorm=I=$targetLufs:TP=-1:print_format=json',
        '-f',
        'null',
        '-',
      ],
      probe: false,
      cancellation: cancellation,
    );
    if (cancellation.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    final measurement = parseMixMeasurement(source, report);
    if (measurement != null) {
      measurements.add(measurement);
    }
  }
  final measured = {for (final s in measurements) s.assetId: s};
  return EditingAutoMix(
    targetLufs: targetLufs,
    duckDb: duckDb,
    sources: measurements,
    hasDialogue: _speech(document, measured).isNotEmpty,
    lockedTrackIds: document.tracks.where((t) => t.locked).map((t) => t.id),
  );
}

/// FFmpeg 的信息日志可能夹杂多段原生诊断，仅提取 loudnorm 和 silencedetect 的字段。
MeasuredAudio? parseMixMeasurement(EditingSource source, String output) {
  double read(String field) {
    final match = RegExp(
      '"$field"\\s*:\\s*"([^"]+)"',
    ).allMatches(output).lastOrNull;
    if (match == null) {
      throw FormatException('Missing FFmpeg loudnorm field $field');
    }
    final value = match[1]!;
    return value == '-inf' ? double.negativeInfinity : double.parse(value);
  }

  final loudness = read('input_i');
  final peak = read('input_tp');
  if (loudness == double.negativeInfinity || peak == double.negativeInfinity) {
    return null;
  }
  var cursor = 0;
  final active = <(int, int)>[];
  final events = RegExp(r'silence_(start|end):\s*([\d.eE+\-]+)');
  for (final m in events.allMatches(output)) {
    final point = (double.parse(m[2]!) * 1000000).round().clamp(
      0,
      source.durationUs,
    );
    if (m[1] == 'start') {
      if (point > cursor) {
        active.add((cursor, point));
      }
      cursor = source.durationUs;
    } else {
      cursor = point;
    }
  }
  if (cursor < source.durationUs) {
    active.add((cursor, source.durationUs));
  }
  return MeasuredAudio(
    assetId: source.assetId,
    lufs: loudness,
    peakDbtp: peak,
    activeUs: active,
  );
}

Iterable<(double, double)> _speech(
  EditingDocument doc,
  Map<String, MeasuredAudio> measured,
) sync* {
  final tracks = {
    for (final t in doc.tracks)
      if (t.role == EditingRole.dialogue && !t.muted) t.id,
  };
  for (final c in doc.clips) {
    if (!tracks.contains(c.trackId)) {
      continue;
    }
    final media = c.media!;
    final source = measured[media.source.assetId];
    if (source == null) {
      continue;
    }
    final first = media.sourceInUs;
    final last = c.sourceEndUsAt(doc.fps)!;
    double time(int us) =>
        c.startFrame / doc.fps + (us - first) / (1000000 * media.speed);
    for (final (a, b) in source.activeUs) {
      if (a >= last) {
        break;
      }
      if (b > first) {
        yield (time(math.max(a, first)), time(math.min(b, last)));
      }
    }
  }
}

/// 一次渲染共享一个包络，随机定位和分块都以工程绝对时间计算。
class EditingMixEnvelope {
  EditingMixEnvelope(EditingDocument doc) : _fps = doc.fps, _mix = doc.autoMix {
    final mix = _mix;
    if (mix == null) {
      return;
    }
    final spans = _speech(doc, mix.sources).toList()
      ..sort((a, b) => a.$1.compareTo(b.$1));
    for (final (a, b) in spans) {
      if (_speechRanges.isNotEmpty && a - _speechRanges.last.$2 <= 1.2) {
        final last = _speechRanges.removeLast();
        _speechRanges.add((last.$1, math.max(last.$2, b)));
      } else {
        _speechRanges.add((a, b));
      }
    }
    if (_speechRanges.isEmpty) {
      return;
    }
    for (final clip in doc.clips) {
      final track = doc.track(clip.trackId);
      if (track.muted || mix.lockedTrackIds.contains(track.id)) {
        continue;
      }
      final music = track.role == EditingRole.music;
      if (!music && track.role != EditingRole.dialogue) {
        continue;
      }
      final source = mix.sources[clip.media!.source.assetId];
      if (source == null) {
        continue;
      }
      // 按素材统一增益，同一段表演剪开后保留轻重变化。音乐只衰减，避免抬高底噪。
      final desired = mix.targetLufs - (music ? 4 : 0) - source.lufs;
      final ceiling = math.min(music ? 0.0 : 12.0, -1 - source.peakDbtp);
      _gains[clip.id] = (desired.clamp(-60.0, math.max(-60.0, ceiling)), music);
    }
  }
  final int _fps;
  final EditingAutoMix? _mix;
  final _speechRanges = <(double, double)>[];
  final _gains = <String, (double, bool)>{};

  double gainDb(EditingClip clip, int frame) {
    final gain = _gains[clip.id];
    if (gain == null) {
      return 0;
    }
    if (!gain.$2 || _mix!.duckDb == 0) {
      return gain.$1;
    }
    final t = frame / _fps;
    var lo = 0, hi = _speechRanges.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (_speechRanges[mid].$2 + .65 < t) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo == _speechRanges.length) {
      return gain.$1;
    }
    final (start, end) = _speechRanges[lo];
    final amount = math
        .min((t - start + .18) / .18, (end + .65 - t) / .65)
        .clamp(0.0, 1.0);
    final smooth = amount * amount * (3 - 2 * amount);
    return gain.$1 - _mix.duckDb * smooth;
  }
}
