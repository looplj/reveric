// 职责: 在真实设备回归合成器预览缩放、文字锚点、批量绘图与无效颜色诊断。
// 关联文件:
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/frame_decoder.dart
//   lib/shared/services/compose/draw_list.dart

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/services/compose/canvas_renderer.dart';
import 'package:reveric/shared/services/compose/draw_list.dart';
import 'package:reveric/shared/services/compose/frame_decoder.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';

class _TextureDecoder extends ComposeFrameDecoder {
  _TextureDecoder(this.texture)
    : super(
        runner: FfmpegRunner(),
        sources: const {},
        tempDir: Directory.systemTemp,
      );

  final ui.Image texture;

  @override
  ui.Image? getCached(String sourceKey, double timeSec) =>
      sourceKey == 'test' ? texture : null;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Compose renderer maintains preview framing and draws packed data',
    (tester) async {
      await tester.runAsync(() async {
        final rec = ui.PictureRecorder();
        final canvas = ui.Canvas(rec);
        canvas.drawColor(const ui.Color(0xFF0000FF), ui.BlendMode.src);
        canvas.drawRect(
          const ui.Rect.fromLTWH(0, 0, 80, 80),
          ui.Paint()..color = const ui.Color(0xFFFF0000),
        );
        final picture = rec.endRecording();
        final image = await picture.toImage(160, 160);
        picture.dispose();
        final decoder = _TextureDecoder(image);
        final renderer = ComposeCanvasRenderer();
        Future<Uint8List> draw(
          List<Map<String, dynamic>> ops, {
          double scale = 1,
        }) => renderer.renderFrame(
          ComposeFramePlan(frame: 880, ops: ops),
          width: 160,
          height: 160,
          decoder: decoder,
          scale: scale,
        );
        try {
          for (final scale in [1.0, 0.5, 0.25]) {
            final data = await draw([
              {
                'op': 'drawVideo',
                'source': 'test',
                'timeSec': 0,
                'dstRect': [0, 0, 160, 160],
                'effects': [
                  {'type': 'colorGrade', 'sharpen': 0, 'sCurve': 0},
                ],
              },
            ], scale: scale);
            final w = (160 * scale).round();
            int channel(int x, int y, int c) =>
                data[4 * ((y * scale).round() * w + (x * scale).round()) + c];
            expect(
              channel(60, 60, 0),
              greaterThan(225),
              reason: 'red quadrant at $scale',
            );
            expect(
              channel(100, 100, 2),
              greaterThan(225),
              reason: 'blue quadrant at $scale',
            );
          }
          final layer = await draw([
            {'op': 'translate', 'dx': 80, 'dy': 80},
            {
              'op': 'saveLayer',
              'effects': [
                {'type': 'colorGrade', 'sCurve': 0, 'sharpen': 0},
              ],
            },
            {
              'op': 'drawRect',
              'rect': [-40, -40, 80, 80],
              'color': '#00ff00',
            },
            {'op': 'restore'},
          ], scale: 0.5);
          expect(layer[(30 * 80 + 30) * 4 + 1], greaterThan(225));
          expect(layer[(50 * 80 + 50) * 4 + 1], greaterThan(225));

          final text = await draw([
            {
              'op': 'drawText',
              'text': 'ABC',
              'x': 80,
              'y': 80,
              'fontSize': 30,
              'align': 'center',
              'anchorX': 0.5,
              'anchorY': 0.5,
              'letterSpacing': 2,
            },
          ]);
          final xs = [
            for (var i = 0; i < text.length; i += 4)
              if (text[i] > 100) (i ~/ 4) % 160,
          ]..sort();
          expect(xs, isNotEmpty);
          expect((xs.first + xs.last) / 2, closeTo(80, 6));

          final packed = await draw([
            {
              'op': 'drawAtlas',
              'source': 'test',
              'rects': Float32List.fromList([0, 0, 40, 40, 100, 100, 40, 40]),
              'transforms': Float32List.fromList([1, 0, 0, 0, 1, 0, 60, 0]),
            },
            {
              'op': 'drawParticles',
              'kind': 'circle',
              'stride': 3,
              'items': Float32List.fromList([20, 60, 10, 60, 60, 10]),
              'color': '#00FF00',
            },
            {
              'op': 'drawParticles',
              'kind': 'rect',
              'stride': 8,
              'items': Float32List.fromList([
                10, 80, 20, 20, 1, 0, 0, 1,
                50, 80, 20, 20, 0, 1, 0, 1,
              ]),
            },
            {
              'op': 'drawParticles',
              'kind': 'line',
              'stride': 4,
              'items': Float32List.fromList([20, 115, 60, 115]),
              'strokeWidth': 6,
            },
            {
              'op': 'drawVertices',
              'positions': Float32List.fromList([100, 80, 140, 80, 120, 140]),
              'indices': Uint16List.fromList([0, 1, 2]),
              'colors': Uint32List.fromList([
                0xff0000ff,
                0xff0000ff,
                0xff0000ff,
              ]),
            },
          ]);
          int pixel(int x, int y, int c) => packed[4 * (160 * y + x) + c];
          expect(pixel(20, 20, 0), greaterThan(225));
          expect(pixel(80, 20, 2), greaterThan(225));
          expect(pixel(20, 60, 1), greaterThan(225));
          expect(pixel(60, 60, 1), greaterThan(225));
          expect(pixel(20, 90, 0), greaterThan(225));
          expect(pixel(60, 90, 1), greaterThan(225));
          expect(pixel(40, 115, 2), greaterThan(225));
          expect(pixel(120, 100, 2), greaterThan(225));
          await expectLater(
            draw([
              {
                'op': 'drawRect',
                'rect': [0, 0, 10, 10],
                'gradient': {
                  'colors': ['#fff', 'rgba(NaN,0,0,1)'],
                },
              },
            ]),
            throwsA(
              isA<ComposeException>()
                  .having((e) => e.details?['frame'], 'frame', 880)
                  .having((e) => e.details?['op_index'], 'op', 0),
            ),
          );
        } finally {
          decoder.dispose();
          image.dispose();
        }
      });
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
