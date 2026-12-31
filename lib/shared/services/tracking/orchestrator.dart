// 职责: 对源视频执行点框分割与双向跟踪，保存带原帧时间戳的蒙版和边界。
// 关联文件:
//   lib/shared/services/tracking/models.dart
//   lib/shared/services/tracking/selection.dart
//   lib/shared/services/depth/timeline.dart
//   lib/shared/services/production/ffmpeg_runner.dart
//   third/depth-native/tracking.cpp
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:path/path.dart' as p;

import '../../logger/app_logger.dart';
import '../../utils/storage_paths.dart';
import '../depth/model.dart';
import '../depth/native_runner.dart';
import '../depth/timeline.dart';
import '../editing/disk_space.dart';
import '../production/ffmpeg_runner.dart';
import 'models.dart';
import 'selection.dart';

final _log = AppLogger.forModule('Tracking');

class TrackingResult {
  const TrackingResult(
    this.id,
    this.mask,
    this.keys,
    this.timestampsUs,
    this.boxes,
    this.cached,
  );
  final String id;
  final File mask;
  final List<Map<String, dynamic>> keys;
  final List<int> timestampsUs;
  final List<List<double>?> boxes;
  final bool cached;
}

Future<String> _digest(File file, MediaCancellation token) async {
  checkDepthCancellation(token);
  final hash = await sha256
      .bind(
        file.openRead().map((bytes) {
          checkDepthCancellation(token);
          return bytes;
        }),
      )
      .first;
  checkDepthCancellation(token);
  return hash.toString();
}

String _id(String hash, List<Map<String, dynamic>> keys) => sha256
    .convert(utf8.encode(jsonEncode(['sam-v1', samRevision, hash, keys])))
    .toString();

typedef _FileStamp = (int, DateTime, DateTime);

/// 同一会话的连续只读翻页复用一次已验证的结果。纠正和应用效果始终重新校验。
class TrackingPages {
  ({String input, int next, TrackingResult result, List<_FileStamp> stamps})?
  _last;
  Timer? _expiry;
  bool _disposed = false;

  void dispose() {
    _disposed = true;
    _expiry?.cancel();
    _last = null;
  }

  Future<TrackingResult> read(
    TrackingOrchestrator tracker, {
    required String input,
    required String id,
    required int offset,
    required int limit,
    required MediaCancellation token,
  }) async {
    checkDepthCancellation(token);
    final previous = _last;
    final stamps = await tracker._stamps(input, id);
    checkDepthCancellation(token);
    final reuse =
        previous != null &&
        previous.input == input &&
        previous.next == offset &&
        previous.result.id == id &&
        listEquals(previous.stamps, stamps);
    final result = reuse
        ? previous.result
        : await tracker.inspect(input: input, id: id, token: token);
    _expiry?.cancel();
    _last = null;
    if (!_disposed && offset + limit < result.boxes.length) {
      _last = (
        input: input,
        next: offset + limit,
        result: result,
        stamps: stamps,
      );
      _expiry = Timer(const Duration(minutes: 1), () => _last = null);
    }
    return result;
  }
}

class TrackingOrchestrator {
  TrackingOrchestrator() : _executable = null, _testRoot = null;

  @visibleForTesting
  TrackingOrchestrator.forTest(this._executable, this._testRoot);

  final String? _executable;
  final Directory? _testRoot;
  static bool get supported => Platform.isMacOS || Platform.isWindows;
  static bool _running = false;
  Directory get _root =>
      _testRoot ??
      Directory(p.join(RevericPaths.supportRoot, 'cache', 'tracking'));

