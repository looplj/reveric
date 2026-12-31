// 职责: 验证局部预览取帧、音轨剪切和音效参数，与 JS 时间映射保持一致。
// 关联文件:
//   lib/shared/services/compose/render_orchestrator.dart
//   lib/shared/services/compose/audio_mixer.dart
//   lib/shared/services/compose/prelude.dart
//   lib/shared/services/compose/frame_decoder.dart

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/compose/audio_mixer.dart';
import 'package:reveric/shared/services/compose/draw_list.dart';
import 'package:reveric/shared/services/compose/frame_decoder.dart';
import 'package:reveric/shared/services/compose/render_orchestrator.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';

class _RampAudio extends FfmpegRunner {
  final ranges = <(int, int)>[];

  @override
  Future<String> execute(
    List<String> arguments, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    final filter = arguments.indexOf('-af');
    final bounds = filter < 0
        ? null
        : RegExp(
            r'start_sample=(\d+):end_sample=(\d+)',
          ).firstMatch(arguments[filter + 1]);
    final from = bounds == null ? 0 : int.parse(bounds[1]!);
    final to = bounds == null ? composeAudioSampleRate : int.parse(bounds[2]!);
    ranges.add((from, to));
    final ramp = Float32List(2 * (to - from));
    for (var i = 0; i < ramp.length; i++) {
      ramp[i] = (from * 2 + i) % 96000 / 96000;
    }
    await File(arguments.last).writeAsBytes(ramp.buffer.asUint8List());
    return '';
  }
}

