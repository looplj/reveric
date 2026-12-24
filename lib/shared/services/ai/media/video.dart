// 职责: 在授权视频区间内分析画面变化、选择概览帧或逐帧交付检查拼图。
// 关联文件:
//   lib/shared/services/ai/tools_media.dart
//   lib/shared/services/ai/media/frames.dart
//   lib/shared/services/ai/media/overview.dart
//   lib/shared/services/production/ffmpeg_runner.dart
//   lib/shared/services/production/contact_sheet.dart
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import '../../../models/production/media.dart';
import '../../production/contact_sheet.dart';
import '../../production/ffmpeg_runner.dart';
import '../files/session_files.dart';
import 'frames.dart';

part 'overview.dart';

const _scanFps = 8;
const _stepUs = 1000000 ~/ _scanFps;
const _width = 160, _height = 96;
const _frameBytes = _width * _height * 3;

void _check(MediaCancellation cancellation) {
  if (cancellation.cancelled) {
    throw const MediaException(MediaFailure.cancelled);
  }
}

Future<Map<String, dynamic>> readVideoInterval(
  FfmpegRunner runner,
  SessionFiles files,
  String sessionId,
  File source,
  String action,
  Map<String, dynamic> options,
  MediaCancellation cancellation,
) async {
  final watch = action == 'watch';
  if (!watch && action != 'inspect' && action != 'visualize') {
    throw const FormatException('Unknown video action.');
  }
  final start = options['start_ms'], end = options['end_ms'];
  final offset = options.containsKey('offset') ? options['offset'] : 0;
  final limit = watch ? 10000 : 60000;
  if (start is! int ||
      end is! int ||
      start < 0 ||
      end <= start ||
      end - start > limit) {
    throw FormatException('Use a positive video interval of up to $limit ms.');
  }
  if (offset is! int ||
      offset < 0 ||
      (!watch && options.containsKey('offset'))) {
    throw const FormatException(
      'Only watch accepts a nonnegative frame offset.',
    );
  }

  _check(cancellation);
  // 不允许图片序列、播放列表和网络协议。只选第一条非封面视频轨。
  const input = [
    '-v',
    'error',
    '-protocol_whitelist',
    'file',
    '-format_whitelist',
    'mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,avi,mpegts,mpeg,flv',
  ];
  final probe = await runner.execute(
    [...input, '-of', 'json', '-show_format', '-show_streams', source.path],
    probe: true,
    cancellation: cancellation,
  );
  _check(cancellation);
  final media = MediaInfo.fromProbe(jsonDecode(probe) as Map<String, dynamic>);
  final durationMs = (media.duration.inMicroseconds + 999) ~/ 1000;
  if (!media.hasVideo || durationMs < end) {
    throw const FormatException('Use an interval within the video duration.');
  }
  final temporary = await Directory.systemTemp.createTemp('reveric_video_');
  try {
    final startUs = start * 1000, endUs = end * 1000;
    final raw = File('${temporary.path}/scan.rgb');
    final result = <String, dynamic>{
      'ok': true,
      'start_ms': start,
      'end_ms': end,
      'duration_ms': durationMs,
    };

    // 同一时间基控制选帧及记录编码前后的实际 PTS，避免 VFR 用平均帧率换算。
    Future<List<int>> decode(
      String select,
      int maximum, {
      bool scan = false,
    }) async {
      _check(cancellation);
      final times = File('${temporary.path}/${scan ? "scan" : "sheet"}.pts');
      final scale = scan
          ? 'scale=$_width:$_height'
          : 'scale=640:640:force_original_aspect_ratio=decrease';
      await runner.execute(
        [
          '-nostdin',
          ...input,
          '-copyts',
          '-start_at_zero',
          '-ss',
          '${start}ms',
          '-i',
          source.path,
          '-map',
          '0:V:0',
          '-an',
          '-sn',
          '-dn',
          '-vf',
          "settb=AVTB,trim=start_pts=$startUs:end_pts=$endUs,"
              "select='$select',$scale,setsar=1",
          '-frames:v',
          '$maximum',
          '-fps_mode',
          'passthrough',
          '-enc_time_base',
          '1:1000000',
          '-stats_mux_pre',
          times.path,
          '-stats_mux_pre_fmt',
          '{pts}',
          if (scan) ...[
            '-pix_fmt',
            'rgb24',
            '-f',
            'rawvideo',
            raw.path,
          ] else
            '${temporary.path}/frame-%d.png',
        ],
        probe: false,
        cancellation: cancellation,
      );
      _check(cancellation);
      final pts = (await times.readAsLines()).map(int.parse).toList();
      if (pts.isEmpty) {
        throw const FormatException('No frames at this interval and offset.');
      }
      if (pts.length > maximum || pts.first < startUs || pts.last >= endUs) {
        throw const FormatException('Invalid video frame timestamps.');
      }
      for (var i = 1; i < pts.length; i++) {
        if (pts[i] < pts[i - 1]) {
          throw const FormatException('Non-monotonic video frame timestamps.');
        }
      }
      return pts;
    }

    final List<int> times;
    final List<String> reasons;
    if (watch) {
      final page = await decode('gte(n,$offset)', contactSheetMaxFrames + 1);
      times = page.take(contactSheetMaxFrames).toList();
      reasons = List.filled(times.length, 'continuous');
      final more = page.length > times.length;
      result.addAll({
        'offset': offset,
        'has_more': more,
        if (more) 'next_offset': offset + times.length,
      });
    } else {
      // 每个采样窗口只取第一张真实画面，不复制低帧率视频的帧。
      final pts = await decode(
        'isnan(prev_selected_pts)+gt(floor((pts-$startUs)/$_stepUs),'
        'floor((prev_selected_pts-$startUs)/$_stepUs))',
        (endUs - startUs + _stepUs - 1) ~/ _stepUs,
        scan: true,
      );
      final analysis = await _scan(
        raw,
        pts,
        overviewMs: action == 'visualize' ? end - start : null,
      );
      _check(cancellation);
      result.addAll({
        'scan_fps': _scanFps,
        'scanned_frames': pts.length,
        'scene_cuts_ms': analysis.cuts,
      });
      if (action == 'inspect') {
        return {
          ...result,
          'static_spans': analysis.spans,
          'change_peaks': analysis.peaks,
        };
      }
      final selected = analysis.selection.keys.toList()..sort();
      times = await decode(
        selected.map((i) => 'eq(pts,${pts[i]})').join('+'),
        selected.length,
      );
      if (times.length != selected.length ||
          !selected.indexed.every((pair) => times[pair.$1] == pts[pair.$2])) {
        throw const FormatException(
          'Sample timestamps changed during decoding.',
        );
      }
      reasons = [for (final i in selected) analysis.selection[i]!];
    }

    final captures = <Uint8List>[];
    for (var i = 1; i <= times.length; i++) {
      _check(cancellation);
      captures.add(await File('${temporary.path}/frame-$i.png').readAsBytes());
    }
    final size = img.PngDecoder().startDecode(captures.first);
    if (size == null) {
      throw const MediaException(MediaFailure.encoding_failed);
    }
    final sheet = await composeContactSheet(
      captures,
      [
        for (final (i, us) in times.indexed)
          {
            'label': frameTimeLabel(us ~/ 1000),
            'timestamp_ms': us ~/ 1000,
            'timestamp_us': us,
            'reason': reasons[i],
          },
      ],
      size.width,
      size.height,
    );
    return {
      ...result,
      ...await deliverFrameSheet(files, sessionId, sheet, cancellation),
    };
  } finally {
    await temporary.delete(recursive: true);
  }
}

