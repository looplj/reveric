// 职责: 验证保留 VFR 采样、小批次软件解码和按访问模式生成帧内代理。
// 关联文件:
//   lib/shared/services/compose/frame_decoder.dart
//   lib/shared/services/production/ffmpeg_runner.dart

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/compose/frame_decoder.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';

class _Runner extends FfmpegRunner {
  _Runner(
    this.codec, {
    this.pixelFormat = 'unknown',
    this.rate = 60,
    this.width = 2,
    this.height = 2,
  });

  final String codec;
  final String pixelFormat;
  final int rate, width, height;
  final commands = <List<String>>[];
  int probes = 0;

  @override
  Future<String> execute(
    List<String> arguments, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    if (probe) {
      probes++;
      return '''{"streams":[{"codec_type":"video","width":$width,"height":$height,
        "codec_name":"$codec","pix_fmt":"$pixelFormat",
        "avg_frame_rate":"24/1","r_frame_rate":"$rate/1",
        "start_time":"0","duration":"12","nb_frames":"288"}],
        "format":{"duration":"12","start_time":"0"}}''';
    }
    commands.add(arguments);
    if (arguments.last.endsWith('.rgba')) {
      final count = int.parse(arguments[arguments.indexOf('-frames:v') + 1]);
      final data = Uint8List(width * height * 4 * count);
      for (int i = 3; i < data.length; i += 4) {
        data[i] = codec == 'h264' ? 255 : 128;
      }
      await File(arguments.last).writeAsBytes(data);
    } else {
      await File(arguments.last).create();
    }
    return '';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ComposeFrameDecoder> decoderFor(
    _Runner runner, {
    bool proxy = true,
  }) async {
    final dir = await Directory.systemTemp.createTemp('compose_decode_test_');
    addTearDown(() => dir.delete(recursive: true));
    final decoder = ComposeFrameDecoder(
      runner: runner,
      tempDir: dir,
      sources: {'v': await File('${dir.path}/video.mp4').create()},
      enableTextures: false,
      enableIntraProxy: proxy,
    );
    addTearDown(decoder.dispose);
    return decoder;
  }

  test(
    'full-frame scaling keeps exact bounds without widening a crop',
    () async {
      final decoder = await decoderFor(
        _Runner('h264', width: 2144, height: 1206),
      );
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder);
      final picture = recorder.endRecording();
      addTearDown(picture.dispose);
      final image = await picture.toImage(1280, 720);
      addTearDown(image.dispose);
      await decoder.preload({
        'v': [0],
      }, MediaCancellation());
      const full = ui.Rect.fromLTWH(0, 0, 1280, 720);
      expect(
        decoder.sourceRect(
          'v',
          const ui.Rect.fromLTWH(0, 0, 2144, 1206),
          image,
        ),
        full,
      );
      expect(decoder.sourceRect('v', full, image), isNot(full));
    },
  );

  test(
    'only cached video with a known opaque format can replace a composed frame',
    () async {
      for (final (codec, format, eligible) in [
        ('h264', 'yuv420p', true),
        ('prores', 'yuva444p10le', false),
        ('vp9', 'yuv420p', false), // WebM 可以另带透明通道。
        ('h264', 'unknown', false),
      ]) {
        final runner = _Runner(codec, pixelFormat: format, rate: 24);
        final decoder = await decoderFor(runner, proxy: false);
        await decoder.preload({
          'v': [0],
        }, MediaCancellation());
        final cached = decoder.getCached('v', 0)!;
        expect(
          decoder.getOpaqueVideo('v', 0),
          eligible ? same(cached) : isNull,
        );
        expect(decoder.getOpaqueVideo('v', 1), isNull);
        expect(runner.probes, 1);
        expect(runner.commands, hasLength(1));
      }
    },
  );

  test(
    'H264 batches preserve VFR resampling without starting a hardware session',
    () async {
      final runner = _Runner('h264');
      final decoder = await decoderFor(runner);
      final token = MediaCancellation();
      await decoder.preload({
        'v': [0, 0.1, 0.2, 0.3],
      }, token);
      await decoder.preload({
        'v': [0.3, 5.0],
      }, token);
      expect(runner.probes, 1);
      expect(runner.commands.length, 2);
      expect(runner.commands.first, contains('fps=10.000,format=rgba'));
      expect(runner.commands.last, containsAllInOrder(['-frames:v', '1']));
      for (final command in runner.commands) {
        expect(command, isNot(contains('-hwaccel')));
        expect(await File(command.last).exists(), isFalse);
      }
      expect(decoder.getCached('v', 0.3), isNotNull);
      expect(decoder.getCached('v', 5), isNotNull);
    },
  );

  test(
    'HEVC skips proxy for sequential samples, builds once after repeated seeks and reads it in software',
    () async {
      final runner = _Runner('hevc');
      final decoder = await decoderFor(runner);
      final token = MediaCancellation();
      for (final t in [0.0, 0.5, 1.0, 5.0]) {
        await decoder.preload({
          'v': [t],
        }, token);
      }
      expect(runner.commands.length, 4);
      expect(
        runner.commands.every((call) => call.last.endsWith('.rgba')),
        isTrue,
      );
      for (final t in [2.0, 2.5, 9.0]) {
        await decoder.preload({
          'v': [t],
        }, token);
      }
      expect(runner.probes, 1);
      final proxy = runner.commands.singleWhere(
        (call) => call.last.endsWith('.mp4'),
      );
      expect(proxy, containsAllInOrder(['-g', '1']));
      if (Platform.isMacOS || Platform.isIOS) {
        expect(proxy, containsAllInOrder(['-hwaccel', 'videotoolbox']));
      }
      expect(runner.commands.length, 8);
      for (final call in runner.commands.skip(5)) {
        expect(call, containsAllInOrder(['-i', proxy.last]));
        expect(call, isNot(contains('-hwaccel')));
      }
    },
  );
}