class _VideoRunner extends FfmpegRunner {
  var probes = 0;
  var decodes = 0;
  bool rotated = false;
  @override
  Future<String> execute(
    List<String> arguments, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    if (probe) {
      probes++;
      if (rotated) {
        return '{"streams":[{"codec_type":"video","width":4,"height":2,"avg_frame_rate":"24/1"}],"frames":[{"side_data_list":[{"rotation":-90}]}]}';
      }
      return '{"streams":[{"codec_type":"video","width":2,"height":2,"avg_frame_rate":"24/1"}],"format":{"duration":"3"}}';
    }
    decodes++;
    final frames = int.parse(arguments[arguments.indexOf('-frames:v') + 1]);
    final size = rotated ? 32 : 16;
    final data = Uint8List(size * frames);
    for (var i = 0; i < frames; i++) {
      for (var j = i * size; j < (i + 1) * size; j += 4) {
        data[j] = i;
        data[j + 3] = 255;
      }
    }
    await File(arguments.last).writeAsBytes(data);
    return '';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('dual shader boundaries isolate saves and preserve media discovery', () {
    final programs = [
      ComposeProgram(
        name: 'blend',
        key: 'test',
        bundle: Uint8List(0),
        input: false,
        dualInput: true,
        uniformCount: 0,
      ),
    ];
    const start = {
      'op': 'drawShader',
      'program': 0,
      'values': [0, 0, 0, 1],
      'rect': [0, 0, 320, 180],
    };
    const next = {'op': 'nextShaderInput'};
    const end = {'op': 'endShaderInputs'};
    const save = {'op': 'saveLayer'};
    const restore = {'op': 'restore'};
    ComposeFramePlan plan(List<Object> ops) =>
        ComposeFramePlan.fromJson(7, ops, programs: programs);
    for (final ops in [
      [next],
      [end],
      [start],
      [start, next],
      [start, end],
      [start, next, next, end],
      [start, save, next, restore, end],
      [save, start, restore, save, next, end, restore],
      [start, next, save, end, restore],
      for (final rect in [
        [0, 0, 0, 20],
        [1e25, 0, 10, 10],
        [0, 0, 10],
      ])
        [
          {...start, 'rect': rect},
          next,
          end,
        ],
    ]) {
      expect(
        () => plan(ops),
        throwsA(
          isA<ComposeException>()
              .having((e) => e.code, 'code', 'invalid_script')
              .having((e) => e.details?['field'], 'field', 'drawShader.inputs'),
        ),
      );
    }
    final frame = plan([
      save,
      start,
      {'op': 'drawVideo', 'source': 'scene', 'timeSec': 2},
      next,
      start,
      {'op': 'drawImage', 'source': 'mask'},
      next,
      {'op': 'drawVideo', 'source': 'scene', 'timeSec': 1},
      end,
      end,
      restore,
    ]);
    expect(collectFrameMediaRequests([frame]), {
      'scene': [1, 2],
      'mask': [0],
    });
  });

  test(
    'frame holds compare nested values and every particle, ignoring key order',
    () {
      ComposeFramePlan plan(
        int frame,
        Map<String, dynamic> params,
        double radius,
      ) {
        final items = Float32List(4096 * 3)..last = radius;
        return ComposeFramePlan.fromJson(frame, [
          {'op': 'drawShader', 'shader': 'proceduralBg', 'params': params},
          {'op': 'drawParticles', 'stride': 3, 'items': items},
        ]);
      }

      Map<String, dynamic> background(double x) => {
        'seed': 42,
        'glows': [
          {'x': x, 'y': 1},
        ],
      };
      final first = plan(0, background(0.5), 1);
      final held = plan(1, {
        'glows': [
          {'y': 1, 'x': 0.5},
        ],
        'seed': 42,
      }, 1);
      expect(first.hasSameDrawingAs(held), isTrue);
      expect(first.hasSameDrawingAs(plan(2, background(0.5), 2)), isFalse);
      expect(first.hasSameDrawingAs(plan(3, background(0.51), 1)), isFalse);
    },
  );

  test(
    'preview includes exactly the frames intersecting the requested range',
    () {
      expect(
        composeFrameRange(
          fps: 48,
          durationFrames: 888,
          startSec: 4.8,
          endSec: 6.8,
        ),
        (start: 230, end: 327),
      );
      expect(
        composeFrameRange(
          fps: 50,
          durationFrames: 100,
          startSec: .58,
          endSec: 1.14,
        ),
        (start: 29, end: 57),
      );
      expect(composeFrameRange(fps: 24, durationFrames: 23), (
        start: 0,
        end: 23,
      ));
      for (final (start, end) in [
        (0.0, 0.0),
        (-.1, .2),
        (.4, .3),
        (.8, 1.01),
        (double.nan, 1.0),
      ]) {
        expect(
          () => composeFrameRange(
            fps: 24,
            durationFrames: 24,
            startSec: start,
            endSec: end,
          ),
          throwsA(isA<ComposeException>()),
        );
      }
    },
  );

  late Directory temp;
  late ComposeAudioMixer mixer;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('compose_mix_test_');
    final source = await File('${temp.path}/source.wav').create();
    mixer = ComposeAudioMixer(
      runner: _RampAudio(),
      sources: {'tone': source},
      tempDir: temp,
    );
  });
  tearDown(() async {
    await temp.delete(recursive: true);
  });
  test(
    'multi-source preloading retains each batch until consumption',
    () async {
      final video = await File('${temp.path}/video.mp4').create();
      final runner = _VideoRunner();
      final decoder = ComposeFrameDecoder(
        runner: runner,
        sources: {'a': video, 'b': video},
        tempDir: temp,
        maxCachedImages: 2,
      );
      addTearDown(decoder.dispose);
      Map<String, dynamic> sample(String key, double time) => {
        'op': 'drawVideo',
        'source': key,
        'timeSec': time,
      };
      final plans = [
        ComposeFramePlan(frame: 0, ops: [sample('a', 0)]),
        ComposeFramePlan(frame: 1, ops: [sample('a', 1 / 24)]),
        ComposeFramePlan(frame: 2, ops: [sample('b', 0), sample('a', 0)]),
      ];
      final token = MediaCancellation();
      final batches = <List<int>>[];
      await for (final group in decoder.preparedBatches(plans, token)) {
        batches.add([for (final plan in group) plan.frame]);
        for (final plan in group) {
          for (final op in plan.ops) {
            expect(
              decoder.getCached(
                op['source'] as String,
                op['timeSec'] as double,
              ),
              isNotNull,
            );
          }
        }
      }
      expect(batches, [
        [0, 1],
        [2],
      ]);
      expect(runner.probes, 2);
      expect(runner.decodes, 2);
      await expectLater(
        decoder.preparedBatches([
          ComposeFramePlan(
            frame: 42,
            ops: [sample('a', 0), sample('a', 1), sample('b', 0)],
          ),
        ], token).drain<void>(),
        throwsA(
          isA<ComposeException>().having(
            (e) => e.details?['frame'],
            'frame',
            42,
          ),
        ),
      );
    },
  );

  test(
    '24 to 48 holds every source twice and uses the rotated display size',
    () async {
      final runner = _VideoRunner()..rotated = true;
      final decoder = ComposeFrameDecoder(
        runner: runner,
        tempDir: temp,
        sources: {'v': await File('${temp.path}/rotate.mov').create()},
      );
      addTearDown(decoder.dispose);
      final token = MediaCancellation();
      final meta = await decoder.sourceMetadata('v', token);
      expect([meta['width'], meta['height']], [2, 4]);
      final plans = List.generate(
        24,
        (i) => ComposeFramePlan(
          frame: i,
          ops: [
            {'op': 'drawVideo', 'source': 'v', 'timeSec': i / 48},
          ],
        ),
      );
      await for (final batch in decoder.preparedBatches(plans, token)) {
        for (final plan in batch) {
          final image = decoder.getCached('v', plan.frame / 48)!;
          expect([image.width, image.height], [2, 4]);
          expect((await image.toByteData())!.getUint8(0), plan.frame ~/ 2);
        }
      }
      expect(runner.probes, 1);
    },
  );

  Future<Uint8List> mix(
    Map<String, dynamic> event, {
    double start = 0,
    double end = 1,
    Map<String, dynamic>? cut,
  }) async {
    final file = await mixer.render(
      ComposeAudioPlan(events: [event], crossfadeCut: cut),
      durationSec: 1,
      startSec: start,
      endSec: end,
      cancellation: MediaCancellation(),
    );
    return file!.readAsBytes();
  }

  test(
    'partial mix is an exact slice including cut envelope and sound tails',
    () async {
      const tap = {'kind': 'tap', 'atSec': .23, 'pitchHz': 610};
      for (final cut in [
        null,
        {'skipSec': .03, 'fxStartSec': .24, 'fxEndSec': .33},
      ]) {
        final whole = await mix(tap, cut: cut);
        final partial = await mix(tap, cut: cut, start: .25, end: .30);
        expect(partial, whole.sublist(12000 * 8, 14400 * 8));
        expect(partial.any((b) => b != 0), isTrue);
      }
    },
  );

  test(
    'late preview skips ended clips, trims source PCM and preserves fades across blocks',
    () async {
      final runner = _RampAudio();
      final local = ComposeAudioMixer(
        runner: runner,
        tempDir: temp,
        sources: mixer.sources,
      );
      const plan = ComposeAudioPlan(
        events: [
          {'kind': 'clip', 'source': 'tone', 'atSec': 0, 'durationSec': .5},
          {
            'kind': 'clip',
            'source': 'tone',
            'atSec': 1,
            'sourceStartSec': 2,
            'durationSec': 5,
            'fadeOutSec': 1,
          },
          {'kind': 'subImpact', 'atSec': 4.8, 'decaySec': .7},
          {'kind': 'tap', 'atSec': 4.95},
        ],
      );
      final full = await local.render(
        plan,
        durationSec: 6,
        cancellation: MediaCancellation(),
      );
      expect(await full!.length(), 6 * composeAudioSampleRate * 8);
      expect(runner.ranges, [(0, 336000)]);
      runner.ranges.clear();
      final partial = await local.render(
        plan,
        durationSec: 6,
        startSec: 4.9,
        endSec: 5.6,
        cancellation: MediaCancellation(),
      );
      expect(runner.ranges, [(283200, 336000)]);
      expect(
        await partial!.readAsBytes(),
        (await full.readAsBytes()).sublist(235200 * 8, 268800 * 8),
      );
    },
  );

  test(
    'speed ramps reuse phase across block boundaries and an offset crossfade',
    () async {
      const plan = ComposeAudioPlan(
        events: [
          {
            'kind': 'clip',
            'source': 'tone',
            'atSec': .25,
            'durationSec': 6,
            'timeMap': {
              'interpolation': 'pchip',
              'points': [
                [0, 0],
                [2, 1.8],
                [6, 7],
              ],
            },
          },
        ],
        crossfadeCut: {'skipSec': .04, 'fxStartSec': 4.92, 'fxEndSec': 5.15},
      );
      Future<Uint8List> render(double start, double end) async {
        final f = await mixer.render(
          plan,
          durationSec: 6,
          startSec: start,
          endSec: end,
          cancellation: MediaCancellation(),
        );
        return f!.readAsBytes();
      }

      final full = await render(0, 6);
      final part = await render(4.8, 5.2);
      expect(part, full.sublist(230400 * 8, 249600 * 8));
      expect(part.any((b) => b != 0), isTrue);
    },
  );

  test('tap defaults to 480 Hz and responds to pitchHz', () async {
    const tap = {'kind': 'tap'};
    final normal = await mix(tap);
    expect(await mix({...tap, 'pitchHz': 480}), normal);
    final higher = await mix({...tap, 'pitchHz': 720});
    expect(higher.sublist(0, 480 * 8), isNot(normal.sublist(0, 480 * 8)));
  });

  test('sub impact decays exponentially and ends at decaySec', () async {
    final timed = await mix({
      'kind': 'subImpact',
      'decaySec': .25,
      'freqHz': 50,
      'dropHz': 0,
      'gain': .1,
    });
    // 125 ms 时正弦波达到峰值，包络应为 10%，默认限幅器再乘 0.96。
    final samples = Float32List.sublistView(timed);
    expect(samples[6000 * 2], closeTo(.0096, .000001));
    expect(samples.skip(12000 * 2).every((v) => v == 0), isTrue);
  });

  test(
    'PCHIP samples the same source positions as the analytic cubic at every WSOLA hop',
    () async {
      const clip = {'kind': 'clip', 'source': 'tone', 'durationSec': 1};
      const points = [
        [0, 0],
        [.5, .25],
        [1, 1],
      ];
      final linear = await mix({
        ...clip,
        'timeMap': {'points': points, 'interpolation': 'linear'},
      });
      final event = {
        ...clip,
        'timeMap': {'points': points, 'interpolation': 'pchip'},
        'fadeOutSec': .4,
      };
      final curved = await mix(event);
      final excerpt = await mix(event, start: .2, end: .7);
      expect(excerpt, curved.sublist(9600 * 8, 33600 * 8));
      // 两段三次函数在关键点的导数分别为 0、0.75 和 2。
      double curve(double x) {
        if (x < .5) {
          return 1.5 * x * x - x * x * x;
        }
        final u = x - .5;
        return .25 + .75 * u + 2 * u * u - u * u * u;
      }

      final knots = [
        for (var i = 0; i < 48000; i += 512) [i / 48000, curve(i / 48000)],
        [1, 1],
      ];
      final reference = await mix({
        ...event,
        'timeMap': {'points': knots, 'interpolation': 'linear'},
      });
      expect(curved, reference);
      expect(curved.sublist(0, 24000 * 8), isNot(linear.sublist(0, 24000 * 8)));
    },
  );
}
