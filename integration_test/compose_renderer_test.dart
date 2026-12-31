// 职责: 在真实设备回归合成器预览缩放、转场、文字锚点、批量绘图与无效颜色诊断。
// 关联文件:
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/frame_decoder.dart
//   lib/shared/services/compose/draw_list.dart
//   lib/shared/services/compose/video_encoder.dart

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/models/editing/document.dart';
import 'package:reveric/shared/services/compose/canvas_renderer.dart';
import 'package:reveric/shared/services/compose/draw_list.dart';
import 'package:reveric/shared/services/compose/frame_decoder.dart';
import 'package:reveric/shared/services/compose/js_runtime.dart';
import 'package:reveric/shared/services/compose/video_encoder.dart';
import 'package:reveric/shared/services/editing/compose_bridge.dart';
import 'package:reveric/shared/services/editing/compose_sources.dart';
import 'package:reveric/shared/services/editing/service.dart';
import 'package:reveric/shared/services/editing/timeline_evaluator.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/utils/storage_paths.dart';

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

class _NoScripts extends Fake implements EditingComposeBridge {
  @override
  List<ComposeProgram> get programs => const [];
}

class _Projects extends Fake implements EditingService {}

class _TransitionScripts extends Fake implements EditingScripts {
  @override
  Future<EditingScript> read(EditingComposeRef ref) async => EditingScript(
    ref.composeId,
    1,
    'blend',
    r"""
      const blend = gpu.fragment({inputs:['from','to'], fragment:
        `vec4 mainImage(vec2 uv) {
          return resolution.x == 640.0 && resolution.y == 360.0
              ? mix(sampleFrom(uv),sampleTo(uv),progress) : vec4(0.,1.,0.,1.);
        }`});
      compose({config:{role:'transition',width:640,height:360,fps:24,durationFrames:25},
        renderFrame(c){
          c.drawShader(blend,{inputs:{from:d=>d.drawInput('from'),to:d=>d.drawInput('to')}});
        }});
    """,
    const ComposeConfig(
      role: 'transition',
      width: 640,
      height: 360,
      fps: 24,
      durationFrames: 25,
      sources: {},
    ),
    false,
  );
}

class _VideoCapture extends Fake implements ComposeVideoEncoder {
  @override
  bool get prefersNV12 => false;

  late Uint8List bytes;
  @override
  Future<void> addI420Frame(Uint8List pixels, int repeat) async {
    expect(repeat, 3);
    bytes = pixels;
  }
}

