// 职责: 使用合成画面、移动蒙版与非均匀帧时钟验证六种主体效果、音轨和跟随边界。
// 关联文件:
//   lib/shared/services/tracking/effect.dart
//   lib/shared/services/tracking/orchestrator.dart
//   test/shared/production/depth_native_cases.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/models/editing/subject.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/tracking/effect.dart';
import 'package:reveric/shared/services/tracking/orchestrator.dart';
import 'package:reveric/shared/services/tracking/preview.dart';

import '../../production/depth_native_cases.dart' show binary, DepthTestFfmpeg;

const _times = [0, 47753, 120000, 167753, 240000, 287753];
const _left = [0.0, .4, .2, .6];
const _right = [.8, .4, 1.0, .6];

TrackingResult _track(File mask, List<List<double>?> boxes) =>
    TrackingResult('test', mask, const [], _times, boxes, false);

class _PreviewRunner extends DepthTestFfmpeg {
  int probes = 0;
  int counts = 0;

  @override
  Future<String> execute(
    List<String> arguments, {
    required bool probe,
    required MediaCancellation cancellation,
  }) {
    if (probe) {
      probes++;
      if (arguments.contains('-count_frames')) {
        counts++;
      }
    }
    return super.execute(arguments, probe: probe, cancellation: cancellation);
  }
}