typedef _Change = ({double global, double local, double ratio});

/// 按 8×8 分块。每个通道取 SSIM 差异与颜色绝对差的较大者，避免均匀变色漏检。
_Change _compare(Uint8List a, Uint8List b) {
  const side = 8, pixels = side * side, blocks = _width * _height ~/ pixels;
  var total = 0.0, peak = 0.0, changed = 0;
  for (var y = 0; y < _height; y += side) {
    for (var x = 0; x < _width; x += side) {
      var delta = 0.0;
      for (var channel = 0; channel < 3; channel++) {
        var sx = 0, sy = 0, xx = 0, yy = 0, xy = 0, absolute = 0;
        for (var row = y; row < y + side; row++) {
          var index = (row * _width + x) * 3 + channel;
          for (var col = 0; col < side; col++, index += 3) {
            final u = a[index], v = b[index];
            sx += u;
            sy += v;
            xx += u * u;
            yy += v * v;
            xy += u * v;
            absolute += (u - v).abs();
          }
        }
        final u = sx / pixels, v = sy / pixels;
        final luminance = (2 * u * v + 6.5025) / (u * u + v * v + 6.5025);
        final structure =
            (2 * (xy / pixels - u * v) + 58.5225) /
            ((xx + yy) / pixels - u * u - v * v + 58.5225);
        delta += math.max(1 - luminance * structure, absolute / (pixels * 255));
      }
      delta = math.min(1.0, delta / 3);
      total += delta;
      peak = math.max(peak, delta);
      if (delta > 0.10) {
        changed++;
      }
    }
  }
  return (global: total / blocks, local: peak, ratio: changed / blocks);
}