  void _validateId(String id) {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(id)) {
      throw const FormatException('Invalid subject track id');
    }
  }

  Future<List<_FileStamp>> _stamps(String input, String id) {
    _validateId(id);
    final folder = p.join(_root.path, id);
    final paths = [
      input,
      p.join(folder, 'mask.mp4'),
      p.join(folder, 'track.json'),
    ];
    return Future.wait(
      paths.map((path) async {
        final stat = await FileStat.stat(path);
        if (stat.type != FileSystemEntityType.file) {
          throw FileSystemException('Tracking file unavailable', path);
        }
        return (stat.size, stat.modified, stat.changed);
      }),
    );
  }

  Future<TrackingResult> inspect({
    required String input,
    required String id,
    required MediaCancellation token,
  }) async {
    _validateId(id);
    return _read(id, await _digest(File(input), token), token);
  }

  Future<TrackingResult> _read(
    String id,
    String sourceHash,
    MediaCancellation token,
  ) async {
    final folder = p.join(_root.path, id);
    final data =
        jsonDecode(await File(p.join(folder, 'track.json')).readAsString())
            as Map;
    final times = (data['frames'] as List).cast<int>();
    final keys = trackingKeys(
      (data['keys'] as List).cast<Map<String, dynamic>>(),
      times.length,
    );
    final boxes = (data['boxes'] as List)
        .map((b) => (b as List?)?.cast<double>())
        .toList();
    final mask = File(p.join(folder, 'mask.mp4'));
    if (_id(sourceHash, keys) != id ||
        boxes.length != times.length ||
        times.first != 0 ||
        boxes.any(
          (b) =>
              b != null &&
              (b.length != 4 ||
                  b.any((v) => !v.isFinite || v < 0 || v > 1) ||
                  b[0] >= b[2] ||
                  b[1] >= b[3]),
        ) ||
        data['mask'] != await _digest(mask, token)) {
      throw const FormatException('Track does not match the source or mask');
    }
    return TrackingResult(id, mask, keys, times, boxes, true);
  }

  Future<TrackingResult> run({
    required String input,
    required FfmpegRunner ffmpeg,
    required MediaCancellation token,
    required List<Map<String, dynamic>> keys,
    void Function(double)? progress,
  }) async {
    if (!supported) {
      throw UnsupportedError(
        'Subject tracking requires a macOS or Windows desktop',
      );
    }
    if (_running) {
      throw StateError('Another subject tracking task is running');
    }
    _running = true;
    void report(double fraction) => progress?.call(fraction);
    Directory? temp;
    try {
      final source = File(input);
      final hash = await _digest(source, token);
      final normalized = trackingKeys(keys, 0x7fffffff);
      final id = _id(hash, normalized);
      final target = Directory(p.join(_root.path, id));
      if (await target.exists()) {
        final result = await _read(id, hash, token);
        report(1);
        return result;
      }
      final executable = _executable ?? DepthNativeRunner.bundledExecutable();
      if (!await File(executable).exists()) {
        throw const DepthException(DepthFailure.unavailable);
      }
      final timeline = await _probe(ffmpeg, input, token);
      if ((normalized.last['frame'] as int) >= timeline.frames) {
        throw const FormatException('Subject frame outside source');
      }
      await _root.create(recursive: true);
      if (editingFreeBytes(_root.path) <
          timeline.frames * 1100000 + 256 * 1024 * 1024) {
        throw const DepthException(DepthFailure.insufficient_space);
      }
      final models = Directory(p.join(_root.path, samRevision));
      final bias = await installTrackingModels(
        models,
        token,
        (fraction) => report(fraction * .15),
      );
      temp = await _root.createTemp('.job-');
      final job = temp.path;
      final rgb = p.join(job, 'input.rgb');
      await ffmpeg.execute(
        [
          '-v',
          'error',
          '-y',
          '-i',
          input,
          '-map',
          '0:v:0',
          '-an',
          '-vf',
          'scale=512:512:flags=bicubic,setsar=1',
          '-vsync',
          '0',
          '-pix_fmt',
          'rgb24',
          '-f',
          'rawvideo',
          rgb,
        ],
        probe: false,
        cancellation: token,
      );
      if (await File(rgb).length() != timeline.frames * 512 * 512 * 3 ||
          await _digest(source, token) != hash) {
        throw const DepthException(DepthFailure.invalid_video);
      }
      report(.2);
      final boxes = await _infer(
        executable,
        models.path,
        job,
        timeline.frames,
        normalized,
        bias,
        token,
        (v) => report(.2 + v * .7),
      );
      final output = await Directory(p.join(job, 'out')).create();
      final mask = File(p.join(output.path, 'mask.mp4'));
      await _encode(ffmpeg, job, timeline, mask.path, token);
      final check = await _probe(ffmpeg, mask.path, token);
      if (check.frames != timeline.frames ||
          (check.durationUs - timeline.durationUs).abs() > 2000 ||
          check.width != 512 ||
          check.height != 512 ||
          Iterable<int>.generate(check.frames).any(
            (i) => (check.timestamps[i] - timeline.timestamps[i]).abs() > 1,
          )) {
        throw const DepthException(DepthFailure.invalid_video);
      }
      await File(p.join(output.path, 'track.json')).writeAsString(
        jsonEncode({
          'frames': timeline.timestamps,
          'keys': normalized,
          'boxes': boxes,
          'mask': await _digest(mask, token),
        }),
        flush: true,
      );
      checkDepthCancellation(token);
      await output.rename(target.path);
      report(1);
      return TrackingResult(
        id,
        File(p.join(target.path, 'mask.mp4')),
        normalized,
        timeline.timestamps,
        boxes,
        false,
      );
    } finally {
      _running = false;
      if (temp != null && await temp.exists()) {
        await temp.delete(recursive: true);
      }
    }
  }
}

