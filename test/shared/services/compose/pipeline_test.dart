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
  @override
  Future<String> execute(
    List<String> arguments, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    final ramp = Float32List(2 * composeAudioSampleRate);
    for (var i = 0; i < ramp.length; i++) {
      ramp[i] = i / ramp.length;
    }
    await File(arguments.last).writeAsBytes(ramp.buffer.asUint8List());
    return '';
  }
}

class _VideoRunner extends FfmpegRunner {
  var probes = 0;
  var decodes = 0;
  @override
  Future<String> execute(
    List<String> arguments, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    if (probe) {
      probes++;
      return '{"streams":[{"codec_type":"video","width":2,"height":2,"avg_frame_rate":"24/1"}],"format":{"duration":"3"}}';
    }
    decodes++;
    final frames = int.parse(arguments[arguments.indexOf('-frames:v') + 1]);
    await File(arguments.last).writeAsBytes(Uint8List(16 * frames));
    return '';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
