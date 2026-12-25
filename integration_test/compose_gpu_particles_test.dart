// 职责: 在设备上核验实例化粒子与图集的定位、颜色、叠放、缩放及 Canvas 回退。
// 关联文件:
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/gpu_particles.dart

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/services/compose/canvas_renderer.dart';
import 'package:reveric/shared/services/compose/draw_list.dart';
import 'package:reveric/shared/services/compose/frame_decoder.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';

class _Decoder extends ComposeFrameDecoder {
  _Decoder(this.image)
    : super(
        runner: FfmpegRunner(),
        tempDir: Directory.systemTemp,
        sources: const {},
      );

  final ui.Image image;

  @override
  ui.Image? getCached(String sourceKey, double timeSec) =>
      sourceKey == 'atlas' ? image : null;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => binding.platformDispatcher.semanticsEnabledTestValue = false);
  tearDown(binding.platformDispatcher.clearSemanticsEnabledTestValue);

  testWidgets(
    'instanced layers preserve particle order, caps, atlas transforms and Canvas fallback',
    (tester) async {
      await tester.runAsync(() async {
        final rec = ui.PictureRecorder();
        final canvas = ui.Canvas(rec);
        canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
        canvas.drawRect(
          const ui.Rect.fromLTWH(16, 0, 16, 24),
          ui.Paint()..color = const ui.Color(0xffff0000),
        );
        final picture = rec.endRecording();
        final atlas = await picture.toImage(32, 24);
        picture.dispose();
        final decoder = _Decoder(atlas);
        final renderer = ComposeCanvasRenderer();
        final uploadRenderer = ComposeCanvasRenderer(wrapGpuImages: false);
        final reference = ComposeCanvasRenderer(enableGpu: false);
        Future<Uint8List> render(
          ComposeCanvasRenderer target,
          List<Map<String, dynamic>> ops,
          double scale,
        ) => target.renderFrame(
          ComposeFramePlan(frame: 42, ops: ops),
          width: 256,
          height: 256,
          decoder: decoder,
          scale: scale,
        );

        final rects = <String, dynamic>{
          'op': 'drawParticles',
          'kind': 'rect',
          'stride': 4,
          'color': '#00f',
          'items': Float32List.fromList([
            for (var i = 0; i < 1024; i++) ...[
              (i % 32) * 4.0,
              (i ~/ 32) * 4.0,
              4,
              4,
            ],
          ]),
        };
        final circles = <String, dynamic>{
          'op': 'drawParticles',
          'kind': 'circle',
          'stride': 7,
          'items': Float32List(1024 * 7)..setAll(0, [40, 40, 20, 1, 0, 0, 0.5]),
        };
        Map<String, dynamic> line(String cap, double y) => {
          'op': 'drawParticles',
          'kind': 'line',
          'strokeWidth': 16,
          'strokeCap': cap,
          'stride': 8,
          'items': Float32List(1024 * 8)..setAll(0, [20, y, 80, y, 0, 1, 0, 1]),
        };
        final sprites = <String, dynamic>{
          'op': 'drawAtlas',
          'source': 'atlas',
          'rects': Float32List(1024 * 4)..setAll(0, [0, 0, 32, 24]),
          'transforms': Float32List(1024 * 4)..setAll(0, [0, 2, 216, 20]),
          'colors': Uint32List(1024)..[0] = 0xff00ffff,
        };
        final ops = [
          rects,
          circles,
          sprites,
          line('butt', 150),
          line('round', 182),
          line('square', 214),
        ];
        try {
          for (final target in [renderer, uploadRenderer]) {
            for (final scale in [1.0, 0.5]) {
              final actual = await render(target, ops, scale);
              final baseline = await render(reference, ops, scale);
              int pixel(int x, int y, int c) =>
                  actual[4 *
                          ((y * scale).round() * (256 * scale).round() +
                              (x * scale).round()) +
                      c];
              expect(pixel(40, 40, 0), closeTo(128, 3));
              expect(pixel(40, 40, 2), closeTo(127, 3));
              expect(pixel(56, 56, 0), lessThan(5));
              expect(pixel(124, 124, 2), greaterThan(250));
              expect(pixel(180, 40, 1), greaterThan(250));
              expect(pixel(180, 40, 0), lessThan(5));
              expect(pixel(180, 72, 1), lessThan(5));
              expect(pixel(16, 150, 1), lessThan(5));
              expect(pixel(16, 182, 1), greaterThan(250));
              expect(pixel(14, 220, 1), greaterThan(250));
              var total = 0;
              for (var i = 0; i < actual.length; i++) {
                total += (actual[i] - baseline[i]).abs();
              }
              expect(total / actual.length, lessThan(1.0));
            }
          }
          expect(uploadRenderer.gpuReadbacks, 0);
          expect(uploadRenderer.gpuParticleLayers, 2);
          expect(renderer.gpuParticleLayers, 2);
          final points = <String, dynamic>{
            'op': 'drawParticles',
            'kind': 'circle',
            'stride': 3,
            'items': Float32List.fromList([
              for (var i = 0; i < 1024; i++) ...[24, 24, 2],
            ]),
          };
          final batched = await render(renderer, [points, sprites], 1);
          expect(batched[4 * (24 * 256 + 24)], greaterThan(250));
          expect(batched[4 * (40 * 256 + 180) + 1], greaterThan(250));
          expect(renderer.gpuParticleLayers, 2);
          final fallback = await render(renderer, [
            {...rects, 'blendMode': 'plus'},
            {...circles, 'blur': 1},
            {'op': 'translate', 'dx': 16},
            rects,
          ], 1);
          expect(fallback[4 * (64 * 256 + 140) + 2], greaterThan(250));
          expect(renderer.gpuParticleLayers, 2);
          await expectLater(
            render(renderer, [
              rects,
              {...circles, 'color': 'rgba(NaN,0,0,1)'},
            ], 1),
            throwsA(
              isA<ComposeException>().having(
                (e) => e.details?['op_index'],
                'op',
                1,
              ),
            ),
          );
        } finally {
          renderer.releaseTextures();
          uploadRenderer.releaseTextures();
          await decoder.dispose();
          atlas.dispose();
        }
      });
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