// 上半幅为绿、红两块，下半幅的灰阶标记源帧序号。两种矩阵描述相同的颜色。
Future<File> _videoPatches(
  Directory dir,
  FfmpegRunner runner,
  MediaCancellation token, {
  required int width,
  required int height,
  required bool bt709,
  required bool fullRange,
}) async {
  final raw = File('${dir.path}/patches.yuv');
  final video = File('${dir.path}/patches_${width}_${bt709}_$fullRange.mp4');
  final (green, red) = switch ((bt709, fullRange)) {
    (false, false) => ([145, 54, 34], [81, 90, 240]),
    (false, true) => ([150, 44, 21], [76, 85, 255]),
    (true, false) => ([173, 42, 26], [63, 102, 240]),
    (true, true) => ([182, 30, 12], [54, 99, 255]),
  };
  final bytes = Uint8List(width * height * 3 ~/ 2 * 5);
  var start = 0;
  for (var frame = 0; frame < 5; frame++) {
    for (var plane = 0; plane < 3; plane++) {
      final w = plane == 0 ? width : width ~/ 2;
      final h = plane == 0 ? height : height ~/ 2;
      for (var row = 0; row < h ~/ 2; row++) {
        bytes.fillRange(start, start + w ~/ 2, green[plane]);
        bytes.fillRange(start + w ~/ 2, start + w, red[plane]);
        start += w;
      }
      final end = start + w * h ~/ 2;
      final gray = 25 + frame * 50;
      final luma = fullRange ? ((gray - 16) * 255 / 219).round() : gray;
      bytes.fillRange(start, end, plane == 0 ? luma : 128);
      start = end;
    }
  }
  await raw.writeAsBytes(bytes);
  await runner.execute(
    [
      '-f', 'rawvideo',
      '-s', '${width}x$height',
      '-pix_fmt', 'yuv420p',
      '-framerate', '24',
      '-i', raw.path,
      '-c:v', 'libx264',
      '-crf', '8',
      // 无矩阵标记的素材由渲染器按 BT.601 读取。
      if (bt709 || fullRange) ...['-colorspace', bt709 ? 'bt709' : 'smpte170m'],
      if (fullRange) ...['-color_range', 'pc'],
      video.path,
    ],
    probe: false,
    cancellation: token,
  );
  return video;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => binding.platformDispatcher.semanticsEnabledTestValue = false);
  tearDown(binding.platformDispatcher.clearSemanticsEnabledTestValue);

  test(
    'native and composed frames share BT.709 color, crop and repeat order',
    () async {
      final dir = await Directory.systemTemp.createTemp('compose_nv12_');
      addTearDown(() => dir.delete(recursive: true));
      final runner = FfmpegRunner();
      final token = MediaCancellation();
      // 宽度不对齐到 256 字节，验证拷贝时没有把 D3D11 RowPitch 当作画面宽度。
      const width = 352, height = 192;
      final sources = <String, File>{};
      // 仅 BT.709 限幅等尺寸可直接复用源帧，其他输入须验证转色或缩放。
      final cases = [
        (2.0, false, false),
        (1.0, true, false),
        (.5, false, false),
        (1.0, false, false),
        (1.0, false, true),
        (1.0, true, true),
        (2.0, true, false),
      ];
      for (final (i, (scale, bt709, fullRange)) in cases.indexed) {
        sources['v$i'] = await _videoPatches(
          dir,
          runner,
          token,
          width: (width * scale).round(),
          height: (height * scale).round(),
          bt709: bt709,
          fullRange: fullRange,
        );
      }
      final decoder = ComposeFrameDecoder(
        runner: runner,
        sources: sources,
        tempDir: dir,
      );
      addTearDown(decoder.dispose);
      final output = File('${dir.path}/mixed.mp4');
      final encoder = await ComposeVideoEncoder.open(
        file: output,
        width: width,
        height: height,
        fps: 24,
        crf: 12,
        cancellation: token,
      );
      addTearDown(encoder.dispose);
      final renderer = ComposeCanvasRenderer();
      addTearDown(renderer.releaseTextures);
      for (final (index, (scale, _, _)) in cases.indexed) {
        final first = index * 6;
        final plans = <ComposeFramePlan>[
          for (var i = 0; i < 5; i++)
            ComposeFramePlan(
              frame: first + (i == 0 ? 0 : i + 1),
              ops: [
                {
                  'op': 'drawVideo',
                  'source': 'v$index',
                  'timeSec': i / 24,
                  'dstRect': [0, 0, width, height],
                  // 第三帧强制走 Flutter 作为颜色参照，第四帧只保留左半幅。
                  if (i == 2) 'border': {'width': 4, 'color': '#ffffff'},
                  'srcRect': [
                    0,
                    0,
                    i == 3 ? width * scale ~/ 2 : width * scale,
                    height * scale,
                  ],
                },
              ],
            ),
        ];
        final hits = renderer.nativeFrames;
        final snapshots = decoder.textureFrames;
        final progress = <int>[];
        await renderer.encodeBatch(
          plans,
          token,
          width: width,
          height: height,
          scale: 1,
          end: first + 6,
          decoder: decoder,
          encoder: encoder,
          onProgress: progress.add,
        );
        expect(progress, [for (var i = 2; i <= 6; i++) first + i]);
        expect(
          renderer.nativeFrames - hits,
          3,
          reason: 'source ${cases[index]}',
        );
        expect(decoder.textureFrames - snapshots, 2);
      }
      await encoder.finish();
      await decoder.preload({}, token);
      for (final factor in [1, 2, .5]) {
        final variants = cases.where((c) => c.$1 == factor);
        final converted = variants.where((c) => factor != 1 || !c.$2 || c.$3);
        final stats = decoder.textureTimings(
          (width * factor).round(),
          (height * factor).round(),
        );
        if (Platform.isWindows) {
          // 不支持单次转换的驱动仍须用两次 Blt 正确输出相同颜色。
          expect(
            stats['nativeSingleBltFrames']! + stats['nativeDoubleBltFrames']!,
            converted.length * 3,
          );
          expect(stats['nativeNV12Frames'], variants.length * 3);
        } else {
          expect(stats['nativePixelFrames'], variants.length * 3);
          expect(
            stats['nativeReusedFrames'],
            (variants.length - converted.length) * 3,
          );
        }
      }
      final raw = File('${dir.path}/mixed.yuv');
      await runner.execute(
        [
          '-i',
          output.path,
          '-fps_mode',
          'passthrough',
          '-pix_fmt',
          'yuv420p',
          '-f',
          'rawvideo',
          raw.path,
        ],
        probe: false,
        cancellation: token,
      );
      final data = await raw.readAsBytes();
      const area = width * height, stride = area * 3 ~/ 2;
      expect(data, hasLength(stride * 6 * cases.length));
      for (var frame = 0; frame < 6 * cases.length; frame++) {
        final index = frame % 6;
        void patch(int x, int y, List<int> yuv) {
          final start = frame * stride;
          final chroma = start + area + (y ~/ 2) * (width ~/ 2) + x ~/ 2;
          final offsets = [start + y * width + x, chroma, chroma + area ~/ 4];
          for (final (plane, offset) in offsets.indexed) {
            expect(
              data[offset],
              closeTo(yuv[plane], 6),
              reason: 'frame $frame at ($x, $y), plane $plane',
            );
          }
        }

        const green = [173, 42, 26], red = [63, 102, 240];
        patch(width ~/ 4, height ~/ 4, green);
        patch(width * 3 ~/ 4, height ~/ 4, index == 4 ? green : red);
        final gray = [25, 25, 75, 125, 175, 225][index];
        patch(width ~/ 2, height * 3 ~/ 4, [gray, 128, 128]);
      }
    },
    skip: !Platform.isWindows && !Platform.isMacOS,
  );

  test(
    'full-frame video reuses original and downsampled pixels without cropping',
    () async {
      final dir = await Directory.systemTemp.createTemp('compose_direct_');
      addTearDown(() => dir.delete(recursive: true));
      final runner = FfmpegRunner();
      final token = MediaCancellation();
      final file = File('${dir.path}/bars.mp4');
      await runner.execute(
        [
          '-f',
          'lavfi',
          '-i',
          'smptebars=size=160x160:rate=24',
          '-frames:v',
          '4',
          '-c:v',
          'libx264',
          '-pix_fmt',
          'yuv420p',
          file.path,
        ],
        probe: false,
        cancellation: token,
      );
      final decoder = ComposeFrameDecoder(
        runner: runner,
        sources: {'test': file},
        tempDir: dir,
      );
      addTearDown(decoder.dispose);
      await decoder.preload({
        'test': [0],
      }, token);
      final cached = decoder.getCached('test', 0)!;
      final renderer = ComposeCanvasRenderer();
      // 空前景强制执行完整绘制路径，包含黑底、画布缩放与最终的编码回读。
      final reference = ComposeCanvasRenderer(drawForeground: (_, _, _) {});
      addTearDown(renderer.releaseTextures);
      addTearDown(reference.releaseTextures);
      final timeline = EditingTimelineEvaluator(
        EditingDocument.empty('1:1').copyWith(
          clips: const [
            EditingClip(
              id: 'a',
              trackId: 'V1',
              startFrame: 0,
              durationFrames: 4,
              content: EditingVideoContent(
                source: EditingSource(
                  assetId: 'test',
                  mediaType: 'video',
                  durationUs: 166667,
                ),
              ),
            ),
          ],
        ),
        _NoScripts(),
        (_) async => (cached.width, cached.height),
      );
      final plan = await timeline.evaluate(0, (_, _) => true);
      Future<Uint8List> encode(
        ComposeCanvasRenderer canvas,
        ComposeFramePlan frame,
        double scale,
      ) async {
        final capture = _VideoCapture();
        await canvas.encodeFrame(
          frame,
          width: timeline.size.$1,
          height: timeline.size.$2,
          scale: scale,
          decoder: decoder,
          encoder: capture,
          repeat: 3,
        );
        return capture.bytes;
      }

      final expected = await encode(reference, plan, 160 / 1080);
      expect(reference.directFrames, 0);
      final pixels = await encode(renderer, plan, 160 / 1080);
      expect(renderer.directFrames, 1);
      expect(pixels, expected);

      const video = <String, dynamic>{
        'op': 'drawVideo',
        'source': 'test',
        'dstRect': [0, 0, 160, 160],
      };
      Future<ui.Image> preview(
        List<Map<String, dynamic>> ops, {
        double scale = 1,
      }) => renderer.renderImage(
        ComposeFramePlan.fromJson(0, ops),
        width: 160,
        height: 160,
        decoder: decoder,
        scale: scale,
      );
      for (final ops in [
        [video],
        [
          {'op': 'clear', 'color': '#fff'},
          video,
        ],
      ]) {
        final image = await preview(ops);
        expect(image.isCloneOf(cached), isTrue);
        image.dispose();
      }
      expect(renderer.directFrames, 3);
      for (final modifier in <Map<String, dynamic>>[
        {
          'srcRect': [1, 0, 159, 160],
        },
        {
          'dstRect': [0, 0, 160, 159],
        },
        {'opacity': .5},
        {'radius': 10},
        {
          'border': {'width': 2},
        },
        {'blur': 2},
        {'blendMode': 'screen'},
        {
          'effects': [
            {'type': 'colorGrade', 'contrast': 1.2},
          ],
        },
      ]) {
        final image = await preview([
          {...video, ...modifier},
        ]);
        expect(image.isCloneOf(cached), isFalse, reason: modifier.toString());
        image.dispose();
      }
      (await preview([video], scale: .5)).dispose();
      (await preview([video, video])).dispose();
      (await preview([
        {'op': 'clear', 'color': '#000000'},
        {'op': 'save'},
        {'op': 'translate', 'dx': 79, 'dy': 80},
        {'op': 'translate', 'dx': -80, 'dy': -80},
        video,
        {'op': 'restore'},
      ])).dispose();
      expect(renderer.directFrames, 3);

      // 换一帧，避免沿用首帧的原尺寸缓存。时间线仍传入 160×160 的完整源矩形。
      final next = await timeline.evaluate(1, (_, _) => true);
      const scale = 80 / 1080;
      await decoder.preparedBatches([next], token, scale: scale).drain<void>();
      final smaller = decoder.getCached('test', 1 / 24)!;
      expect((smaller.width, smaller.height), (80, 80));
      final expectedSmall = await encode(reference, next, scale);
      expect(await encode(renderer, next, scale), expectedSmall);
      expect(renderer.directFrames, 4);

      const scaled = {...video, 'timeSec': 1 / 24};
      final whole = await preview([scaled], scale: .5);
      expect(whole.isCloneOf(smaller), isTrue);
      whole.dispose();
      // 左上角四分之一的裁剪尺寸恰好等于输出尺寸，仍须重新采样。
      final crop = await preview([
        {
          ...scaled,
          'srcRect': [0, 0, 80, 80],
        },
      ], scale: .5);
      expect(crop.isCloneOf(smaller), isFalse);
      crop.dispose();
      expect(renderer.directFrames, 5);
    },
  );

  test('frame planning validates vertex indices before rendering', () {
    ComposeFramePlan plan(List<num> indices) => ComposeFramePlan.fromJson(42, [
      {'op': 'clear', 'color': '#000'},
      {
        'op': 'drawVertices',
        'positions': [0, 0, 80, 0, 0, 80],
        'indices': indices,
      },
    ]);

    final packed = Uint16List.fromList([0, 1, 2]);
    expect(plan(packed).ops.last['indices'], same(packed));
    for (final invalid in <List<num>>[
      Uint16List.fromList([0, 1, 3]),
      [0, 1, -1],
      [0, 1, 1.5],
      [0, 1, 65536],
    ]) {
      expect(
        () => plan(invalid),
        throwsA(
          isA<ComposeException>()
              .having((e) => e.details?['frame'], 'frame', 42)
              .having((e) => e.details?['op_index'], 'op', 1)
              .having((e) => e.details?['field'], 'field', 'indices[2]'),
        ),
      );
    }
  });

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
                10,
                80,
                20,
                20,
                1,
                0,
                0,
                1,
                50,
                80,
                20,
                20,
                0,
                1,
                0,
                1,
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
            {
              'op': 'drawVertices',
              'positions': [110, 5, 150, 5, 110, 55, 150, 55],
              'indices': [0, 1, 3.0],
              'color': '#ff0000',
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
          expect(pixel(140, 30, 0), greaterThan(225));
          expect(pixel(120, 30, 0), lessThan(10));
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
          renderer.releaseTextures();
          await decoder.dispose();
          image.dispose();
        }
      });
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test(
    'motion graphics, particles and tilted planes retain placement at preview scale',
    () async {
      final session = await ComposeJsSession.open(r"""
        const anim = std.motion.tracks({p:[[0,0],[1,1]]},{durationInFrames:25});
        const path = std.motion.path([[30,30],[70,30]]);
        const shape = std.shape.morph(std.shape.create('polygon',{radius:13}),
          std.shape.create('star',{radius:14}));
        const emit = std.motion.emitter({burst:1,lifeSec:2,origin:[270,30],speed:20,
          spread:0,angle:0,size:[10,10],color:'#0f0',alpha:[1,1]});
        compose({config:{width:320,height:240,fps:24,durationFrames:25},
          renderFrame(ctx,f){
            const {p}=anim(f);
            const cam=std.camera.perspective(ctx,{fovDeg:90,position:[160,120,120]});
            cam.draw([
              {position:[170,120,60],size:[30,30],rotation:[0,Math.PI/6,0],
                draw:c=>c.fillRect([0,0,30,30],'#f00')},
              {size:[160,120],draw:c=>c.fillRect([0,0,160,120],'#00f')},
              {position:[160,120,150],draw:c=>c.clear('#fff')}
            ]);
            ctx.layer(path.at(p),c=>{
              std.motion.repeat(c,{count:2,step:[0,32]},a=>std.shape.draw(a,shape(p),{color:'#ff0'}));
            });
            emit(ctx);
          }});
      """);
      addTearDown(session.close);
      final decoder = ComposeFrameDecoder(
        runner: FfmpegRunner(),
        sources: const {},
        tempDir: Directory.systemTemp,
      );
      addTearDown(decoder.dispose);
      final renderer = ComposeCanvasRenderer();
      addTearDown(renderer.releaseTextures);
      final plans = await session.evaluateFrames([12, 0]);
      for (final scale in [1.0, .5]) {
        for (final plan in plans) {
          final pixels = await renderer.renderFrame(
            plan,
            width: 320,
            height: 240,
            decoder: decoder,
            scale: scale,
          );
          int channel(int x, int y, int k) =>
              pixels[((y * scale).round() * (320 * scale).round() +
                          (x * scale).round()) *
                      4 +
                  k];
          expect(channel(180, 120, 0), greaterThan(230), reason: 'near plane');
          expect(channel(100, 120, 2), greaterThan(230), reason: 'far plane');
          expect(channel(260, 120, 2), lessThan(15), reason: 'plane clip');
          final x = plan.frame == 12 ? 50 : 30;
          for (final y in [30, 62]) {
            expect(
              channel(x, y, 0),
              greaterThan(230),
              reason: 'shape at $x,$y',
            );
            expect(channel(x, y, 1), greaterThan(230));
          }
          expect(
            channel(plan.frame == 12 ? 280 : 270, 30, 1),
            greaterThan(230),
          );
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test(
    'desktop shader inputs preserve crop, alpha, transforms and seams',
    () async {
      final recording = ui.PictureRecorder();
      final canvas = ui.Canvas(recording);
      canvas.drawColor(const ui.Color(0xff0000ff), ui.BlendMode.src);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, 80, 160),
        ui.Paint()..color = const ui.Color(0xffff0000),
      );
      final picture = recording.endRecording();
      final texture = await picture.toImage(160, 160);
      picture.dispose();
      addTearDown(texture.dispose);
      final decoder = _TextureDecoder(texture);
      addTearDown(decoder.dispose);
      final renderer = ComposeCanvasRenderer();
      addTearDown(renderer.releaseTextures);
      await RevericPaths.initialize();
      final session = await ComposeJsSession.open(r"""
      const field=gpu.fragment('vec4 mainImage(vec2 uv){return vec4(uv,progress,1.0);}');
      const flip=gpu.fragment({input:true,fragment:
        'vec4 mainImage(vec2 uv){return sampleSource(vec2(1.-uv.x,uv.y));}'});
      const tile=gpu.mesh({grid:[2,2], uniforms:{x:'float',color:'vec3'},varyings:{tint:'vec3'},
        vertex:'vec2 mainVertex(vec2 uv,vec4 attr){tint=color;return uv*40.0+vec2(x,0.0);}',
        fragment:'vec4 mainImage(vec2 uv){return vec4(tint,1.0);}'});
      compose({config:{width:320,height:180,fps:24,durationFrames:2,sources:{test:{path:'image.png'}}},
        renderFrame(c,f){
          c.layer({effects:[{type:flip}]},d=>d.drawShader(field));
          c.drawImage('test',{srcRect:[0,0,80,160],dstRect:[0,0,80,80],effects:[{type:flip}],opacity:0.5});
          c.drawVideo('test',0,{dstRect:[240,0,80,80],effects:[{type:flip},{type:flip}]});
          c.layer({position:[100.5,90],scale:1.25},d=>{
            d.drawMesh(tile,{params:{x:0,color:[1,0,0]}});
            d.drawMesh(tile,{params:{x:40,color:[0,1,0]}});
          });
        }});
    """);
      addTearDown(session.close);
      final plans = await session.evaluateFrames([1, 0, 1]);
      for (final scale in [1.0, .5]) {
        Uint8List? first;
        for (final plan in plans) {
          final raw = await renderer.renderFrame(
            plan,
            width: 320,
            height: 180,
            decoder: decoder,
            scale: scale,
          );
          List<int> at(int x, int y) {
            final index =
                4 *
                ((y * scale).floor() * (320 * scale).round() +
                    (x * scale).floor());
            return raw.sublist(index, index + 3);
          }

          expect(at(40, 40)[0], closeTo(239, 3));
          expect(at(40, 40)[2], closeTo(127 * plan.frame, 3));
          expect(at(128, 40)[0], closeTo(153, 3));
          expect(at(128, 40)[1], closeTo(57, 3));
          expect(at(128, 40)[2], closeTo(255 * plan.frame, 2));
          expect(at(250, 40), [255, 0, 0]);
          expect(at(310, 40), [0, 0, 255]);
          expect(at(120, 110), [255, 0, 0]);
          expect(at(180, 110), [0, 255, 0]);
          expect(at(150, 110)[2], lessThan(3));
          if (plan.frame == 1) {
            first ??= raw;
            expect(raw, first);
          }
        }
      }
      // 在 Metal 上也覆盖非 Apple 的像素上传路径。只有静态图片进入图集缓存。
      final upload = ComposeCanvasRenderer(wrapGpuImages: false);
      addTearDown(upload.releaseTextures);
      List<Object>? previous;
      for (final plan in plans) {
        final pixels = await upload.renderFrame(
          plan,
          width: 320,
          height: 180,
          decoder: decoder,
        );
        expect(pixels[(40 * 320 + 128) * 4 + 2], closeTo(255 * plan.frame, 2));
        expect(upload.cachedGpuImageCount, 1);
        final textures = upload.shaderUploadTextures;
        expect(textures, hasLength(3)); // 离屏层、视频源、第一道滤镜输出。
        expect(textures.toSet(), hasLength(3));
        if (previous != null) {
          for (var i = 0; i < textures.length; i++) {
            expect(textures[i], same(previous[i]));
          }
        }
        previous = textures;
      }
      await upload.renderFrame(
        ComposeFramePlan(frame: 0, ops: const [], programs: session.programs),
        width: 320,
        height: 180,
        decoder: decoder,
      );
      expect(upload.shaderUploadTextures, isEmpty);
      expect(upload.cachedGpuImageCount, 1);
      final png = await renderer.renderFrame(
        plans.first,
        width: 320,
        height: 180,
        decoder: decoder,
        asPng: true,
      );
      expect(png.take(4), [137, 80, 78, 71]);
    },
    skip: Platform.isIOS || Platform.isAndroid,
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test(
    'a 640x360 transition retains one-pixel timeline detail and the script resolution',
    () async {
      await RevericPaths.initialize();
      const transition = EditingTransition(
        id: 'join',
        trackId: 'V1',
        fromClipId: 'a',
        toClipId: 'b',
        type: 'compose',
        durationFrames: 25,
        timeMode: 'freeze',
        compose: EditingComposeRef(
          composeId: 'cmp_00000000000000000000000000000000',
          revision: 1,
        ),
      );
      final doc = EditingDocument.empty('16:9', fps: 24).copyWith(
        transitions: const [transition],
        clips: [
          for (final (index, id) in ['a', 'b'].indexed)
            EditingClip(
              id: id,
              trackId: 'V1',
              startFrame: index * 48,
              durationFrames: 48,
              content: EditingVideoContent(
                source: EditingSource(
                  assetId: id,
                  mediaType: 'image',
                  durationUs: 0,
                ),
              ),
            ),
        ],
      )..validate();
      final runner = FfmpegRunner();
      final bridge = await EditingComposeBridge.open(
        doc,
        _Projects(),
        runner,
        Directory.systemTemp,
        MediaCancellation(),
        {},
        scripts: _TransitionScripts(),
      );
      addTearDown(bridge.dispose);
      final decoder = ComposeFrameDecoder(
        runner: runner,
        sources: const {},
        tempDir: Directory.systemTemp,
      );
      addTearDown(decoder.dispose);
      final renderer = ComposeCanvasRenderer();
      addTearDown(renderer.releaseTextures);
      for (final (width, scale, expected) in [
        (1920, .5, (960, 540)),
        (1920, 1.0, (1920, 1080)),
        (1920, 2.0, (3840, 2160)),
        (2520, 2.0, (3840, 1646)),
      ]) {
        final ops = await bridge.draw(
          12,
          (width, 1080),
          transition: transition,
          progress: .5,
          from: [
            {
              'op': 'drawRect',
              'rect': [90, 0, 1, 1080],
              'color': '#f00',
            },
          ],
          to: [
            {'op': 'clear', 'color': '#00f'},
          ],
        );
        final pixels = await renderer.renderFrame(
          ComposeFramePlan.timeline(
            frame: 12,
            ops: ops,
            programs: bridge.programs,
          ),
          width: width,
          height: 1080,
          scale: scale,
          decoder: decoder,
        );
        expect(renderer.shaderTargetSizes, [expected]);
        expect(
          pixels.length,
          (width * scale).round() * (1080 * scale).round() * 4,
        );
        if (scale == 1) {
          // 单像素竖线不能向两侧扩散，背景来自另一个输入。
          int red(int x) => pixels[(100 * width + x) * 4];
          expect(red(89), 0);
          expect(red(90), closeTo(128, 2));
          expect(red(91), 0);
          expect(pixels[(100 * width + 90) * 4 + 2], closeTo(128, 2));
        }
      }
    },
    skip: Platform.isIOS || Platform.isAndroid,
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test('nested shaders use the transformed local axes only once', () async {
    await RevericPaths.initialize();
    final session = await ComposeJsSession.open(r"""
      const plain = gpu.fragment('vec4 mainImage(vec2 uv){return vec4(uv,0.,1.);}');
      const blend = gpu.fragment({inputs:['a','b'],fragment:
        'vec4 mainImage(vec2 uv){return mix(sampleA(uv),sampleB(uv),0.5);}'});
      compose({config:{width:320,height:180,fps:24,durationFrames:1},
        renderFrame(c){
          c.translate(170,120);
          c.rotate(Math.PI/2);
          c.scale(-2,3);
          c.drawShader(blend,{rect:[0,0,40,20],inputs:{
            a:d=>{d.scale(2,2); d.drawShader(plain,{rect:[0,0,20,10]});},
            b:d=>d.clear('#00f')
          }});
        }});
    """);
    addTearDown(session.close);
    final decoder = ComposeFrameDecoder(
      runner: FfmpegRunner(),
      sources: const {},
      tempDir: Directory.systemTemp,
    );
    addTearDown(decoder.dispose);
    final renderer = ComposeCanvasRenderer();
    addTearDown(renderer.releaseTextures);
    final plan = (await session.evaluateFrames([0])).single;
    for (final scale in [1.0, .5]) {
      await renderer.renderFrame(
        plan,
        width: 320,
        height: 180,
        scale: scale,
        decoder: decoder,
      );
      final size = ((80 * scale).round(), (60 * scale).round());
      expect(renderer.shaderTargetSizes, [size, size]);
    }
  }, skip: Platform.isAndroid || Platform.isIOS);

  test(
    'dual fragments isolate named scenes and blend straight alpha at preview scale',
    () async {
      await RevericPaths.initialize();
      final session = await ComposeJsSession.open(r"""
        const blend = gpu.fragment({inputs:['from','to'], uniforms:{gain:'float'},
          fragment:'vec4 mainImage(vec2 uv){return mix(sampleFrom(uv),sampleTo(uv),progress*gain);}'});
        const select = gpu.fragment({inputs:['unused','tint'],
          fragment:'vec4 mainImage(vec2 uv){return sampleTint(uv);}'});
        const corner = gpu.mesh({grid:[1,1],
          vertex:'vec2 mainVertex(vec2 uv,vec4 attr){return resolution*(0.75+0.25*uv);}',
          fragment:'vec4 mainImage(vec2 uv){return vec4(1.,1.,0.,1.);}'});
        compose({config:{width:320,height:180,fps:24,durationFrames:3,
          sources:{test:{path:'blue.png'}},
          params:{large:{type:'boolean',default:false}}},
          renderFrame(c,f){
            c.clear('#0f0');
            c.translate(8,10);
            const rect = c.params.large ? [0,0,3840,3840] : [32,20,240,120];
            c.drawShader(blend,{rect,params:{gain:1},inputs:{
              to:d=>{
                if (f===1) {
                  d.drawShader(select,{inputs:{
                    unused:e=>e.clear('#f00'),
                    tint:e=>{e.drawVideo('test',0);e.drawMesh(corner);}
                  }});
                } else { d.drawImage('test'); }
              },
              from:d=>d.fillRect([0,0,d.width/2,d.height],'#80ff0000')
            }});
          }});
      """);
      addTearDown(session.close);
      final recorder = ui.PictureRecorder();
      ui.Canvas(
        recorder,
      ).drawColor(const ui.Color(0xff0000ff), ui.BlendMode.src);
      final picture = recorder.endRecording();
      final texture = await picture.toImage(24, 24);
      picture.dispose();
      addTearDown(texture.dispose);
      final decoder = _TextureDecoder(texture);
      addTearDown(decoder.dispose);
      final plans = await session.evaluateFrames([0, 2, 1]);
      for (final wrap in [null, false]) {
        final renderer = ComposeCanvasRenderer(wrapGpuImages: wrap);
        addTearDown(renderer.releaseTextures);
        Future<Uint8List> render(ComposeFramePlan plan, double scale) =>
            renderer.renderFrame(
              plan,
              width: 320,
              height: 180,
              decoder: decoder,
              scale: scale,
            );
        // 两路输入各 3840² 像素，加上输出就超过 32 Mi 像素预算。
        final large = await session.timelineFrame(0, {'large': true});
        await expectLater(
          render(large, 1),
          throwsA(
            isA<ComposeException>().having(
              (e) => e.code,
              'code',
              'resource_limit',
            ),
          ),
        );
        for (final scale in [1.0, .5]) {
          List<Object>? previous;
          for (final plan in plans) {
            final pixels = await render(plan, scale);
            void check(int x, int y, List<int> expected) {
              final offset =
                  4 *
                  ((y * scale).round() * (320 * scale).round() +
                      (x * scale).round());
              for (var i = 0; i < 3; i++) {
                expect(
                  pixels[offset + i],
                  closeTo(expected[i], 3),
                  reason:
                      'frame ${plan.frame}, scale $scale, wrap $wrap, pixel $x,$y channel $i',
                );
              }
            }

            check(36, 90, [0, 255, 0]);
            check(80, 26, [0, 255, 0]);
            // 中点的左半幅是 75% 不透明的紫色，叠在绿色背景上。
            check(
              80,
              90,
              [
                [128, 127, 0],
                [96, 64, 96],
                [0, 0, 255],
              ][plan.frame],
            );
            check(
              176,
              90,
              [
                [0, 255, 0],
                // 透明黑与蓝色各占一半，合成前 alpha 为 0.5，预乘蓝色为 0.25。
                [0, 127, 64],
                [0, 0, 255],
              ][plan.frame],
            );
            if (plan.frame == 1) {
              // 嵌套输入右下角的网格使用局部画幅的尺寸。
              check(250, 130, [64, 191, 0]);
            }
            if (wrap == false && plan.frame != 1) {
              final uploads = renderer.shaderUploadTextures;
              expect(uploads.toSet(), hasLength(2));
              expect(renderer.cachedGpuImageCount, 0);
              if (previous != null) {
                expect(uploads[0], same(previous[0]));
                expect(uploads[1], same(previous[1]));
              }
              previous = uploads;
            }
          }
        }
      }
    },
    skip: Platform.isIOS || Platform.isAndroid,
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test(
    'full local backgrounds and beams draw directly at preview scale',
    () async {
      await RevericPaths.initialize();
      final session = await ComposeJsSession.open(r"""
        const split = gpu.fragment({inputs:['sky','beam'],fragment:
          'vec4 mainImage(vec2 uv){return uv.x<0.5 ? sampleSky(uv) : sampleBeam(uv);}'});
        compose({config:{width:320,height:180,fps:24,durationFrames:2},
          renderFrame(c,f){
            c.drawShader(split,{rect:[40,30,240,120],inputs:{
              sky:d=>{
                if (f===1) { d.translate(10,0); }
                std.fx.ambientBg(d,{base:'#000',grain:0,glows:[
                  {x:.25,y:.5,falloff:160,strength:1,color:'#f00'}
                ]});
              },
              beam:d=>{
                const params={glintX:.75,centerY:.5,slope:0,haloColor:'#00f',coreColor:'#00f'};
                d.drawShader('beamGlint',{rect:[0,0,d.width,d.height],params,opacity:f===0?1:.5});
                if (f===1) { d.drawShader('beamGlint',{rect:[10,10,80,40],params}); }
              }
            }});
          }
        });
      """);
      addTearDown(session.close);
      final renderer = ComposeCanvasRenderer();
      addTearDown(renderer.releaseTextures);
      final decoder = ComposeFrameDecoder(
        runner: FfmpegRunner(),
        sources: const {},
        tempDir: Directory.systemTemp,
      );
      addTearDown(decoder.dispose);
      final plans = await session.evaluateFrames([0, 1]);
      for (final scale in [1.0, .5]) {
        final before = renderer.proceduralShaderBakes;
        final pixels = await renderer.renderFrame(
          plans.first,
          width: 320,
          height: 180,
          decoder: decoder,
          scale: scale,
        );
        int channel(int x, int y, int component) =>
            pixels[4 *
                    ((y * scale).round() * (320 * scale).round() +
                        (x * scale).round()) +
                component];
        expect(renderer.proceduralShaderBakes, before);
        expect(channel(100, 90, 0), greaterThan(230));
        expect(channel(220, 90, 2), greaterThan(170));
        expect(channel(220, 60, 2), lessThan(5));
        // 平移、半透明和局部矩形仍各需一次烘焙。
        await renderer.renderFrame(
          plans.last,
          width: 320,
          height: 180,
          decoder: decoder,
          scale: scale,
        );
        expect(renderer.proceduralShaderBakes - before, 3);
      }
    },
    skip: Platform.isIOS || Platform.isAndroid,
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test(
    'ambient lights use per-axis coordinates in landscape and portrait',
    () async {
      final renderer = ComposeCanvasRenderer();
      addTearDown(renderer.releaseTextures);
      final decoder = ComposeFrameDecoder(
        runner: FfmpegRunner(),
        sources: const {},
        tempDir: Directory.systemTemp,
      );
      addTearDown(decoder.dispose);
      for (final (w, h) in [(320, 180), (180, 320)]) {
        final session = await ComposeJsSession.open("""
        compose({config:{width:$w,height:$h,fps:24,durationFrames:2},
          renderFrame(c,f){
            std.fx.ambientBg(c,{base:'#000000',grain:0,glows:f===0 ?
              [{x:.5,y:.5,falloff:160,strength:1,color:'#ff0000'}]:[]});
          }});
      """);
        addTearDown(session.close);
        final plans = await session.evaluateFrames([0, 1]);
        for (final plan in plans) {
          final data = await renderer.renderFrame(
            plan,
            width: w,
            height: h,
            decoder: decoder,
          );
          final offset = 4 * ((h ~/ 2) * w + w ~/ 2);
          expect(data[offset], plan.frame == 0 ? greaterThan(235) : equals(0));
          expect(data[offset + 1], 0);
          expect(data[offset + 2], 0);
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test(
    'transition presets render distinct frames and preserve both endpoints',
    () async {
      const presets = [
        'fade',
        'push',
        'whipPan',
        'wipe',
        'mask',
        'zoom',
        'matchZoom',
        'glitch',
        'lightLeak',
        'defocus',
        'flashWhite',
        'flashBlack',
        'dipColor',
        'zoomIn',
        'zoomOut',
        'spin',
        'radialBlur',
        'impact',
        'lumaDissolve',
        'rgbSplit',
        'tunnel',
        'swirl',
        'ripple',
        'stretch',
        'cube',
        'flip',
        'split',
        'iris',
        'filmBurn',
        'shutter',
        'inkSpread',
        'paperTear',
        'brushReveal',
        'particleDissolve',
      ];
      final session = await ComposeJsSession.open("""
        const presets = '${presets.join(' ')}'.split(' ');
        function from(c) {
          c.clear('#f00');
          c.fillRect([60,30,18,145],'#ff0');
          c.fillRect([195,80,55,80],'#700');
        }
        function to(c) {
          c.clear('#00f');
          c.fillRect([40,20,60,200],'#fff');
          c.fillRect([185,50,25,180],'#0ff');
        }
        compose({config:{width:320,height:240,fps:24,durationFrames:(presets.length+1)*9},
          renderFrame(c,f){
            const type=presets[Math.floor(f/9)];
            std.transition(c,{type:type || 'zoomIn', progress:(f%9)/8, from,to,
              params:type==='mask' ? {mask:(_,p)=>'M0 0 L'+(640*p)+' 0 L0 '+(480*p)+' Z'} :
                type==='dipColor'||type==='lightLeak' ? {color:'#0f0'} : {},
              effects:type ? {} :
                {motionBlur:.8,radialBlur:.5,rgbSplit:.15,flash:.3,shake:.2}});
          }});
      """);
      addTearDown(session.close);
      final decoder = ComposeFrameDecoder(
        runner: FfmpegRunner(),
        sources: const {},
        tempDir: Directory.systemTemp,
      );
      addTearDown(decoder.dispose);
      final renderer = ComposeCanvasRenderer();
      addTearDown(renderer.releaseTextures);
      Future<Uint8List> render(int frame, double scale) async {
        final plan = (await session.evaluateFrames([frame])).single;
        return renderer.renderFrame(
          plan,
          width: 320,
          height: 240,
          decoder: decoder,
          scale: scale,
        );
      }

      for (final scale in [1.0, .5]) {
        final start = await render(0, scale);
        final end = await render(8, scale);
        final width = (320 * scale).round();
        List<int> rgb(Uint8List pixels, int x, int y) {
          final index = ((y * scale).floor() * width + (x * scale).floor()) * 4;
          return pixels.sublist(index, index + 3);
        }

        expect(rgb(start, 160, 120), [255, 0, 0]);
        expect(rgb(end, 160, 120), [0, 0, 255]);
        final samples = <String, String>{};
        for (final (i, name) in [...presets, 'combined'].indexed) {
          final first = i * 9;
          final mid = await render(first + 4, scale);
          final early = await render(first + 3, scale);
          expect(await render(first, scale), start, reason: name);
          expect(await render(first + 8, scale), end, reason: name);
          expect(await render(first + 4, scale), mid, reason: 'seek $name');
          // A sparse grid across both frames distinguishes even the two dips to black.
          final signature = [
            for (final pixels in [early, mid])
              for (var y = 6; y < 240; y += 11)
                for (var x = 4; x < 320; x += 9) ...rgb(pixels, x, y),
          ].join(',');
          expect(
            samples[signature],
            isNull,
            reason: '$name duplicates ${samples[signature]}',
          );
          samples[signature] = name;
          switch (name) {
            case 'lightLeak':
              // Three colors without explicit stops put green at half radius.
              expect(rgb(mid, 160, 120)[1], greaterThan(245));
              expect(rgb(mid, 2, 120)[1], greaterThan(245));
              expect(rgb(mid, 2, 120)[0], lessThan(155));
            case 'flashWhite':
              expect(rgb(mid, 160, 120), [255, 255, 255]);
            case 'flashBlack':
              expect(rgb(mid, 160, 120), [0, 0, 0]);
            case 'dipColor':
              expect(rgb(mid, 160, 120), [0, 255, 0]);
            case 'lumaDissolve':
              expect(rgb(mid, 50, 120), [255, 255, 255]);
              expect(rgb(mid, 160, 120), [255, 0, 0]);
            case 'iris':
            case 'split':
              expect(rgb(mid, 160, 120), [0, 0, 255]);
              expect(rgb(mid, 10, 10), [255, 0, 0]);
            case 'cube':
              expect(rgb(mid, 30, 120).first, greaterThan(100));
              expect(rgb(mid, 290, 120).last, greaterThan(100));
            case 'combined':
              expect(rgb(mid, 160, 120)[1], greaterThan(50));
          }
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'GPU effects preserve crop, alpha and separate layers across frames',
    () async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder)
        ..drawColor(const ui.Color(0xCC175DB2), ui.BlendMode.src)
        ..drawRect(
          const ui.Rect.fromLTWH(0, 0, 80, 80),
          ui.Paint()
            ..blendMode = ui.BlendMode.src
            ..color = const ui.Color(0x99D75416),
        );
      final picture = recorder.endRecording();
      final image = await picture.toImage(160, 160);
      picture.dispose();
      final decoder = _TextureDecoder(image);
      final renderer = ComposeCanvasRenderer();
      final uploadRenderer = ComposeCanvasRenderer(wrapGpuImages: false);
      final reference = ComposeCanvasRenderer(enableGpu: false);

      try {
        for (final scale in [1.0, 1.0, 0.5, 1.0]) {
          final plan = ComposeFramePlan(
            frame: 0,
            ops: [
              {'op': 'clear', 'color': '#00000000'},
              for (final left in [0, 80])
                {
                  'op': 'drawImage',
                  'source': 'test',
                  'srcRect': [left, 0, 80, 160],
                  'dstRect': [left, 0, 80, 160],
                  'opacity': 0.8,
                  'effects': [
                    {'type': 'colorGrade', 'contrast': 0.9, 'sharpen': 0},
                    {
                      'type': 'directionalBlur',
                      'angle': 0.6,
                      'amount': 0.12,
                      'mix': 0.75,
                      'streakColor': '#18b428',
                      'streakStrength': 0.3,
                    },
                    {
                      'type': 'radialBlur',
                      'mode': 'spin',
                      'strength': 0.1,
                      'center': [0.32, 0.42],
                    },
                    {'type': 'colorGrade', 'vignette': 0.4, 'sharpen': 0},
                  ],
                },
            ],
          );
          Future<Uint8List> draw(ComposeCanvasRenderer r) => r.renderFrame(
            plan,
            width: 160,
            height: 160,
            decoder: decoder,
            scale: scale,
          );
          final expected = await draw(reference);
          for (final target in [renderer, uploadRenderer]) {
            final actual = await draw(target);
            expect(actual.length, expected.length);
            var maxDiff = 0;
            for (var i = 0; i < actual.length; i++) {
              final diff = (expected[i] - actual[i]).abs();
              if (diff > maxDiff) {
                maxDiff = diff;
              }
            }
            expect(maxDiff, lessThanOrEqualTo(6), reason: 'scale=$scale');
          }
        }
        expect(reference.gpuReadbacks, 0);
        expect(uploadRenderer.gpuReadbacks, 0);
        expect(uploadRenderer.gpuEffectPasses, 0);
        expect(
          renderer.gpuEffectPasses,
          Platform.isMacOS || Platform.isIOS
              ? greaterThanOrEqualTo(12)
              : equals(0),
        );
        if (Platform.isMacOS || Platform.isIOS) {
          expect(renderer.gpuReadbacks, 4);
        } else {
          expect(renderer.gpuReadbacks, 0);
        }
      } finally {
        renderer.releaseTextures();
        uploadRenderer.releaseTextures();
        await decoder.dispose();
        image.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
