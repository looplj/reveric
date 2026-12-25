// 职责: 验证局部预览经过原生 GPU 与编码器后仍保留绝对帧、重复帧时长和音效位置。
// 关联文件:
//   lib/shared/services/compose/render_orchestrator.dart
//   lib/shared/services/compose/frame_decoder.dart
//   lib/shared/services/compose/audio_mixer.dart

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/services/compose/render_orchestrator.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';

class _CaptureRunner extends FfmpegRunner {
  final rawBytes = <String, int>{};

  @override
  Future<String> execute(
    List<String> arguments, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    if (arguments.contains('-framerate')) {
      final input = arguments[arguments.indexOf('-i') + 1];
      rawBytes[input] = await File(input).length();
    }
    return super.execute(arguments, probe: probe, cancellation: cancellation);
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => binding.platformDispatcher.semanticsEnabledTestValue = false);
  tearDown(binding.platformDispatcher.clearSemanticsEnabledTestValue);

  testWidgets('partial preview preserves CFR holds and absolute tap time', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('compose_preview_');
      final runner = _CaptureRunner();
      final renderer = ComposeRenderOrchestrator(runner: runner);
      try {
        final result = await renderer.renderVideo(
          source: r"""
            compose({
              config: {width:160,height:160,fps:24,durationFrames:48},
              renderFrame(ctx, f) {
                ctx.clear(f < 12 || f >= 36 ? '#888888' :
                  f < 13 ? '#ff0000' : f < 16 ? '#00ff00' :
                  f < 20 ? '#0000ff' : f < 28 ? '#ff0000' :
                  f < 32 ? '#0000ff' : '#00ff00');
              },
              renderAudio(a) { a.addTap(1, {gain:0.6, pitchHz:640}); }
            });
          """,
          startSec: 0.5,
          endSec: 1.5,
          chunkSize: 8,
          resolveSources: (_) async => const {},
          outputFile: File('${dir.path}/preview.mp4'),
        );
        expect(result.frameCount, 24);
        expect(result.hasAudio, isTrue);
        expect(result.durationSec, closeTo(1, 0.05));
        // 三个分块分别有 3、1、2 幅不同画面，各附 1 帧固定尾部时间点。
        expect(
          runner.rawBytes.values.reduce((a, b) => a + b),
          9 * 160 * 160 * 4,
        );
        final pixels = File('${dir.path}/pixels.rgb');
        final samples = File('${dir.path}/audio.f32');
        await runner.execute(
          [
            '-y',
            '-i',
            result.file.path,
            '-map',
            '0:v:0',
            '-pix_fmt',
            'rgb24',
            '-fps_mode',
            'passthrough',
            '-f',
            'rawvideo',
            pixels.path,
            '-map',
            '0:a:0',
            '-ac',
            '1',
            '-ar',
            '48000',
            '-f',
            'f32le',
            samples.path,
          ],
          probe: false,
          cancellation: MediaCancellation(),
        );
        final frames = await pixels.readAsBytes();
        expect(frames.length, 24 * 160 * 160 * 3);
        for (var i = 0; i < 24; i++) {
          final channel = i == 0 || (i >= 8 && i < 16)
              ? 0
              : i < 4 || i >= 20
              ? 1
              : 2;
          expect(
            frames[i * 160 * 160 * 3 + channel],
            greaterThan(200),
            reason: 'frame $i',
          );
        }
        final pcm = Float32List.sublistView(await samples.readAsBytes());
        var peak = 0;
        for (var i = 1; i < pcm.length; i++) {
          if (pcm[i].abs() > pcm[peak].abs()) {
            peak = i;
          }
        }
        expect(pcm[peak].abs(), greaterThan(0.01));
        expect(peak / 48000, closeTo(.5, .045));

        var resolved = 0;
        final valid = await renderer.validate(
          r"""
          compose({
            config: {width:160,height:160,fps:24,durationFrames:48,
                     sources:{v:{path:"preview.mp4"},unused:{path:"unused.mp4"}}},
            renderFrame(ctx, f) {
              if(f === 21 || f === 34){
                const source=ctx.source('v');
                if(source.width !== 160 || source.height !== 160 ||
                   Math.abs(source.fps-24)>0.01 || Math.abs(source.duration-1)>.05) {
                   throw Error('Wrong source metadata');
                }
              }
              ctx.clear('#000');
            },
            renderAudio(a){ a.addTap(0, {pitchHz:528}); }
          });
        """,
          allFrames: true,
          resolveSources: (specs) async {
            resolved++;
            expect(specs.keys, ['v']);
            return {'v': result.file};
          },
        );
        expect(resolved, 1);
        expect(valid.diagnostics['validated_frame_count'], 48);
        expect(valid.diagnostics['audio_event_count'], 1);
      } finally {
        await dir.delete(recursive: true);
      }
    });
  }, semanticsEnabled: false, timeout: const Timeout(Duration(minutes: 2)));
}
