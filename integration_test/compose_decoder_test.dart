// 职责: 验证纹理取帧、色彩和失败处理、Apple 连续解码、并行编码和取消收尾。
// 关联文件:
//   lib/shared/services/compose/frame_decoder.dart
//   lib/shared/services/compose/continuous_decoder.dart
//   lib/shared/services/production/ffmpeg_runner.dart
//   lib/shared/services/compose/render_orchestrator.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/services/compose/continuous_decoder.dart';
import 'package:reveric/shared/services/compose/draw_list.dart';
import 'package:reveric/shared/services/compose/frame_decoder.dart';
import 'package:reveric/shared/services/compose/render_orchestrator.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';

import '../test/helpers/rotated_video.dart';

class _Runner extends FfmpegRunner {
  int batchReads = 0;
  Map<String, dynamic>? videoStream;

  @override
  Future<String> execute(
    List<String> arguments, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    if (arguments.last.endsWith('.rgba')) {
      batchReads++;
    }
    final output = await super.execute(
      arguments,
      probe: probe,
      cancellation: cancellation,
    );
    if (probe) {
      videoStream =
          (jsonDecode(output)['streams'] as List).first as Map<String, dynamic>;
    }
    return output;
  }
}

// 只接受原生明确报告的能力限制，不能用零纹理帧推断设备不支持。
Future<bool> _prime(ComposeFrameDecoder decoder) async {
  try {
    await decoder.primeTexture('ramp', 0, MediaCancellation());
    await decoder.activatePrimedTexture();
    expect(decoder.activeTextures, 1);
    return true;
  } on PlatformException catch (error) {
    if (Platform.isMacOS || error.code != 'video_texture_unsupported') {
      rethrow;
    }
    return false;
  }
}

Future<void> _checkFailures(File source, _Runner runner) async {
  const channel = MethodChannel('reveric/compose_textures');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  for (final code in [
    'video_texture_unsupported',
    'video_texture_busy',
    'video_texture',
  ]) {
    final decoder = ComposeFrameDecoder(
      runner: runner,
      sources: {'ramp': source},
      tempDir: source.parent,
    );
    var opens = 0;
    var closes = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'open':
          opens++;
          if (code == 'video_texture_unsupported') {
            throw PlatformException(code: code);
          }
          return 1;
        case 'read':
          throw PlatformException(code: code, message: 'read failed');
        case 'close':
          closes++;
          return null;
        default:
          fail('Unexpected texture method ${call.method}');
      }
    });
    try {
      final reads = runner.batchReads;
      for (final t in [0.0, 1 / 24]) {
        final load = decoder.preload({
          'ramp': [t],
        }, MediaCancellation());
        if (code == 'video_texture') {
          await expectLater(
            load,
            throwsA(
              isA<PlatformException>().having((e) => e.code, 'code', code),
            ),
          );
          expect(decoder.getCached('ramp', t), isNull);
        } else {
          await load;
          expect(decoder.getCached('ramp', t), isNotNull);
        }
        expect(decoder.activeTextures, 0);
      }
      expect(opens, code == 'video_texture_unsupported' ? 1 : 2);
      expect(closes, code == 'video_texture_unsupported' ? 0 : 2);
      expect(runner.batchReads - reads, code == 'video_texture' ? 0 : 2);
    } finally {
      messenger.setMockMethodCallHandler(channel, null);
      await decoder.dispose();
    }
  }
}