typedef _Analysis = ({
  List<int> cuts,
  List<Map<String, dynamic>> spans,
  List<Map<String, dynamic>> peaks,
  Map<int, String> selection,
});

Future<_Analysis> _scan(File file, List<int> pts, {required int? overviewMs}) =>
    Isolate.run(() => _analyze(file, pts, overviewMs));

_Analysis _analyze(File file, List<int> pts, int? overviewMs) {
  final raw = file.readAsBytesSync();
  if (raw.length != _frameBytes * pts.length) {
    throw const FormatException('Incomplete video scan.');
  }
  Uint8List frame(int i) =>
      Uint8List.sublistView(raw, i * _frameBytes, (i + 1) * _frameBytes);
  final signatures = List.generate(pts.length, (i) => _Fingerprint(frame(i)));
  final steps = <_Change>[(global: 0, local: 0, ratio: 0)];
  final changes = <int, _Change>{};
  final spans = <Map<String, dynamic>>[];
  var stillStart = 0;
  void finishSpan(int i) {
    if (pts[i] - pts[stillStart] >= 500000) {
      spans.add({
        'start_ms': pts[stillStart] ~/ 1000,
        'end_ms': pts[i] ~/ 1000,
      });
    }
  }

  for (var i = 1; i < pts.length; i++) {
    var delta = _compare(frame(i - 1), frame(i));
    steps.add(delta);
    // 相邻帧变化很小时，再对照静止段起点，避免漏掉渐变。
    if (i > stillStart + 1 && delta.global <= 0.012 && delta.local <= 0.16) {
      delta = _compare(frame(stillStart), frame(i));
    }
    if (delta.global > 0.012 || delta.local > 0.16) {
      changes[i] = delta;
      finishSpan(i - 1);
      stillStart = i;
    }
  }
  finishSpan(pts.length - 1);

  // 连续运镜也会造成大面积像素错位。用相邻变化的突增或色彩分布突变确认切点。
  final cuts = <int>{};
  for (var i = 1; i < steps.length; i++) {
    final step = steps[i];
    if (step.global <= 0.38 || step.ratio <= 0.65) {
      continue;
    }
    final neighbor = math.max(
      steps[i - 1].global,
      i + 1 < steps.length ? steps[i + 1].global : 0.0,
    );
    final color = signatures[i].colorDistance(signatures[i - 1]);
    if (step.global > neighbor + 0.12 ||
        (step.global > neighbor && color > 0.2) ||
        color > 0.5) {
      cuts.add(i);
    }
  }
  return (
    cuts: [for (final i in cuts) pts[i] ~/ 1000],
    spans: spans,
    peaks: overviewMs == null ? _changePeaks(pts, changes, cuts) : const [],
    selection: overviewMs == null
        ? const {}
        : _selectOverview(pts, signatures, changes, cuts, overviewMs),
  );
}

List<Map<String, dynamic>> _changePeaks(
  List<int> pts,
  Map<int, _Change> changes,
  Set<int> cuts,
) {
  final peaks = <Map<String, dynamic>>[];
  double score(int i) {
    final d = changes[i]!;
    return d.global + d.local * 0.5;
  }

  final ranked = changes.keys.toList()
    ..sort((a, b) {
      if (cuts.contains(a) != cuts.contains(b)) {
        return cuts.contains(a) ? -1 : 1;
      }
      final order = score(b).compareTo(score(a));
      return order == 0 ? a.compareTo(b) : order;
    });
  final ordinary = <int>[];
  for (final best in ranked) {
    if (peaks.length == contactSheetMaxFrames) {
      break;
    }
    if (!cuts.contains(best)) {
      if (ordinary.any((i) => (pts[i] - pts[best]).abs() < 250000)) {
        continue;
      }
      ordinary.add(best);
    }
    final d = changes[best]!;
    peaks.add({
      'timestamp_ms': pts[best] ~/ 1000,
      'global_change': double.parse(d.global.toStringAsFixed(4)),
      'local_change': double.parse(d.local.toStringAsFixed(4)),
      'changed_ratio': double.parse(d.ratio.toStringAsFixed(4)),
    });
  }
  peaks.sort(
    (a, b) => (a['timestamp_ms'] as int).compareTo(b['timestamp_ms'] as int),
  );
  return peaks;
}
