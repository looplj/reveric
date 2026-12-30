// 职责: 验证 Apple 平台连续解码跨块取帧、普通编码并行、EOF 与取消收尾。
// 关联文件:
//   lib/shared/services/compose/frame_decoder.dart
//   lib/shared/services/compose/continuous_decoder.dart
//   lib/shared/services/production/ffmpeg_runner.dart
//   lib/shared/services/compose/render_orchestrator.dart

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/services/compose/continuous_decoder.dart';
import 'package:reveric/shared/services/compose/frame_decoder.dart';
import 'package:reveric/shared/services/compose/render_orchestrator.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';

import '../test/helpers/rotated_video.dart';

class _Runner extends FfmpegRunner {
  int batchReads = 0;

  @override
  Future<String> execute(
    List<String> arguments, {
    required bool probe,
    required MediaCancellation cancellation,
  }) {
    if (arguments.last.endsWith('.rgba')) {
      batchReads++;
    }
    return super.execute(arguments, probe: probe, cancellation: cancellation);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  test(
    'continuous input yields exact indices across an intervening encode and closes on cancel',
    () async {
      final dir = await Directory.systemTemp.createTemp('compose_decoder_');
      addTearDown(() => dir.delete(recursive: true));
      final source = File('${dir.path}/ramp.mp4');
      final raw = File('${dir.path}/ramp.raw');
      const frameBytes = 192 * 128 * 4;
      final bytes = Uint8List(frameBytes * 24);
      for (var i = 0; i < 24; i++) {
        bytes.fillRange(i * frameBytes, (i + 1) * frameBytes, 10 * i);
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
        await rotatedDecoder.preload({
          'v': [1 / 48, 2 / 48, 3 / 48, 4 / 48],
        }, MediaCancellation());
        for (var i = 1; i <= 4; i++) {
          final image = rotatedDecoder.getCached('v', i / 48)!;
          expect([image.width, image.height], [128, 192]);
          expect(
            (await image.toByteData())!.getUint8(0),
            closeTo((i ~/ 2) * 10, 3),
          );
        }
      } finally {
        await rotatedDecoder.dispose();
      }
      runner.batchReads = 0;
      final decoder = ComposeFrameDecoder(
        runner: runner,
        tempDir: dir,
        sources: {'ramp': source, 'other': File('${dir.path}/other.mp4')},
        enableIntraProxy: true,
        maxCachedImages: 6,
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
    skip: !Platform.isMacOS && !Platform.isIOS,
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