Future<void> _checkVariableRate(
  _Runner runner,
  File raw, {
  required bool tenBit,
}) async {
  final file = File('${raw.parent.path}/vfr_$tenBit.mp4');
  final token = MediaCancellation();
  // Presentation intervals are [0,1), [1,4), [4,5), [5,8), ... in units of 1/24 s.
  await runner.execute(
    [
      '-y',
      '-f',
      'rawvideo',
      '-s',
      '192x128',
      '-pix_fmt',
      'rgba',
      '-framerate',
      '24',
      '-i',
      raw.path,
      '-vf',
      'setpts=N+2*floor(N/2)',
      '-fps_mode',
      'vfr',
      '-c:v',
      tenBit ? 'libx265' : 'libx264',
      '-bf',
      '0',
      '-pix_fmt',
      tenBit ? 'yuv420p10le' : 'yuv420p',
      if (tenBit) ...['-tag:v', 'hvc1'],
      '-crf',
      '10',
      file.path,
    ],
    probe: false,
    cancellation: token,
  );
  final decoder = ComposeFrameDecoder(
    runner: runner,
    sources: {'ramp': file},
    tempDir: raw.parent,
  );
  try {
    if (!await _prime(decoder)) {
      return;
    }
    expect(runner.videoStream!['pix_fmt'], tenBit ? 'yuv420p10le' : 'yuv420p');
    for (final (ticks, expected) in [
      (0, 0),
      (1, 1),
      (3, 1),
      (4, 2),
      (42, 21),
      (7, 3),
    ]) {
      final time = ticks / 24;
      final plan = ComposeFramePlan(
        frame: ticks,
        ops: [
          {
            'op': 'drawVideo',
            'source': 'ramp',
            'timeSec': time,
            'srcRect': [0, 0, 192, 128],
            'dstRect': [0, 0, 96, 64],
          },
        ],
      );
      await decoder.preparedBatches([plan], token, scale: 0.5).drain<void>();
      final image = decoder.getCached('ramp', time)!;
      expect((image.width, image.height), (48, 32));
      expect(
        decoder.sourceRect('ramp', const Rect.fromLTWH(32, 16, 32, 32), image),
        const Rect.fromLTWH(8, 4, 8, 8),
      );
      final pixels = (await image.toByteData())!;
      expect(
        pixels.getUint8(0),
        closeTo(expected * 10, 4),
        reason: 'ticks=$ticks tenBit=$tenBit',
      );
      expect(pixels.getUint8((8 * 48 + 12) * 4), greaterThan(240));
    }
    expect(decoder.textureFrames, 6);
    // Enlarging the same cached timestamp must fetch its source resolution again.
    await decoder.preload({
      'ramp': [7 / 24],
    }, token);
    final enlarged = decoder.getCached('ramp', 7 / 24)!;
    expect((enlarged.width, enlarged.height), (192, 128));
    final pixels = (await enlarged.toByteData())!;
    expect(pixels.getUint8(0), closeTo(30, 4));
    expect(pixels.getUint8((32 * 192 + 48) * 4), greaterThan(240));
    expect(decoder.textureFrames, 7);
  } finally {
    await decoder.dispose();
  }
  if (Platform.isMacOS || Platform.isWindows || Platform.isIOS) {
    final timings = decoder.textureTimings(192, 128);
    expect(timings['channelCount'], 7);
    expect(timings['nativeFrames'], 7);
    expect(timings['nativeSampleCount'], greaterThan(0));
    expect(timings['nativeSampleUs'], greaterThanOrEqualTo(0));
    expect(timings['snapshotCount'], 7);
    // 候播首帧为原图，只有它需要在快照后再缩小一级。
    expect(timings['nativeScaledFrames'], 5);
    expect(timings['resizeCount'], 1);
    if (Platform.isWindows) {
      expect(timings['nativeSubmitUs'], greaterThanOrEqualTo(0));
      expect(timings['nativeWaitUs'], greaterThanOrEqualTo(0));
    } else {
      expect(timings['nativeScaleRenderUs'], greaterThanOrEqualTo(0));
      expect(timings['nativeRenderUs'], greaterThanOrEqualTo(0));
    }
  }
}

