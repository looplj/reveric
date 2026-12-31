// 职责: 通过实际 CPU 推理程序和 FFmpeg 验证点框追踪、反向补帧、蒙版时码和缓存。
// 关联文件:
//   lib/shared/services/tracking/orchestrator.dart
//   third/depth-native/tracking.cpp
//   test/shared/production/depth_native_cases.dart
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/tracking/models.dart';
import 'package:reveric/shared/services/tracking/effect.dart';
import 'package:reveric/shared/services/tracking/orchestrator.dart';
import 'package:reveric/shared/services/tracking/preview.dart';
import '../../production/depth_native_cases.dart' show DepthTestFfmpeg;

void main() {
  test(
    'SAM 2.1 follows a moving subject in both directions and applies a correction',
    () async {
      const executable = String.fromEnvironment('DEPTH_TEST_BIN');
      const models = String.fromEnvironment('SAM_TEST_DIR');
      final work = await Directory.systemTemp.createTemp('reveric_主体_');
      addTearDown(() => work.delete(recursive: true));
      final cache = await Directory(p.join(work.path, 'cache')).create();
      if (models.isNotEmpty) {
        final folder = await Directory(
          p.join(cache.path, samRevision),
        ).create();
        for (final name in [
          'constants.json',
          'vision_encoder.onnx',
          'mask_decoder.onnx',
          'memory_encoder.onnx',
          'memory_attention.onnx',
          'pointer_tpos.onnx',
        ]) {
          await File(p.join(models, name)).copy(p.join(folder.path, name));
        }
      }
      final raw = File(p.join(work.path, 'input.rgb'));
      final bytes = Uint8List(4 * 512 * 512 * 3);
      for (int i = 0; i < bytes.length; i += 3) {
        final x = (i ~/ 3) % 512 - 240 - 10 * (i ~/ (512 * 512 * 3));
        final y = (i ~/ (3 * 512)) % 512 - 256;
        final object = x * x + y * y < 109 * 109;
        bytes[i] = object ? 240 : 20;
        bytes[i + 1] = object ? 25 : 70;
        bytes[i + 2] = object ? 12 : 123;
      }
      await raw.writeAsBytes(bytes);
      final runner = DepthTestFfmpeg();
      final input = p.join(work.path, 'demo.mp4');
      final token = MediaCancellation();
      await runner.execute(
        [
          '-v',
          'error',
          '-f',
          'rawvideo',
          '-pix_fmt',
          'rgb24',
          '-s',
          '512x512',
          '-r',
          '25',
          '-i',
          raw.path,
          '-c:v',
          'libx264',
          '-pix_fmt',
          'yuv420p',
          input,
        ],
        probe: false,
        cancellation: token,
      );
      final preview = await subjectPreview(input, runner, 1, token);
      expect(preview.count, 4);
      expect(preview.aspect, 1.0);
      final command = TrackingOrchestrator.forTest(executable, cache);
      final keys = <Map<String, dynamic>>[
        {
          'frame': 1,
          'points': [
            [.5, .5, 1],
          ],
        },
        {
          'frame': 3,
          'box': [.25, .25, .75, .75],
        },
      ];
      final progress = <double>[];
      if (!Platform.isWindows) {
        // 非法输出后继续运行，验证解析失败不会等到推理结束。
        final invalid = await File(
          p.join(work.path, 'invalid'),
        ).writeAsString('#!/bin/sh\necho malformed\nexec sleep 60\n');
        await Process.run('chmod', ['+x', invalid.path]);
        await expectLater(
          TrackingOrchestrator.forTest(invalid.path, cache)
              .run(input: input, ffmpeg: runner, token: token, keys: keys)
              .timeout(const Duration(seconds: 15)),
          throwsFormatException,
        );
      }
      final result = await command.run(
        input: input,
        ffmpeg: runner,
        token: token,
        keys: keys,
        progress: progress.add,
      );
      expect(result.cached, isFalse);
      expect(progress.last, 1);
      expect(result.timestampsUs, [0, 40000, 80000, 120000]);
      for (final (i, box) in result.boxes.indexed) {
        expect((box![0] + box[2]) * 256, closeTo(240 + 10 * i, 4));
        expect((box[1] + box[3]) * 256, closeTo(256, 4));
        expect((box[2] - box[0]) * 512, closeTo(218, 5));
      }
      expect(
        (await command.inspect(
          input: input,
          id: result.id,
          token: token,
        )).boxes,
        result.boxes,
      );
      final second = await command.run(
        input: input,
        ffmpeg: runner,
        token: token,
        keys: keys,
      );
      expect(second.id, result.id);
      expect(second.cached, isTrue);
      for (final effect in ['cutout', 'mask']) {
        final media = await renderSubject(input, result, effect, token, runner);
        try {
          expect(media.info.frameCount, 4, reason: effect);
          expect(
            media.info.duration.inMicroseconds,
            closeTo(160000, 2000),
            reason: effect,
          );
          final image = p.join(work.path, '$effect.rgb');
          await runner.execute(
            [
              '-v',
              'error',
              '-i',
              media.file.path,
              '-frames:v',
              '1',
              '-f',
              'rawvideo',
              '-pix_fmt',
              'rgb24',
              image,
            ],
            probe: false,
            cancellation: token,
          );
          final pixels = await File(image).readAsBytes();
          final center = (256 * 512 + 240) * 3;
          if (effect == 'mask') {
            expect(pixels.first, lessThan(16));
            expect(pixels[center], greaterThan(240));
          } else {
            expect(pixels.first, greaterThan(240));
            expect(pixels[center], greaterThan(210));
            expect(pixels[center + 1], lessThan(50));
          }
        } finally {
          await media.dispose();
        }
      }
      final cancelled = MediaCancellation();
      await cancelled.cancel();
      await expectLater(
        command.run(input: input, ffmpeg: runner, token: cancelled, keys: keys),
        throwsA(isA<MediaException>()),
      );
      await expectLater(
        command.inspect(input: raw.path, id: result.id, token: token),
        throwsFormatException,
      );
      final pages = TrackingPages();
      addTearDown(pages.dispose);
      Future<TrackingResult> page(int offset) => pages.read(
        command,
        input: input,
        id: result.id,
        offset: offset,
        limit: 1,
        token: token,
      );
      final first = await page(0);
      expect(await page(1), same(first));
      await result.mask.writeAsBytes([0]);
      await expectLater(page(2), throwsFormatException);
      await expectLater(
        command.inspect(input: input, id: result.id, token: token),
        throwsFormatException,
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