Future<DepthTimeline> _probe(
  FfmpegRunner runner,
  String path,
  MediaCancellation token,
) async {
  final data = await runner.execute(
    [
      '-v',
      'error',
      '-select_streams',
      'v:0',
      '-show_frames',
      '-show_streams',
      '-show_entries',
      'frame=best_effort_timestamp_time,pkt_duration_time,duration_time:frame_side_data=rotation:stream=width,height,start_time,duration:stream_side_data=rotation:stream_tags=rotate',
      '-of',
      'json',
      path,
    ],
    probe: true,
    cancellation: token,
  );
  return DepthTimeline.fromProbe(jsonDecode(data) as Map<String, dynamic>);
}

Future<void> _encode(
  FfmpegRunner ffmpeg,
  String job,
  DepthTimeline timeline,
  String output,
  MediaCancellation token,
) async {
  final concat = File(p.join(job, 'frames.ffconcat'));
  final sink = concat.openWrite();
  try {
    sink.writeln('ffconcat version 1.0');
    for (var i = 0; i < timeline.frames; i++) {
      checkDepthCancellation(token);
      final duration = i + 1 < timeline.frames
          ? timeline.timestamps[i + 1] - timeline.timestamps[i]
          : timeline.lastDurationUs;
      sink.writeln(
        "file '$i.pgm'\noption framerate 1000000\nduration ${(duration / 1000000).toStringAsFixed(6)}",
      );
    }
  } finally {
    await sink.close();
  }
  await ffmpeg.execute(
    [
      '-v',
      'error',
      '-y',
      '-f',
      'concat',
      '-safe',
      '0',
      '-i',
      concat.path,
      '-an',
      '-c:v',
      'libx264',
      '-preset',
      'fast',
      '-crf',
      '10',
      '-bf',
      '0',
      '-pix_fmt',
      'yuv420p',
      '-vsync',
      '0',
      '-enc_time_base',
      '1:1000000',
      '-bsf:v',
      "setts=duration='if(eq(N,${timeline.frames - 1}),${timeline.lastDurationUs},DURATION)'",
      '-video_track_timescale',
      '1000000',
      '-movflags',
      '+faststart',
      output,
    ],
    probe: false,
    cancellation: token,
  );
}

Future<List<List<double>?>> _infer(
  String executable,
  String models,
  String job,
  int frames,
  List<Map<String, dynamic>> keys,
  List<double> bias,
  MediaCancellation token,
  void Function(double) progress,
) async {
  final config = StringBuffer('$frames ${keys.length}\n')
    ..writeln(bias.join(' '));
  for (final k in keys) {
    final box = k['box'] as List?;
    final points = (k['points'] as List?)?.cast<List>() ?? const <List>[];
    config.writeln("${k['frame']} ${points.length + (box == null ? 0 : 2)}");
    if (box != null) {
      config.writeln('${box[0]} ${box[1]} 2 ${box[2]} ${box[3]} 3');
    }
    for (final point in points) {
      config.writeln(point.join(' '));
    }
  }
  await File(p.join(job, 'job.txt')).writeAsString(config.toString());
  checkDepthCancellation(token);
  final process = await Process.start(executable, ['--track', models, job]);
  final boxes = List<List<double>?>.filled(frames, null);
  final seen = <int>{};
  var error = '';
  final diagnostics = process.stderr.transform(utf8.decoder).forEach((text) {
    if (error.length < 8192) {
      error += text;
    }
  });
  final records = process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .forEach((line) {
        final data = line.split(' ').map(int.parse).toList();
        final index = data.first;
        if (data.length != 5 || index < 0 || index >= frames) {
          throw const FormatException('Invalid tracking output');
        }
        if (data[3] > data[1] && data[4] > data[2]) {
          boxes[index] = [for (final value in data.skip(1)) value / 512];
        }
        if (seen.add(index)) {
          progress(seen.length / frames);
        }
      });
  try {
    await token.bind(() async {
      process.kill();
      await process.exitCode;
    });
    try {
      await Future.wait([
        records,
        diagnostics,
        process.exitCode.then<void>((_) {}),
      ], eagerError: true);
    } catch (_) {
      // 解析失败会停止消费管道，先终止推理再等待进程退出。
      process.kill(ProcessSignal.sigkill);
      rethrow;
    }
    checkDepthCancellation(token);
    final code = await process.exitCode;
    if (code != 0 || seen.length != frames) {
      final detail = ffmpegFailureDetail(error, [executable, models, job]);
      _log.error('SAM failed exit=$code detail=$detail');
      throw StateError('SAM failed (exit=$code): $detail');
    }
  } finally {
    token.unbind();
    await process.stdin.close();
    await process.exitCode;
  }
  return boxes;
}
