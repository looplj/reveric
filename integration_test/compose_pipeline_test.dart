// 职责: 验证合成视频连续编码时保留绝对帧、重复帧时长和音效位置。
// 关联文件:
//   lib/shared/services/compose/render_orchestrator.dart
//   lib/shared/services/compose/video_encoder.dart
//   lib/shared/services/compose/frame_decoder.dart
//   lib/shared/services/compose/audio_mixer.dart

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/services/ai/files/command_paths.dart';
import 'package:reveric/shared/services/ai/files/session_files.dart';
import 'package:reveric/shared/services/ai/media/video.dart';
import 'package:reveric/shared/services/compose/audio_mixer.dart';
import 'package:reveric/shared/services/compose/canvas_renderer.dart';
import 'package:reveric/shared/services/compose/draw_list.dart';
import 'package:reveric/shared/services/compose/frame_decoder.dart';
import 'package:reveric/shared/services/compose/render_orchestrator.dart';
import 'package:reveric/shared/services/compose/video_encoder.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/runtime.dart';

class _PlanarCapture extends Fake implements ComposeVideoEncoder {
  late Uint8List pixels;
  @override
  bool prefersNV12 = false;

  @override
  Future<void> addNV12Frame(Uint8List bytes, int repeat) async {
    expect(prefersNV12, isTrue);
    pixels = bytes;
  }

  @override
  Future<void> addI420Frame(Uint8List bytes, int repeat) async {
    pixels = bytes;
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => binding.platformDispatcher.semanticsEnabledTestValue = false);
  tearDown(binding.platformDispatcher.clearSemanticsEnabledTestValue);

  test(
    'portable I420 handles unaligned chroma rows and the last partial pixel',
    () async {
      final renderer = ComposeCanvasRenderer(wrapGpuImages: false);
      final decoder = ComposeFrameDecoder(
        runner: FfmpegRunner(),
        sources: const {},
        tempDir: Directory.systemTemp,
      );
      addTearDown(decoder.dispose);
      addTearDown(renderer.releaseTextures);
      final capture = _PlanarCapture();
      for (final (width, height) in [(160, 160), (854, 480), (162, 162)]) {
        Future<void> captureFrame() => renderer.encodeFrame(
          ComposeFramePlan(
            frame: 0,
            ops: [
              {'op': 'clear', 'color': '#ff0000'},
              {
                'op': 'drawRect',
                'rect': [0, height - 2, width, 2],
                'color': '#0000ff',
              },
            ],
          ),
          width: width,
          height: height,
          decoder: decoder,
          encoder: capture,
          repeat: 1,
        );
        capture.prefersNV12 = false;
        await captureFrame();
        final pixels = capture.pixels;
        final y = width * height;
        final uv = y ~/ 4;
        expect(pixels.length, y + 2 * uv);
        for (final (start, length, row, first, last) in [
          (0, y, width, 63, 32),
          (y, uv, width ~/ 2, 102, 240),
          (y + uv, uv, width ~/ 2, 240, 118),
        ]) {
          expect(pixels[start], closeTo(first, 2));
          expect(pixels[start + length - row], closeTo(last, 2));
          expect(pixels[start + length - 1], closeTo(last, 2));
        }
        capture.prefersNV12 = true;
        await captureFrame();
        final nv12 = capture.pixels;
        expect(nv12.length, pixels.length);
        expect(nv12.sublist(0, y), pixels.sublist(0, y));
        for (var i = 0; i < uv; i++) {
          if (nv12[y + i * 2] != pixels[y + i] ||
              nv12[y + i * 2 + 1] != pixels[y + uv + i]) {
            fail('NV12 chroma mismatch at $width x $height pair $i');
          }
        }
      }
    },
  );

