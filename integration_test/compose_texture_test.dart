// 职责: 对照双路 4K 解码、Compose 预览与 Metal 直送硬编的像素和吞吐。
// 关联文件:
//   integration_test/compose_texture.sh
//   integration_test/compose_texture.swift
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/frame_decoder.dart
//   lib/shared/services/compose/video_encoder.dart

import 'dart:ffi';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/services/compose/canvas_renderer.dart';
import 'package:reveric/shared/services/compose/draw_list.dart';
import 'package:reveric/shared/services/compose/frame_decoder.dart';
import 'package:reveric/shared/services/compose/js_runtime.dart';
import 'package:reveric/shared/services/compose/video_encoder.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';

const _root = String.fromEnvironment('COMPOSE_TEXTURE_PROBE');
const _bridge = MethodChannel('test/compose_texture');
const _count = 48;
const _checks = {0, 12, 24, 36, 47};
final _sources = {
  for (final key in ['red', 'blue']) key: File('$_root/$key.mp4'),
};

Future<ui.Image> _capture(int id, int width, int height) async {
  final scene =
      (ui.SceneBuilder()..addTexture(
            id,
            width: width.toDouble(),
            height: height.toDouble(),
          ))
          .build();
  try {
    return await scene.toImage(width, height);
  } finally {
    scene.dispose();
  }
}

void _check(Uint8List rgba, int w, int h, int frame) {
  final offset = 4 * ((h ~/ 2) * w + w ~/ 2);
  final p = frame / (_count - 1);
  final rgb = rgba.sublist(offset, offset + 3);
  for (final (i, value) in [255 * (1 - p), 0, 255 * p].indexed) {
    expect(rgb[i], closeTo(value, 12), reason: 'frame $frame center $rgb');
  }
  final y = (h / 18).floor();
  int marker(int n) => rgba[4 * (y * w + ((n * 80 + 40) * w / 3840).floor())];
  expect(marker(frame), greaterThan(220), reason: 'frame $frame marker');
  expect(
    marker((frame + 24) % _count),
    lessThan(30),
    reason: 'frame $frame background',
  );
}

void _report(String stage, Stopwatch watch) {
  final ms = watch.elapsedMicroseconds / 1000;
  // ignore: avoid_print
  print(
    '$stage $_count frames in ${ms.toStringAsFixed(1)} ms, ${(_count * 1000 / ms).toStringAsFixed(2)} fps',
  );
}

Future<List<int>> _open(File file) async {
  final ids = await _bridge.invokeListMethod<int>('open', [
    for (final source in _sources.values) source.path,
    file.path,
  ]);
  return ids!;
}

Future<void> _compose(
  List<ComposeFramePlan> plans, {
  required bool native,
  File? export,
}) async {
  final runner = FfmpegRunner();
  final token = MediaCancellation();
  final decoder = ComposeFrameDecoder(
    enableTextures: native,
    runner: runner,
    sources: _sources,
    tempDir: Directory(_root),
    enableIntraProxy: true,
  );
  final renderer = ComposeCanvasRenderer();
  final samples = <int, ui.Image>{};
  ComposeVideoEncoder? writer;
  try {
    // Both runs use the same shader cache state and precomputed JS plans.
    (await renderer.renderImage(
      const ComposeFramePlan(frame: 0, ops: []),
      width: 160,
      height: 160,
      decoder: decoder,
    )).dispose();
    final watch = Stopwatch()..start();
    if (export != null) {
      writer = await ComposeVideoEncoder.open(
        file: export,
        width: 3840,
        height: 2160,
        fps: 24,
        crf: 15,
        cancellation: token,
      );
    }
    Future<void> render(ComposeFramePlan plan) async {
      if (writer case final encoder?) {
        if (native) {
          await renderer.encodeFrame(
            plan,
            width: 3840,
            height: 2160,
            decoder: decoder,
            encoder: encoder,
            repeat: 1,
          );
          return;
        }
        final rgba = await renderer.renderFrame(
          plan,
          width: 3840,
          height: 2160,
          decoder: decoder,
        );
        await encoder.addFrame(rgba, 1);
        return;
      }
      final image = await renderer.renderImage(
        plan,
        width: 3840,
        height: 2160,
        scale: 480 / 2160,
        decoder: decoder,
      );
      if (_checks.contains(plan.frame)) {
        samples[plan.frame] = image;
      } else {
        image.dispose();
      }
    }

    for (var i = 0; i < plans.length; i += 6) {
      await for (final group in decoder.preparedBatches(
        plans.sublist(i, i + 6),
        token,
      )) {
        for (final plan in group) {
          await render(plan);
        }
      }
    }
    await writer?.finish();
    watch.stop();
    final input = native ? 'Texture' : 'RGBA';
    final output = export == null ? 'preview' : 'export';
    _report('$input Compose $output', watch);
    expect(decoder.textureFrames, native ? 2 * (_count - 1) : 0);
    if (native && export != null) {
      expect(renderer.packedReadbacks, _count);
    }
    if (native && export == null) {
      await decoder.preload({
        'red': [0.0],
      }, token);
      await _checkEffects(renderer, decoder);
    }
    for (final entry in samples.entries) {
      final img = entry.value;
      final bytes = await img.toByteData();
      _check(bytes!.buffer.asUint8List(), img.width, img.height, entry.key);
    }
  } finally {
    for (final image in samples.values) {
      image.dispose();
    }
    renderer.releaseTextures();
    await decoder.dispose();
    await writer?.dispose();
    expect(decoder.activeTextures, 0);
  }
}