void main() {
  test('malformed subject assets report a format error', () {
    for (final visual in [
      true,
      'bad',
      [1],
      {'asset_id': 5},
      {},
    ]) {
      expect(
        () => EditingSubject.fromJson({
          ...const EditingSubject('id', 'blur', 'mask', 'visual').toJson(),
          'visual': visual,
        }),
        throwsFormatException,
      );
    }
  });

  test(
    'preview counts frames when the container has no nb_frames',
    () async {
      final temp = await Directory.systemTemp.createTemp('subject_count_');
      addTearDown(() => temp.delete(recursive: true));
      final runner = _PreviewRunner();
      final token = MediaCancellation();
      final path = p.join(temp.path, 'sample.mkv');
      await runner.execute(
        [
          '-v',
          'error',
          '-f',
          'lavfi',
          '-i',
          'color=s=32x32:r=10:d=0.5',
          '-c:v',
          'ffv1',
          path,
        ],
        probe: false,
        cancellation: token,
      );
      final first = await subjectPreview(path, runner, 0, token);
      expect(first.count, 5);
      expect(runner.counts, 1);
      final probes = runner.probes;
      expect(
        (await subjectPreview(
          path,
          runner,
          4,
          token,
          knownCount: first.count,
        )).bytes,
        isNotEmpty,
      );
      expect(runner.probes, probes);
    },
    skip: binary.isEmpty,
  );

  test(
    'follow holds the previous crop over a missing detection and rejects an empty track',
    () {
      final mask = File('unused');
      final commands = followCommands(
        _track(mask, [_left, null, _right]),
        160,
        96,
      );
      expect(commands, contains('0.000000 crop x 0, crop y 12;'));
      expect(commands, isNot(contains('0.047753')));
      expect(commands, contains('0.120000'));
      expect(
        () => followCommands(_track(mask, [null]), 160, 96),
        throwsFormatException,
      );
    },
  );

  test(
    'all subject effects preserve variable frame times and source audio',
    () async {
      final temp = await Directory.systemTemp.createTemp('reveric_subject_验证 ');
      addTearDown(() => temp.delete(recursive: true));
      final input = File(p.join(temp.path, 'source.mp4'));
      final mask = File(p.join(temp.path, 'mask.mp4'));
      final runner = DepthTestFfmpeg();
      final token = MediaCancellation();
      Future<String> run(List<String> args, {bool probe = false}) => runner
          .execute(['-v', 'error', ...args], probe: probe, cancellation: token);

      // 每帧移动八像素的黑白遮罩，底图采用饱和度不为零的棋盘，分别检查亮度和色度。
      for (final isMask in [false, true]) {
        final pattern = isMask
            ? "lum='if(between(X,32+8*N,79+8*N)*between(Y,20,75),235,16)':cb=128:cr=128"
            : "lum='if(mod(floor(X/8)+floor(Y/8),2),180,60)':cb=90:cr=200";
        await run([
          '-f',
          'lavfi',
          '-i',
          'nullsrc=size=160x96:r=25:d=0.24,geq=$pattern',
          if (!isMask) ...[
            '-f',
            'lavfi',
            '-i',
            'sine=frequency=440:sample_rate=48000:duration=0.32',
            '-c:a',
            'aac',
          ],
          '-vf',
          r'settb=1/1000000,setpts=N*40000+floor(N/2)*40000+mod(N\,2)*7753',
          '-enc_time_base:v',
          '1:1000000',
          '-video_track_timescale',
          '1000000',
          '-bsf:v',
          "setts=duration='if(eq(N,5),32247,DURATION)'",
          '-pix_fmt',
          'yuv420p',
          '-crf',
          '0',
          '-bf',
          '0',
          '-c:v',
          'libx264',
          '-vsync',
          '0',
          isMask ? mask.path : input.path,
        ]);
      }
      final track = _track(mask, [_left, ...List.filled(5, _right)]);
      for (final effect in EditingSubject.effects) {
        final result = await renderSubject(
          input.path,
          track,
          effect,
          token,
          runner,
        );
        try {
          expect(result.info.hasAudio, isTrue, reason: effect);
          expect(
            (result.info.width, result.info.height),
            (160, 96),
            reason: effect,
          );
          final probe = jsonDecode(
            await run([
              '-show_streams',
              '-show_frames',
              '-show_entries',
              'stream=codec_type,duration:frame=media_type,pts_time',
              '-of',
              'json',
              result.file.path,
            ], probe: true),
          );
          expect(
            [
              for (final frame in probe['frames'])
                if (frame['media_type'] == 'video')
                  (double.parse(frame['pts_time']) * 1000000).round(),
            ],
            _times,
            reason: effect,
          );
          final streams = probe['streams'] as List;
          expect(streams.map((s) => s['codec_type']), ['video', 'audio']);
          for (final stream in streams) {
            expect(
              double.parse(stream['duration']),
              closeTo(.32, .001),
              reason: effect,
            );
          }

          final pixels = File(p.join(temp.path, '$effect.rgb'));
          await run([
            '-i',
            result.file.path,
            '-an',
            '-vsync',
            '0',
            '-pix_fmt',
            'rgb24',
            '-f',
            'rawvideo',
            pixels.path,
          ]);
          final rgb = await pixels.readAsBytes();
          int green(int x, [int frame = 0]) =>
              rgb[((frame * 96 + 44) * 160 + x) * 3 + 1];
          switch (effect) {
            case 'mask':
              expect(green(44), greaterThan(225));
              expect(green(44, 5), lessThan(20));
            case 'cutout':
              expect(green(44), lessThan(30));
              expect(green(44, 5), greaterThan(225));
              expect(green(119, 5), inInclusiveRange(120, 175));
            case 'blur':
              expect((green(4) - green(12)).abs(), lessThan(25));
              expect((green(44) - green(52)).abs(), greaterThan(90));
            case 'mosaic':
              expect((green(4) - green(12)).abs(), greaterThan(90));
              expect((green(44) - green(52)).abs(), lessThan(25));
            case 'outline':
              expect(green(30), greaterThan(205));
              expect(green(30, 5), lessThan(40));
              expect(green(44), lessThan(40));
            case 'follow':
              expect(green(4), greaterThan(110));
              expect(green(4, 5), lessThan(35));
            default:
              fail('No assertions for $effect');
          }
        } finally {
          await result.dispose();
        }
      }
    },
    skip: binary.isEmpty
        ? 'Set FFMPEG_TEST_BIN with ffprobe beside it.'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