Future<void> _checkExportPipeline(_Runner runner, File source) async {
  final decoder = ComposeFrameDecoder(
    runner: runner,
    sources: {'ramp': source},
    tempDir: source.parent,
    maxCachedImages: 4,
  );
  ComposeFramePlan sample(int frame, double time) => ComposeFramePlan(
    frame: frame,
    ops: [
      {'op': 'drawVideo', 'source': 'ramp', 'timeSec': time},
    ],
  );
  try {
    if (!await _prime(decoder)) {
      return;
    }
    final emitted = <(int, int)>[];
    final token = MediaCancellation();
    await decoder.encodeBatches(
      [
        sample(0, 0),
        sample(1, 1 / 48),
        sample(3, 1 / 24),
        sample(4, 2 / 24),
        sample(6, 3 / 24),
        sample(7, 4 / 24),
      ],
      token,
      end: 9,
      scale: 1,
      encode: (plan, repeat) async {
        final image = decoder.getCached(
          'ramp',
          plan.ops.single['timeSec'] as double,
        )!;
        if (plan.frame == 0) {
          // 暂不交回当前帧，下一张应能就绪，但不能读到再下一张。
          final wait = Stopwatch()..start();
          while (decoder.getCached('ramp', 1 / 24) == null &&
              wait.elapsed.inSeconds < 5) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          expect(decoder.getCached('ramp', 1 / 24), isNotNull);
          expect(decoder.getCached('ramp', 2 / 24), isNull);
        }
        final pixels = (await image.toByteData())!;
        expect(
          pixels.getUint8(0),
          closeTo([0, 0, 0, 10, 20, 0, 30, 40][plan.frame], 3),
        );
        emitted.add((plan.frame, repeat));
      },
    );
    expect(emitted, [(0, 1), (1, 2), (3, 1), (4, 2), (6, 1), (7, 2)]);
    expect(decoder.textureFrames, 5);

    // 编码端异常时，必须等已发起的读取结束才交回控制权。
    final failure = StateError('encode failed');
    await expectLater(
      decoder.encodeBatches(
        [for (var i = 5; i < 8; i++) sample(i, i / 24)],
        token,
        end: 8,
        scale: 1,
        encode: (_, _) async => throw failure,
      ),
      throwsA(same(failure)),
    );
    expect(decoder.getCached('ramp', 6 / 24), isNotNull);
    expect(decoder.getCached('ramp', 7 / 24), isNull);
    await expectLater(
      decoder.encodeBatches(
        [for (var i = 7; i < 10; i++) sample(i, i / 24)],
        token,
        end: 10,
        scale: 1,
        encode: (plan, _) async {
          expect(plan.frame, 7);
          await token.cancel();
        },
      ),
      throwsA(
        isA<MediaException>().having(
          (e) => e.reason,
          'reason',
          MediaFailure.cancelled,
        ),
      ),
    );
    expect(decoder.getCached('ramp', 9 / 24), isNull);
  } finally {
    await decoder.dispose();
  }
}