// Exercise Flutter GPU directly on the imported image as well as the Canvas
// opacity layers used by std.transition. This check is outside the timed run.
Future<void> _checkEffects(
  ComposeCanvasRenderer renderer,
  ComposeFrameDecoder decoder,
) async {
  final passes = renderer.gpuEffectPasses;
  final plan = ComposeFramePlan(
    frame: 0,
    ops: [
      {
        'op': 'drawVideo',
        'source': 'red',
        'timeSec': 0 / 24,
        'dstRect': [0, 0, 384, 216],
        'effects': [
          {'type': 'colorGrade', 'contrast': 0.9, 'sharpen': 0},
          {'type': 'directionalBlur', 'amount': 0.01, 'mix': 0.5},
          {'type': 'colorGrade', 'vignette': 0.4, 'sharpen': 0},
        ],
      },
    ],
  );
  final image = await renderer.renderImage(
    plan,
    width: 384,
    height: 216,
    decoder: decoder,
  );
  try {
    expect(
      renderer.gpuEffectPasses - passes,
      Platform.isMacOS || Platform.isIOS ? 2 : 0,
    );
    final pixels = await image.toByteData();
    final center = 4 * (108 * 384 + 192);
    expect(pixels!.getUint8(center), greaterThan(200));
    expect(pixels.getUint8(center + 2), lessThan(40));
  } finally {
    image.dispose();
  }
}

Future<void> _metal(File output) async {
  final watch = Stopwatch()..start();
  final id = (await _open(output)).single;
  try {
    for (var i = 0; i < _count; i++) {
      await _bridge.invokeMethod<void>('next', i / (_count - 1));
      if (_checks.contains(i)) {
        watch.stop();
        final image = await _capture(id, 854, 480);
        try {
          _check(
            (await image.toByteData())!.buffer.asUint8List(),
            image.width,
            image.height,
            i,
          );
        } finally {
          image.dispose();
        }
        watch.start();
      }
    }
    await _bridge.invokeMethod<void>('finish');
    watch.stop();
    _report('Metal NV12 export', watch);
  } finally {
    await _bridge.invokeMethod<void>('close');
  }
}

Future<void> _verify(File video) async {
  final probe = ComposeFrameDecoder(
    runner: FfmpegRunner(),
    sources: {'video': video},
    tempDir: video.parent,
  );
  final info = await probe
      .sourceMetadata('video', MediaCancellation())
      .whenComplete(probe.dispose);
  expect([info['width'], info['height'], info['fps']], [3840, 2160, 24]);
  expect(info['duration'], closeTo(2, 0.005));
  final raw = File('${video.path}.rgba');
  final runner = FfmpegRunner();
  await runner.execute(
    [
      '-i',
      video.path,
      '-vf',
      'scale=384:216',
      '-fps_mode',
      'passthrough',
      '-pix_fmt',
      'rgba',
      '-f',
      'rawvideo',
      raw.path,
    ],
    probe: false,
    cancellation: MediaCancellation(),
  );
  final bytes = await raw.readAsBytes();
  await raw.delete();
  const size = 384 * 216 * 4;
  expect(bytes.length, size * _count);
  for (var i = 0; i < _count; i++) {
    _check(Uint8List.sublistView(bytes, i * size, (i + 1) * size), 384, 216, i);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  test(
    'dual 4K hardware surfaces reach Compose and the encoder',
    () async {
      final lib = DynamicLibrary.open('$_root/TextureProbe.dylib');
      expect(
        lib.lookupFunction<Bool Function(), bool Function()>(
          'installTextureProbe',
        )(),
        isTrue,
      );
      addTearDown(() => _bridge.invokeMethod<void>('shutdown'));
      final session = await ComposeJsSession.open("""
      compose({
        config:{width:3840,height:2160,fps:24,durationFrames:$_count,
          sources:{red:{path:'red.mp4'},blue:{path:'blue.mp4'}}},
        renderFrame(ctx,f){
          const draw = key => c => c.drawVideo(key,f/24,{dstRect:[0,0,3840,2160]});
          std.transition(ctx,{type:'fade',progress:f/($_count-1),from:draw('red'),to:draw('blue')});
        }
      });
    """);
      addTearDown(session.close);
      final plans = await session.evaluateFrames(
        List.generate(_count, (i) => i),
      );
      final dir = await Directory(_root).createTemp('run-');
      addTearDown(() => dir.delete(recursive: true));
      for (var run = 0; run < 3; run++) {
        await _compose(plans, native: true);
        await _compose(plans, native: false);
        final metal = File('${dir.path}/metal-$run.mp4');
        await _metal(metal);
        await _verify(metal);
        final baseline = File('${dir.path}/compose-$run.mp4');
        await _compose(plans, native: false, export: baseline);
        await _verify(baseline);
        final hybrid = File('${dir.path}/hybrid-$run.mp4');
        await _compose(plans, native: true, export: hybrid);
        await _verify(hybrid);
      }
    },
    skip: !Platform.isMacOS || _root.isEmpty
        ? 'Run bash integration_test/compose_texture.sh on macOS'
        : false,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