  test(
    'fast validation retains the last frame with fractional audio samples',
    () async {
      final dir = await Directory.systemTemp.createTemp('compose_fraction_');
      addTearDown(() => dir.delete(recursive: true));
      final result = await ComposeRenderOrchestrator().renderVideo(
        source: r"""
        compose({
          config: {width:160,height:160,fps:59,durationFrames:13},
          renderFrame(ctx, f) { ctx.clear(f == 12 ? '#fff' : '#000'); },
          renderAudio(a) { a.addTap(0, {gain:0.3, pitchHz:640}); }
        });
      """,
        resolveSources: (_) async => const {},
        outputFile: File('${dir.path}/short.mp4'),
      );
      expect(result.frameCount, 13);
      expect(result.hasAudio, isTrue);
    },
  );

  testWidgets(
    'preview preserves CFR holds and absolute tap time across batches',
    (tester) async {
      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('compose_preview_');
        final runner = FfmpegRunner();
        final portable = ComposeCanvasRenderer(wrapGpuImages: false);
        final renderer = ComposeRenderOrchestrator(
          runner: runner,
          renderer: portable,
        );
        final rendered = <int>[];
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
            onProgress: (stage, _, count, _) {
              if (stage == 'render') {
                rendered.add(count);
              }
            },
            resolveSources: (_) async => const {},
            outputFile: File('${dir.path}/preview.mp4'),
          );
          expect(result.frameCount, 24);
          expect(portable.packedReadbacks, rendered.length);
          expect(rendered, [1, 4, 8, 16, 20, 24]);
          expect(result.hasAudio, isTrue);
          expect(result.durationSec, closeTo(1, 0.05));
          final mixer = ComposeAudioMixer(
            runner: runner,
            sources: {'song': result.file},
            tempDir: dir,
          );
          const plan = ComposeAudioPlan(
            events: [
              {
                'kind': 'clip',
                'source': 'song',
                'durationSec': 1,
                'fadeOutSec': .4,
              },
            ],
          );
          Future<Uint8List> mix(double start, double end) async {
            final file = await mixer.render(
              plan,
              durationSec: 1,
              startSec: start,
              endSec: end,
              cancellation: MediaCancellation(),
            );
            return file!.readAsBytes();
          }

          final whole = await mix(0, 1);
          final excerpt = await mix(.4, .8);
          expect(excerpt, whole.sublist(19200 * 8, 38400 * 8));
          expect(excerpt.any((x) => x != 0), isTrue);
          final canvas = ComposeCanvasRenderer();
          final check =
              await ComposeRenderOrchestrator(
                runner: runner,
                renderer: canvas,
              ).renderFrames(
                source: r"""
            compose({config:{width:320,height:240,fps:24,durationFrames:24,
              sources:{song:{path:'preview.mp4'}}}, renderFrame(c,f){
                c.staticLayer('base',()=>c.clear('#336699'));
                const beat=c.beat('song');
                std.transition(c,{type:'whipPan',progress:f/23,
                  from:x=>x.fillRect([0,0,40,40],'#fff'),
                  to:x=>x.fillRect([80,80,40,40],'#0f0')});
                std.text.animated(c,'节拍',{x:30,y:80,stagger:0,
                  fontSize:32+beat.pulse*8});
              }});
          """,
                resolveSources: (_) async => {'song': result.file},
                frameNumbers: [0, 12, 23],
              );
          expect(check.cells.map((cell) => cell['frame']), [0, 12, 23]);
          expect(check.jpeg, isNotEmpty);
          expect(canvas.staticLayerHits, 2);
          final files = SessionFiles(root: dir.path, novelId: 'compose-check');
          final snapshot = await files.copy('preview', result.file);
          final preview = await CommandPaths(
            files,
          ).resolve(files.reference(snapshot));
          final overview = await readVideoInterval(
            runner,
            files,
            'preview',
            preview,
            'visualize',
            {'start_ms': 0, 'end_ms': 1000},
            MediaCancellation(),
          );
          expect(overview['scanned_frames'], 8);
          expect(overview['cells'], isNotEmpty);
          expect(overview['file_path'], endsWith('.jpg'));
          final pixels = File('${dir.path}/pixels.rgb');
          final samples = File('${dir.path}/audio.f32');
          await runner.execute(
            [
              '-y',
              '-xerror',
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
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'a failed later batch aborts encoding without publishing',
    () async {
      final dir = await Directory.systemTemp.createTemp('compose_abort_');
      addTearDown(() => dir.delete(recursive: true));
      final output = File('${dir.path}/output.mp4');
      await expectLater(
        ComposeRenderOrchestrator().renderVideo(
          source: r"""
          compose({
            config:{width:160,height:160,fps:24,durationFrames:3},
            renderFrame(ctx, f) {
              if (f === 2) { throw Error('frame failed'); }
              ctx.clear('#fff');
            }
          });
        """,
          chunkSize: 2,
          resolveSources: (_) async => const {},
          outputFile: output,
        ),
        throwsA(
          isA<ComposeException>()
              .having((e) => e.code, 'code', 'invalid_script')
              .having((e) => e.details?['frame'], 'frame', 2),
        ),
      );
      expect(await output.exists(), isFalse);
      expect(await File('${output.path}.part.mp4').exists(), isFalse);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test(
    'native encoding recovers from a failed open and flushes the final silent hold',
    () async {
      final dir = await Directory.systemTemp.createTemp('compose_silent_');
      addTearDown(() => dir.delete(recursive: true));
      await initializeMediaRuntime();
      await expectLater(
        ComposeVideoEncoder.open(
          file: File('${dir.path}/missing/video.mp4'),
          width: 160,
          height: 160,
          fps: 24,
          crf: 15,
          cancellation: MediaCancellation(),
        ),
        throwsA(
          isA<MediaException>()
              .having((e) => e.reason, 'reason', MediaFailure.encoding_failed)
              .having((e) => e.nativeExitCode, 'nativeExitCode', lessThan(0)),
        ),
      );

      final runner = FfmpegRunner();
      final rendered = <int>[];
      final result = await ComposeRenderOrchestrator(runner: runner)
          .renderVideo(
            source: r"""
          compose({
            config: {width:3840,height:2160,fps:24,durationFrames:13},
            renderFrame(ctx, f) { ctx.clear(f < 2 ? '#fff' : '#000'); }
          });
        """,
            onProgress: (stage, _, count, _) {
              if (stage == 'render') {
                rendered.add(count);
              }
            },
            resolveSources: (_) async => const {},
            outputFile: File('${dir.path}/静音片段.mp4'),
          );
      // 4K 输出的 13 帧仍在同一规划批次内，静止画面只需绘制一次。
      expect(rendered, [2, 13]);
      expect(result.hasAudio, isFalse);
      final output = await runner.execute(
        [
          '-v',
          'error',
          '-of',
          'json',
          '-select_streams',
          'v:0',
          '-show_entries',
          'frame=pts_time:stream=color_space,color_range,pix_fmt',
          result.file.path,
        ],
        probe: true,
        cancellation: MediaCancellation(),
      );
      final probe = jsonDecode(output) as Map<String, dynamic>;
      final video = (probe['streams'] as List).single;
      expect(video['color_space'], 'bt709');
      expect(video['color_range'], 'tv');
      expect(video['pix_fmt'], 'yuv420p');
      final frames = probe['frames'] as List;
      expect(frames, hasLength(13));
      for (var i = 0; i < frames.length; i++) {
        expect(
          double.parse(frames[i]['pts_time'] as String),
          closeTo(i / 24, 1e-6),
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
  test(
    'native frame slots survive a rejected fill, a failed read and cancellation',
    () async {
      final dir = await Directory.systemTemp.createTemp('compose_slots_');
      addTearDown(() => dir.delete(recursive: true));
      await initializeMediaRuntime();
      final token = MediaCancellation();
      final encoder = await ComposeVideoEncoder.open(
        file: File('${dir.path}/cancel.mp4'),
        width: 320,
        height: 192,
        fps: 24,
        crf: 18,
        cancellation: token,
      );
      addTearDown(encoder.dispose);
      expect(encoder.supportsNativeFrames, isTrue);
      final tickets = <int>{};
      for (var i = 0; i < 3; i++) {
        expect(
          await encoder.tryNativeFrame(1, (ticket) async {
            expect(tickets.add(ticket), isTrue);
            return false;
          }),
          isFalse,
        );
      }
      final failure = StateError('native read failed');
      await expectLater(
        encoder.tryNativeFrame(1, (_) async => throw failure),
        throwsA(same(failure)),
      );
      if (Platform.isWindows) {
        // 未写入的缓冲区不能送入编码器，尤其不能误用上次的像素。
        await expectLater(
          encoder.tryNativeNV12(1, (_) async => true),
          throwsA(
            isA<MediaException>().having(
              (e) => e.reason,
              'reason',
              MediaFailure.encoding_failed,
            ),
          ),
        );
        await encoder.addNV12Frame(Uint8List(320 * 192 * 3 ~/ 2), 1);
      } else {
        await encoder.addI420Frame(Uint8List(320 * 192 * 3 ~/ 2), 1);
      }
      await expectLater(
        encoder.tryNativeFrame(1, (_) async {
          await token.cancel();
          await encoder.dispose();
          return false;
        }),
        throwsA(
          isA<MediaException>().having(
            (e) => e.reason,
            'reason',
            MediaFailure.cancelled,
          ),
        ),
      );
    },
    skip: !Platform.isWindows && !Platform.isMacOS,
  );

  test(
    'VideoToolbox rejects a queued token with no published pixel buffer',
    () async {
      final dir = await Directory.systemTemp.createTemp('compose_pixel_');
      addTearDown(() => dir.delete(recursive: true));
      await initializeMediaRuntime();
      final encoder = await ComposeVideoEncoder.open(
        file: File('${dir.path}/missing.mp4'),
        width: 320,
        height: 192,
        fps: 24,
        crf: 18,
        cancellation: MediaCancellation(),
      );
      addTearDown(encoder.dispose);
      // Apple 由编码线程取走像素，入队成功后仍须把缺帧错误传回调用方。
      expect(await encoder.tryNativeFrame(1, (_) async => true), isTrue);
      await expectLater(
        encoder.finish(),
        throwsA(
          isA<MediaException>().having(
            (e) => e.reason,
            'reason',
            MediaFailure.encoding_failed,
          ),
        ),
      );
    },
    skip: !Platform.isMacOS && !Platform.isIOS,
  );

  test(
    'ultrawide HEVC keeps the codec and all repeated frame timestamps',
    () async {
      final dir = await Directory.systemTemp.createTemp('compose_hevc_');
      addTearDown(() => dir.delete(recursive: true));
      await initializeMediaRuntime();
      const width = 5040, height = 2160;
      final file = File('${dir.path}/ultrawide.mp4');
      final token = MediaCancellation();
      final encoder = await ComposeVideoEncoder.open(
        file: file,
        width: width,
        height: height,
        fps: 24,
        crf: 18,
        videoCodec: 'hevc',
        cancellation: token,
      );
      try {
        final bytes = Uint8List(width * height * 3 ~/ 2)
          ..fillRange(width * height, width * height * 3 ~/ 2, 128);
        for (final y in [16, 90, 235]) {
          bytes.fillRange(0, width * height, y);
          await encoder.addI420Frame(bytes, 2);
        }
        await encoder.finish();
      } finally {
        await encoder.dispose();
      }
      final output = await FfmpegRunner().execute(
        [
          '-v',
          'error',
          '-of',
          'json',
          '-select_streams',
          'v:0',
          '-show_entries',
          'frame=pts_time:stream=codec_name,codec_tag_string,width,height,color_space,color_range',
          file.path,
        ],
        probe: true,
        cancellation: token,
      );
      final probe = jsonDecode(output) as Map<String, dynamic>;
      final video = (probe['streams'] as List).single;
      expect(video['codec_name'], 'hevc');
      expect(video['codec_tag_string'], 'hvc1');
      expect(video['color_space'], 'bt709');
      expect(video['color_range'], 'tv');
      expect(video['width'], width);
      expect(video['height'], height);
      final frames = probe['frames'] as List;
      expect(frames, hasLength(6));
      for (var i = 0; i < 6; i++) {
        expect(
          double.parse(frames[i]['pts_time'] as String),
          closeTo(i / 24, 1e-6),
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