Future<void> _checkSoftwareScaling(_Runner runner, File file) async {
  for (final continuous in [
    false,
    if (Platform.isMacOS || Platform.isIOS) true,
  ]) {
    final decoder = ComposeFrameDecoder(
      runner: runner,
      sources: {'ramp': file},
      tempDir: file.parent,
      enableTextures: false,
      enableIntraProxy: continuous,
    );
    try {
      final initialReads = runner.batchReads;
      for (final (start, count, zoom) in [(0, 4, 1), (4, 4, 2), (8, 1, 1)]) {
        final plans = [
          for (var frame = start; frame < start + count; frame++)
            ComposeFramePlan(
              frame: frame,
              ops: [
                {'op': 'save'},
                {'op': 'scale', 'sx': zoom},
                {
                  'op': 'drawVideo',
                  'source': 'ramp',
                  'timeSec': frame / 24,
                  'dstRect': [0, 0, 48, 32],
                },
                {'op': 'restore'},
              ],
            ),
        ];
        await decoder.preparedBatches(plans, MediaCancellation()).drain<void>();
        for (final plan in plans) {
          final image = decoder.getCached('ramp', plan.frame / 24)!;
          expect((image.width, image.height), (48 * zoom, 32 * zoom));
          final pixels = (await image.toByteData())!;
          expect(pixels.getUint8(0), closeTo(plan.frame * 10, 4));
        }
      }
      // Changing the FIFO dimensions must re-open it. Only the last single frame uses a file.
      expect(runner.batchReads - initialReads, continuous ? 1 : 3);
    } finally {
      await decoder.dispose();
    }
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  test(
    'HD color bars and grayscale match FFmpeg across matrix and range',
    () async {
      final dir = await Directory.systemTemp.createTemp('compose_color_');
      addTearDown(() => dir.delete(recursive: true));
      final runner = _Runner();
      final token = MediaCancellation();
      for (final full in [false, true]) {
        final file = File('${dir.path}/bars_$full.mp4');
        await runner.execute(
          [
            '-y',
            '-f',
            'lavfi',
            '-i',
            'smptebars=size=1280x720:rate=24',
            '-frames:v',
            '4',
            '-c:v',
            'libx264',
            '-crf',
            '10',
            if (full) ...[
              '-vf',
              'scale=in_range=tv:out_range=pc:in_color_matrix=bt601:out_color_matrix=bt709',
              '-colorspace',
              'bt709',
              '-color_range',
              'pc',
            ] else ...[
              // smptebars 自带 bt470bg，必须清除才会触发无标签高清素材的默认矩阵。
              '-vf',
              'setparams=colorspace=unknown',
            ],
            '-pix_fmt',
            full ? 'yuvj420p' : 'yuv420p',
            file.path,
          ],
          probe: false,
          cancellation: token,
        );
        Future<ByteData> pixels(bool hardware) async {
          final decoder = ComposeFrameDecoder(
            runner: runner,
            sources: {'ramp': file},
            tempDir: dir,
            enableTextures: hardware,
          );
          try {
            final native = hardware && await _prime(decoder);
            await decoder.preload({
              'ramp': [0],
            }, token);
            expect(decoder.textureFrames, native ? 1 : 0);
            return (await decoder.getCached('ramp', 0)!.toByteData())!;
          } finally {
            await decoder.dispose();
          }
        }

        final reference = await pixels(false);
        final stream = runner.videoStream!;
        if (full) {
          expect(stream['color_space'], 'bt709');
          expect(stream['color_range'], 'pc');
        } else {
          expect(stream['color_space'], anyOf(isNull, 'unknown'));
          expect(stream['color_range'], isNot('pc'));
        }
        final actual = await pixels(true);
        for (final (x, y) in [
          for (var i = 0; i < 7; i++) ((i * 2 + 1) * 1280 ~/ 14, 120),
          (320, 650),
          (1100, 650),
        ]) {
          for (var c = 0; c < 3; c++) {
            final offset = 4 * (1280 * y + x) + c;
            expect(
              actual.getUint8(offset),
              closeTo(reference.getUint8(offset), 4),
              reason: 'full=$full ($x,$y) channel=$c',
            );
          }
        }
      }
    },
  );
  test(
    'texture seeks select the right samples and continuous decoding closes on cancel',
    () async {
      final dir = await Directory.systemTemp.createTemp('compose_decoder_');
      addTearDown(() => dir.delete(recursive: true));
      final source = File('${dir.path}/ramp.mp4');
      final raw = File('${dir.path}/ramp.raw');
      const frameBytes = 192 * 128 * 4;
      final bytes = Uint8List(frameBytes * 24);
      for (var i = 0; i < 24; i++) {
        bytes.fillRange(i * frameBytes, (i + 1) * frameBytes, 10 * i);
        // A marker off the diagonal detects clockwise/counterclockwise mix-ups.
        for (var y = 16; y < 48; y++) {
          final row = i * frameBytes + y * 192 * 4;
          bytes.fillRange(row + 32 * 4, row + 64 * 4, 255);
        }
      }
      await raw.writeAsBytes(bytes);
      final runner = _Runner();
      Future<void> encode(String path) async {
        await runner.execute(
          [
            '-y',
            '-f',
            'rawvideo',
            '-s',
            '192x128',
            '-pix_fmt',
            'rgba',
            '-framerate',
            '24',
            '-i',
            raw.path,
            '-c:v',
            'libx264',
            '-pix_fmt',
            'yuv420p',
            '-crf',
            '10',
            path,
          ],
          probe: false,
          cancellation: MediaCancellation(),
        );
      }

      await encode(source.path);
      await _checkSoftwareScaling(runner, source);
      if (Platform.isMacOS || Platform.isWindows) {
        await _checkExportPipeline(runner, source);
      }
      if (!Platform.isLinux) {
        await _checkFailures(source, runner);
      }
      final rotated = File('${dir.path}/rotated.mp4');
      await rotateFixture(source.path, rotated.path);
      final rotatedDecoder = ComposeFrameDecoder(
        runner: runner,
        sources: {'v': rotated},
        tempDir: dir,
      );
      try {
        final info = await rotatedDecoder.sourceMetadata(
          'v',
          MediaCancellation(),
        );
        expect([info['width'], info['height']], [128, 192]);
        // 预取八张源帧，覆盖 Windows 三槽回绕。先关闭会话，再逐张读取缓存，
        // 不能靠断言中的逐帧回读替渲染器完成同步。
        await rotatedDecoder.preload({
          'v': [for (var i = 1; i <= 15; i++) i / 48],
        }, MediaCancellation());
        if (Platform.isWindows) {
          // 前一组槽尚未回绕，切换为缩小后的旋转画面。新纹理仍按编码方向输出。
          final plan = ComposeFramePlan(
            frame: 8,
            ops: [
              {
                'op': 'drawVideo',
                'source': 'v',
                'timeSec': 8 / 24,
                'dstRect': [0, 0, 32, 48],
              },
            ],
          );
          await rotatedDecoder.preparedBatches([
            plan,
          ], MediaCancellation()).drain<void>();
        }
        await rotatedDecoder.preload({}, MediaCancellation());
        expect(rotatedDecoder.activeTextures, 0);
        if (Platform.isWindows) {
          final image = rotatedDecoder.getCached('v', 8 / 24)!;
          expect((image.width, image.height), (32, 48));
          final pixels = (await image.toByteData())!;
          expect(pixels.getUint8(0), closeTo(80, 4));
          expect(pixels.getUint8((12 * 32 + 24) * 4), greaterThan(240));
        }
        for (var i = 1; i <= 15; i++) {
          final image = rotatedDecoder.getCached('v', i / 48)!;
          expect([image.width, image.height], [128, 192]);
          final pixels = (await image.toByteData())!;
          expect(pixels.getUint8(0), closeTo((i ~/ 2) * 10, 3));
          expect(pixels.getUint8((48 * 128 + 96) * 4), greaterThan(240));
        }
      } finally {
        await rotatedDecoder.dispose();
      }
      if (Platform.isMacOS || Platform.isWindows) {
        final frames = Platform.isWindows ? 9 : 8;
        expect(rotatedDecoder.textureFrames, frames);
        final timings = rotatedDecoder.textureTimings(128, 192);
        expect(timings['nativeFrames'], frames);
        expect(timings['snapshotCount'], frames);
        if (Platform.isWindows) {
          expect(timings['nativeScaledFrames'], 1);
          expect(timings['resizeCount'], isNull);
          expect(timings['fenceCount'], 4);
        }
      } else if (Platform.isLinux) {
        expect(rotatedDecoder.textureFrames, 0);
      }

      if (!Platform.isLinux) {
        await _checkVariableRate(runner, raw, tenBit: false);
        if (Platform.isMacOS) {
          await _checkVariableRate(runner, raw, tenBit: true);
        }
      }
      final textures = ComposeFrameDecoder(
        runner: runner,
        tempDir: dir,
        sources: {'ramp': source},
        maxCachedImages: 4,
      );
      try {
        final native = await _prime(textures);
        for (final i in [0, 1, 2, 17, 18, 3, 4, 22, 23, 0]) {
          final t = i / 24;
          await textures.preload({
            'ramp': [t, t + 1 / 96],
          }, MediaCancellation());
          for (final sample in [t, t + 1 / 96]) {
            final image = textures.getCached('ramp', sample)!;
            expect(
              (await image.toByteData())!.getUint8(0),
              closeTo(i * 10, 3),
              reason: 'texture frame $i',
            );
          }
        }
        expect(textures.textureFrames, native ? 10 : 0);
        expect(textures.activeTextures, native ? 1 : 0);
        if (Platform.isMacOS || (Platform.isWindows && native)) {
          // 一段源文件拆成两段。预热后还需继续播放当前镜头，切换时才采用新入点。
          const entry = 17 / 24;
          await textures.primeTexture('ramp', entry, MediaCancellation());
          expect(textures.activeTextures, 2);
          await textures.preload({
            'ramp': [1 / 24],
          }, MediaCancellation());
          final outgoing = textures.getCached('ramp', 1 / 24)!;
          expect((await outgoing.toByteData())!.getUint8(0), closeTo(10, 3));
          await textures.activatePrimedTexture();
          expect(textures.activeTextures, 1);
          // 候播首帧参与首槽采样，随后第一次回绕不会覆盖缓存中的入点。
          await textures.preload({
            'ramp': [entry, 18 / 24, 19 / 24, 20 / 24],
          }, MediaCancellation());
          for (final frame in [17, 18, 19, 20]) {
            final incoming = textures.getCached('ramp', frame / 24)!;
            expect(
              (await incoming.toByteData())!.getUint8(0),
              closeTo(frame * 10, 3),
            );
          }
          final cancelled = MediaCancellation();
          await cancelled.cancel();
          await textures.primeTexture('ramp', 0, cancelled);
          expect(textures.activeTextures, 1);
        }
        await textures.preload({}, MediaCancellation());
        expect(textures.activeTextures, 0);
        if (native && (Platform.isMacOS || Platform.isWindows)) {
          final timings = textures.textureTimings(192, 128);
          expect(timings['openCount'], 2);
          expect(timings['nativeFrames'], textures.textureFrames);
          expect(timings['snapshotCount'], textures.textureFrames);
        }
      } finally {
        await textures.dispose();
      }
      if (!Platform.isIOS && !Platform.isMacOS) {
        return;
      }
      runner.batchReads = 0;
      final decoder = ComposeFrameDecoder(
        runner: runner,
        tempDir: dir,
        sources: {'ramp': source, 'other': File('${dir.path}/other.mp4')},
        enableIntraProxy: true,
        maxCachedImages: 6,
        enableTextures: false,
      );
      final token = MediaCancellation();
      Future<void> check(List<double> frames, {String key = 'ramp'}) async {
        await decoder.preload({
          key: [for (final f in frames) f / 24],
        }, token);
        for (final frame in frames) {
          final image = decoder.getCached(key, frame / 24)!;
          final rgba = await image.toByteData();
          expect(
            rgba!.getUint8(0),
            closeTo(frame.round().clamp(0, 23) * 10, 3),
            reason: 'frame $frame',
          );
        }
      }

      try {
        await check([3, 7, 6, 5, 5, 5]);
        // 编码发生在流读端暂停期间，写满的 FIFO 不能占用普通任务队列。
        await encode('${dir.path}/other.mp4');
        await check([7.2, 8, 10, 10.3, 11, 12]);
        await check([14, 16, 18, 20, 23, 24]);
        expect(
          runner.batchReads,
          0,
          reason: 'an unexpected fallback must fail this test',
        );
        await check([1, 2, 3, 4]);
        expect(runner.batchReads, 0);
        await check([8, 6, 7, 5], key: 'other');
        expect(runner.batchReads, 0);
        await token.cancel();
        await expectLater(
          check([6]),
          throwsA(
            isA<MediaException>().having(
              (e) => e.reason,
              'reason',
              MediaFailure.cancelled,
            ),
          ),
        );
      } finally {
        await decoder.dispose();
      }
      // 第二块中断导出，此时编码已启动，输入管道正在等待消费后续帧。
      final cancel = MediaCancellation();
      final out = File('${dir.path}/cancelled.mp4');
      final job = ComposeRenderOrchestrator(runner: runner);
      await expectLater(
        job.renderVideo(
          source: r"""
            compose({
              config: {width:192, height:160, fps:24, durationFrames:24,
                       sources:{v:{path:"ramp.mp4"}}},
              renderFrame(ctx, f) {
                ctx.drawVideo("v", f/24, {dstRect:[0,0,192,128]});
              }
            });
          """,
          resolveSources: (_) async => {'v': source},
          outputFile: out,
          cancellation: cancel,
          chunkSize: 4,
          onProgress: (stage, _, frame, _) {
            if (stage == 'render' && frame == 6) {
              unawaited(cancel.cancel());
            }
          },
        ),
        throwsA(
          isA<MediaException>().having(
            (e) => e.reason,
            'reason',
            MediaFailure.cancelled,
          ),
        ),
      );
      expect(cancel.cancelled, isTrue);
      expect(await out.exists(), isFalse);
      expect(await File('${out.path}.part.mp4').exists(), isFalse);
      expect(runner.batchReads, 0);
      await encode('${dir.path}/after.mp4');

      // FFmpeg 在打开输出之前失败，读端必须收到错误而非卡在 fopen/fread。
      final bad = await ContinuousDecoder.open([
        '-i',
        '${dir.path}/missing.mp4',
        '-f',
        'rawvideo',
      ]);
      try {
        await expectLater(
          bad.read(frameBytes, 0, MediaCancellation()),
          throwsA(isA<MediaException>()),
        );
      } finally {
        await bad.close();
      }
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
