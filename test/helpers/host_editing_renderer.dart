// 职责: 让未打包原生动态库的 Flutter 测试进程通过外部 FFmpeg 编码合成帧。
// 关联文件:
//   lib/shared/services/editing/render_service.dart
//   test/shared/production/frames_native_cases.dart
//   test/shared/services/remote_access/previews_cases.dart
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/compose/video_encoder.dart';
import 'package:reveric/shared/services/editing/service.dart';
import 'package:reveric/shared/services/editing/render_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';

// flutter_tester 不包含打包应用的 FFI 编码器，帧数据交给测试指定的 FFmpeg。
class HostEditingRenderer extends EditingRenderService {
  HostEditingRenderer(EditingService projects, FfmpegRunner runner)
    : super.withEncoder(
        projects,
        runner,
        (file, size, fps, crf, token) async =>
            _HostEncoder(file, size, fps, crf, token, runner),
      );
}

class _HostEncoder extends Fake implements ComposeVideoEncoder {
  _HostEncoder(
    this.output,
    this.size,
    this.fps,
    this.crf,
    this.token,
    this.runner,
  );
  final File output;
  final (int, int) size;
  final int fps, crf;
  final MediaCancellation token;
  final FfmpegRunner runner;
  late final File raw = File('${output.path}.rgba');
  late final sink = raw.openWrite();

  @override
  Future<void> addFrame(Uint8List rgba, int repeat) async {
    for (var i = 0; i < repeat; i++) {
      sink.add(rgba);
    }
    await sink.flush();
  }

  @override
  Future<void> finish() async {
    await sink.close();
    await runner.execute(
      [
        '-y',
        '-f',
        'rawvideo',
        '-pix_fmt',
        'rgba',
        '-s',
        '${size.$1}x${size.$2}',
        '-r',
        '$fps',
        '-i',
        raw.path,
        '-c:v',
        'libx264',
        '-preset',
        'veryfast',
        '-crf',
        '$crf',
        '-pix_fmt',
        'yuv420p',
        '-video_track_timescale',
        '${fps * 1000}',
        output.path,
      ],
      probe: false,
      cancellation: token,
    );
  }

  @override
  Future<void> dispose() async {
    await sink.close();
    if (await raw.exists()) {
      await raw.delete();
    }
  }
}
