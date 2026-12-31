// 职责: 使用 Flutter dart:ui GPU 画布与可组合 GLSL FragmentShader 执行纯正交 Layer 1 DrawList 离屏合成。
// 关联文件:
//   lib/shared/services/compose/draw_list.dart
//   lib/shared/services/compose/text_layout.dart
//   lib/shared/services/compose/svg_path_parser.dart
//   lib/shared/services/compose/frame_decoder.dart
//   lib/shared/services/compose/render_orchestrator.dart

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_gpu/gpu.dart' as gpu;
import 'package:vector_math/vector_math_64.dart' show Matrix4;

import '../../logger/app_logger.dart';
import '../../models/production/media.dart';
import '../production/ffmpeg_runner.dart';
import 'draw_list.dart';
import 'frame_decoder.dart';
import 'svg_path_parser.dart';
import 'text_layout.dart';
import 'video_encoder.dart';

part 'gpu_particles.dart';
part 'gpu_programs.dart';
part 'gpu_renderer.dart';

const _maxParticlesPerOp = 4096;

// 预览和导出共用 DrawList、Canvas 与 Flutter GPU，平台差异留在解码和编码边界。
// 先实测回读同步和编解码开销。只有持续影响吞吐或多轨实时性，才值得替换合成引擎。
class ComposeCanvasRenderer {
  ComposeCanvasRenderer({
    this.enableGpu = true,
    this.drawForeground,
    @visibleForTesting this.wrapGpuImages,
  });

  final bool enableGpu;
  final void Function(ui.Canvas canvas, int width, int height)? drawForeground;
  @visibleForTesting
  final bool? wrapGpuImages;
  _GpuRenderer? _gpu;
  int get gpuReadbacks => _gpu?.readbacks ?? 0;
  int get packedReadbacks => (_gpu?.packedReadbacks ?? 0) + _canvasPacked;
  int _canvasPacked = 0;
  int _draws = 0;
  int _previewFrames = 0;
  int _directFrames = 0;
  int get directFrames => _directFrames;
  int _nativeFrames = 0;
  int get nativeFrames => _nativeFrames;
  int _previewUs = 0;
  int _composeUs = 0;
  int _conversionUs = 0;
  int _readUs = 0;
  int get gpuParticleLayers => _gpu?.particleLayers ?? 0;
  int get gpuEffectPasses => _gpu?.effectPasses ?? 0;

  @visibleForTesting
  int get cachedGpuImageCount => _gpu?._uploadedImages.length ?? 0;

  @visibleForTesting
  int get proceduralShaderBakes => _proceduralShaderBakes;
  int _proceduralShaderBakes = 0;

  @visibleForTesting
  List<Object> get shaderUploadTextures =>
      List.unmodifiable(_gpu?.programs?._uploads ?? const []);

  @visibleForTesting
  List<(int, int)> get shaderTargetSizes => [
    for (final target in _gpu?.programs?._targets ?? const <gpu.Texture>[])
      (target.width, target.height),
  ];

  final _layers = <String, ui.Image>{};
  int _layerBytes = 0;
  int staticLayerHits = 0;

  void releaseTextures() {
    if (_previewFrames > 0) {
      _gpuLog.info(
        'previewFrames=$_previewFrames directFrames=$_directFrames composeUs=$_previewUs',
      );
      _previewFrames = _previewUs = 0;
    }
    if (_draws > 0) {
      _gpuLog.info(
        'frames=$_draws directFrames=$_directFrames nativeFrames=$_nativeFrames composeUs=$_composeUs yuvSubmitUs=$_conversionUs readbackWaitUs=$_readUs',
      );
      _draws = _composeUs = _conversionUs = _readUs = 0;
    }
    _directFrames = _nativeFrames = 0;
    for (final image in _layers.values) {
      image.dispose();
    }
    _layers.clear();
    _layerBytes = 0;
    _gpu?.releaseTextures();
  }

  void _retainLayer(String key, ui.Image image) {
    final budget =
        (Platform.isAndroid || Platform.isIOS ? 48 : 128) * 1024 * 1024;
    final bytes = image.width * image.height * 4;
    if (bytes > budget) {
      return;
    }
    while (_layerBytes + bytes > budget || _layers.length >= 32) {
      final old = _layers.remove(_layers.keys.first)!;
      _layerBytes -= old.width * old.height * 4;
      old.dispose();
    }
    _layerBytes += bytes;
    _layers[key] = image.clone();
  }

  ui.FragmentProgram? _proceduralBg;
  ui.FragmentProgram? _beamGlint;
  ui.FragmentProgram? _colorGrade;
  ui.FragmentProgram? _directionalBlur;
  ui.FragmentProgram? _radialBlur;
  ui.FragmentProgram? _displacement;
  ui.FragmentProgram? _bloomGlow;
  ui.FragmentProgram? _lumaKey;
  ui.FragmentProgram? _chromaKey;
  ui.FragmentProgram? _chromaticGlitch;
  ui.FragmentProgram? _sceneTransition;
  ui.FragmentProgram? _texture;
  ui.FragmentProgram? _flowDisplacement;
  bool _shadersLoaded = false;

  Future<void> _ensureShaders() async {
    if (_shadersLoaded) {
      return;
    }
    final programs = await Future.wait([
      ui.FragmentProgram.fromAsset('shaders/compose/ambient_bg.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/energy_slash.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/film_grade.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/motion_blur.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/radial_blur.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/displacement.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/bloom_glow.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/luma_key.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/chroma_key.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/chromatic_glitch.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/transition.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/texture.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/flow_displacement.frag'),
    ]);
    _proceduralBg = programs[0];
    _beamGlint = programs[1];
    _colorGrade = programs[2];
    _directionalBlur = programs[3];
    _radialBlur = programs[4];
    _displacement = programs[5];
    _bloomGlow = programs[6];
    _lumaKey = programs[7];
    _chromaKey = programs[8];
    _chromaticGlitch = programs[9];
    _sceneTransition = programs[10];
    _texture = programs[11];
    _flowDisplacement = programs[12];
    if (enableGpu) {
      _gpu = await _GpuRenderer.load(wrapsImages: wrapGpuImages);
    }
    _shadersLoaded = true;
  }

  /// 渲染一帧并输出原始 RGBA 字节（视频流式编码）或 PNG 字节（抽帧拼图）。
  Future<Uint8List> renderFrame(
    ComposeFramePlan plan, {
    required int width,
    required int height,
    required ComposeFrameDecoder decoder,
    double scale = 1.0,
    bool asPng = false,
  }) async {
    return _render(
      plan,
      width: width,
      height: height,
      decoder: decoder,
      scale: scale,
      asPng: asPng,
      output: (image, gpuRenderer) async {
        final data = gpuRenderer == null || asPng
            ? await image.toByteData(
                format: asPng
                    ? ui.ImageByteFormat.png
                    : ui.ImageByteFormat.rawRgba,
              )
            : await gpuRenderer.read(image);
        if (asPng &&
            gpuRenderer != null &&
            (await Future.wait(gpuRenderer._commands)).contains(false)) {
          throw const ComposeException(
            'shader_render_error',
            'GPU submission failed during frame capture.',
          );
        }
        if (data == null) {
          throw const ComposeException(
            'render_failed',
            'Failed to read frame pixels.',
          );
        }
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      },
    );
  }

  ui.FragmentProgram? _i420;

  // 在 GLES / Vulkan 可直接采样 Canvas 图像。每像素存四个独立字节，
  // 必须覆盖目标，禁止把第 4 字节当作透明度与背景混合。
  Future<ByteData?> _packCanvas(
    ui.Image image,
    Stopwatch conversion, {
    required bool nv12,
  }) async {
    conversion.start();
    final program = _i420 ??= await ui.FragmentProgram.fromAsset(
      'shaders/compose/i420.frag',
    );
    final w = image.width, h = image.height;
    final aligned = w % 8 == 0 && h % 4 == 0;
    final packedWidth = aligned ? w ~/ 4 : w ~/ 2;
    final packedHeight = aligned ? h * 3 ~/ 2 : (h * 3 + 3) ~/ 4;
    final shader = program.fragmentShader()..setImageSampler(0, image);
    shader.getUniformFloat('uNv12').set(nv12 ? 1.0 : 0.0);
    shader
        .getUniformVec4('uSize')
        .set(w.toDouble(), h.toDouble(), 1 / w, 1 / h);
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      ui.Rect.fromLTWH(0, 0, packedWidth.toDouble(), packedHeight.toDouble()),
      ui.Paint()
        ..blendMode = ui.BlendMode.src
        ..shader = shader,
    );
    final picture = recorder.endRecording();
    ui.Image? packed;
    try {
      packed = await picture.toImage(packedWidth, packedHeight);
      conversion.stop();
      final data = await packed.toByteData(format: ui.ImageByteFormat.rawRgba);
      // 高度非 4 的倍数时末行有填充，FFI 只接收紧密排列的三个平面。
      return data == null
          ? null
          : ByteData.sublistView(data, 0, w * h * 3 ~/ 2);
    } finally {
      packed?.dispose();
      picture.dispose();
      shader.dispose();
    }
  }

  /// 同一编码器按时间线顺序接收纯视频和合成帧。直出前先提交前面的
  /// 合成批次；驱动拒绝直出时把当前帧留给原路径，不跳帧也不重复提交。
  Future<void> encodeBatch(
    List<ComposeFramePlan> plans,
    MediaCancellation cancellation, {
    required int width,
    required int height,
    required double scale,
    required int end,
    required ComposeFrameDecoder decoder,
    required ComposeVideoEncoder encoder,
    void Function(int next)? onProgress,
    bool preview = false,
  }) async {
    var first = 0;
    int frameAt(int index) => index == plans.length ? end : plans[index].frame;
    Future<void> composeUntil(int stop) async {
      if (first == stop) {
        return;
      }
      await decoder.encodeBatches(
        first == 0 && stop == plans.length ? plans : plans.sublist(first, stop),
        cancellation,
        scale: scale,
        end: frameAt(stop),
        encode: (plan, repeat) async {
          await encodeFrame(
            plan,
            width: width,
            height: height,
            scale: scale,
            decoder: decoder,
            encoder: encoder,
            repeat: repeat,
          );
          onProgress?.call(plan.frame + repeat);
        },
      );
      first = stop;
    }

    if (!preview &&
        enableGpu &&
        decoder.enableTextures &&
        ui.PlatformDispatcher.instance.engineId != null &&
        encoder.supportsNativeFrames) {
      final size = _outputSize(width, height, scale);
      for (final (i, plan) in plans.indexed) {
        if (cancellation.cancelled) {
          throw const MediaException(MediaFailure.cancelled);
        }
        final request = _directRequest(plan, width, height);
        if (request == null) {
          continue;
        }
        final fill = await decoder.prepareNativeNV12(
          request.source,
          request.time,
          request.crop,
          size,
          cancellation,
        );
        if (fill == null) {
          continue;
        }
        await composeUntil(i);
        final next = frameAt(i + 1);
        if (await encoder.tryNativeFrame(next - plan.frame, fill)) {
          _draws++;
          _nativeFrames++;
          first = i + 1;
          onProgress?.call(next);
        }
      }
    }
    await composeUntil(plans.length);
  }

  static (int, int) _outputSize(int width, int height, double scale) => (
    math.max(2, ((width * scale) / 2).round() * 2),
    math.max(2, ((height * scale) / 2).round() * 2),
  );

  /// 优先在 GPU 转换成 BT.709 有限范围 I420 或 NV12，编码时仅回读一次。
  Future<void> encodeFrame(
    ComposeFramePlan plan, {
    required int width,
    required int height,
    required ComposeFrameDecoder decoder,
    required ComposeVideoEncoder encoder,
    required int repeat,
    double scale = 1,
  }) async {
    final watch = Stopwatch()..start();
    await _render<void>(
      plan,
      width: width,
      height: height,
      decoder: decoder,
      scale: scale,
      asPng: false,
      output: (image, gpu) async {
        final composeUs = watch.elapsedMicroseconds;
        // 统计调用方可观察的阶段耗时。异步 GPU 工作可能在读取像素时才完成，
        // 这里的等待含同步开销，不能据此推断 GPU 内部复制或着色器执行时长。
        final conversion = Stopwatch();
        final metalPack = gpu?.canPack(image) ?? false;
        final aligned = image.width % 8 == 0 && image.height % 4 == 0;
        final packedHeight = aligned
            ? image.height * 3 ~/ 2
            : (image.height * 3 + 3) ~/ 4;
        final canvasPack =
            !metalPack &&
            enableGpu &&
            ui.PlatformDispatcher.instance.engineId != null &&
            packedHeight <= (gpu?._context.maxRenderTargetHeight ?? 4096);
        final planar = canvasPack || metalPack;
        final nv12 = canvasPack && encoder.prefersNV12;
        final ByteData? data;
        if (canvasPack) {
          data = await _packCanvas(image, conversion, nv12: nv12);
          if (gpu != null &&
              (await Future.wait(gpu._commands)).contains(false)) {
            throw const ComposeException(
              'shader_render_error',
              'GPU submission failed during YUV conversion.',
            );
          }
          _canvasPacked++;
        } else if (gpu == null) {
          data = await image.toByteData();
        } else {
          data = await gpu.read(
            image,
            planar: planar,
            conversion: planar ? conversion : null,
          );
        }
        _draws++;
        _composeUs += composeUs;
        _conversionUs += conversion.elapsedMicroseconds;
        _readUs +=
            watch.elapsedMicroseconds -
            composeUs -
            conversion.elapsedMicroseconds;
        if (data == null) {
          throw const ComposeException(
            'render_failed',
            'Failed to read frame pixels.',
          );
        }
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        if (nv12) {
          await encoder.addNV12Frame(bytes, repeat);
        } else if (planar) {
          await encoder.addI420Frame(bytes, repeat);
        } else {
          await encoder.addFrame(bytes, repeat);
        }
      },
    );
  }

  /// 实时预览直接持有合成图像，显示结束后由调用方 dispose。
  Future<ui.Image> renderImage(
    ComposeFramePlan plan, {
    required int width,
    required int height,
    required ComposeFrameDecoder decoder,
    double scale = 1,
  }) async {
    final watch = Stopwatch()..start();
    return _render(
      plan,
      width: width,
      height: height,
      decoder: decoder,
      scale: scale,
      asPng: false,
      output: (image, renderer) async {
        if (renderer != null &&
            (await Future.wait(renderer._commands)).contains(false)) {
          throw const ComposeException(
            'shader_render_error',
            'GPU submission failed during preview.',
          );
        }
        _previewFrames++;
        _previewUs += watch.elapsedMicroseconds;
        return image.clone();
      },
    );
  }

  Future<T> _render<T>(
    ComposeFramePlan plan, {
    required int width,
    required int height,
    required ComposeFrameDecoder decoder,
    required double scale,
    required bool asPng,
    required Future<T> Function(ui.Image, _GpuRenderer?) output,
  }) async {
    await _ensureShaders();
    final (outW, outH) = _outputSize(width, height, scale);
    Future<T> draw(_GpuRenderer? gpuRenderer) => _renderFrame<T>(
      plan,
      width: width,
      height: height,
      decoder: decoder,
      output: output,
      outW: outW,
      outH: outH,
      gpuRenderer: gpuRenderer,
    );

    final renderer = _gpu;
    final custom = plan.programs.isNotEmpty;
    if ((asPng && !custom) || renderer == null || !renderer.begin(outW, outH)) {
      if (custom) {
        throw const ComposeException(
          'shader_unavailable',
          'Custom shaders require an available Flutter GPU renderer.',
        );
      }
      return draw(null);
    }
    try {
      if (custom) {
        if (!identical(renderer.programs?.definitions, plan.programs)) {
          renderer.programs = _GpuPrograms(renderer, plan.programs);
        }
        renderer.programs!.begin();
      }
      return await draw(renderer);
    } on _GpuFailure catch (error, stack) {
      if (custom) {
        throw ComposeException(
          'shader_render_error',
          'GPU submission failed: ${error.cause}',
        );
      }
      _gpuLog.error(
        'Flutter GPU failed on frame ${plan.frame}, retrying with Canvas.',
        error: error.cause,
        stackTrace: stack,
      );
      renderer.releaseTextures();
      _gpu = null;
      return draw(null);
    } finally {
      renderer.end();
    }
  }

  // 只识别脚本的整帧视频和剪辑求值器的默认变换。后者先移到片段中心，
  // 再减去锚点；两次平移必须严格抵消。任何其他图层或新指令仍交给 Canvas。
  ({String source, double time, ui.Rect? crop})? _directRequest(
    ComposeFramePlan plan,
    int width,
    int height,
  ) {
    if (drawForeground != null || plan.programs.isNotEmpty) {
      return null;
    }
    final op = switch (plan.ops) {
      [final video] || [{'op': 'clear'}, final video] => video,
      [
        {'op': 'clear'},
        {'op': 'save'},
        {'op': 'translate', 'dx': final num x, 'dy': final num y},
        {'op': 'translate', 'dx': final num ax, 'dy': final num ay},
        final video,
        {'op': 'restore'},
      ]
          when x == -ax && y == -ay =>
        video,
      _ => null,
    };
    if (op == null || op['op'] != 'drawVideo') {
      return null;
    }
    final source = op['source'], effects = op['effects'];
    bool full(Object? rect, int w, int h) =>
        rect is List &&
        rect.length == 4 &&
        rect[0] == 0 &&
        rect[1] == 0 &&
        rect[2] == w &&
        rect[3] == h;
    if (source is! String ||
        source.isEmpty ||
        (op['opacity'] ?? 1) != 1 ||
        (op['blendMode'] ?? 'srcOver') != 'srcOver' ||
        (op['radius'] ?? 0) != 0 ||
        (op['blur'] ?? 0) != 0 ||
        op['border'] != null ||
        op['colorMatrix'] != null ||
        (effects != null && (effects is! List || effects.isNotEmpty)) ||
        !full(op['dstRect'], width, height)) {
      return null;
    }
    final crop = _readRect(op['srcRect']);
    if (op['srcRect'] != null && crop == null) {
      return null;
    }
    return (source: source, time: _num(op['timeSec'], 0), crop: crop);
  }

  ui.Image? _directVideo(
    ComposeFramePlan plan,
    ComposeFrameDecoder decoder,
    int width,
    int height,
    int outW,
    int outH,
  ) {
    final request = _directRequest(plan, width, height);
    if (request == null) {
      return null;
    }
    final image = decoder.getOpaqueVideo(
      request.source,
      request.time,
      crop: request.crop,
    );
    if (image == null || image.width != outW || image.height != outH) {
      return null;
    }
    return image.clone();
  }

  Future<T> _renderFrame<T>(
    ComposeFramePlan plan, {
    required int width,
    required int height,
    required ComposeFrameDecoder decoder,
    required Future<T> Function(ui.Image, _GpuRenderer?) output,
    required int outW,
    required int outH,
    required _GpuRenderer? gpuRenderer,
  }) async {
    final direct = _directVideo(plan, decoder, width, height, outW, outH);
    if (direct != null) {
      try {
        final result = await output(direct, gpuRenderer);
        _directFrames++;
        return result;
      } finally {
        direct.dispose();
      }
    }
    final rootBounds = ui.Rect.fromLTWH(
      0,
      0,
      width.toDouble(),
      height.toDouble(),
    );

    final tempImages = <ui.Image>[];
    final rootRecorder = ui.PictureRecorder();
    final rootCanvas = ui.Canvas(
      rootRecorder,
      ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
    );
    rootCanvas.drawColor(const ui.Color(0xFF000000), ui.BlendMode.src);
    if (drawForeground != null) {
      rootCanvas.save();
    }
    final rootScaleX = outW / width, rootScaleY = outH / height;
    rootCanvas.scale(rootScaleX, rootScaleY);

    final targets = <_CanvasTarget>[
      _CanvasTarget(
        canvas: rootCanvas,
        recorder: rootRecorder,
        gpuRenderer: gpuRenderer,
      ),
    ];

    var rootClip = false;
    var opIndex = 0;
    try {
      for (; opIndex < plan.ops.length; opIndex++) {
        final op = plan.ops[opIndex];
        final target = targets.last;
        final canvas = target.canvas;
        final inputs = target.shaderInputs;
        final logicalBounds = inputs?.bounds ?? rootBounds;
        final pixelW = inputs?.width ?? outW;
        final pixelH = inputs?.height ?? outH;
        final sx = inputs?.scaleX ?? rootScaleX;
        final sy = inputs?.scaleY ?? rootScaleY;
        final kind = op['op'] as String;
        if (gpuRenderer != null &&
            targets.length == 1 &&
            !target.hasLocalTransform &&
            target.saveTransformMarks.isEmpty &&
            !rootClip) {
          if (kind == 'clipRect' || kind == 'clipRRect' || kind == 'clipPath') {
            rootClip = true;
          } else if (kind == 'drawParticles' || kind == 'drawAtlas') {
            final layer = await gpuRenderer.particles(
              plan.ops,
              opIndex,
              decoder,
              outW,
              outH,
              sx,
              sy,
            );
            if (layer != null) {
              tempImages.add(layer.image);
              canvas.drawImageRect(
                layer.image,
                ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
                logicalBounds,
                ui.Paint()..filterQuality = ui.FilterQuality.none,
              );
              opIndex = layer.end - 1;
              continue;
            }
          }
        }
        switch (kind) {
          case 'clear':
            canvas.drawColor(
              _parseColor(op['color'], 0xFF000000),
              ui.BlendMode.src,
            );
          case 'save':
            target.saveTransformMarks.add(target.hasLocalTransform);
            canvas.save();
          case 'restore':
            if (target.saveTransformMarks.isNotEmpty) {
              canvas.restore();
              target.hasLocalTransform = target.saveTransformMarks.removeLast();
            } else if (targets.length > 1) {
              await _popOffscreenLayer(
                targets,
                outW: pixelW,
                outH: pixelH,
                tempImages: tempImages,
              );
            }
          case 'translate':
            canvas.translate(_num(op['dx'], 0), _num(op['dy'], 0));
            target.hasLocalTransform = true;
          case 'rotate':
            final angle = _num(op['angle'], 0);
            final hasPivot = op['cx'] is num || op['cy'] is num;
            if (hasPivot) {
              final cx = _num(op['cx'], 0);
              final cy = _num(op['cy'], 0);
              canvas.translate(cx, cy);
              canvas.rotate(angle);
              canvas.translate(-cx, -cy);
            } else {
              canvas.rotate(angle);
            }
            target.hasLocalTransform = true;
          case 'scale':
            final scaleX = _num(op['sx'], 1);
            final scaleY = _num(op['sy'], scaleX);
            final hasPivot = op['cx'] is num || op['cy'] is num;
            if (hasPivot) {
              final cx = _num(op['cx'], 0);
              final cy = _num(op['cy'], 0);
              canvas.translate(cx, cy);
              canvas.scale(scaleX, scaleY);
              canvas.translate(-cx, -cy);
            } else {
              canvas.scale(scaleX, scaleY);
            }
            target.hasLocalTransform = true;
          case 'skew':
            canvas.skew(_num(op['sx'], 0), _num(op['sy'], 0));
            target.hasLocalTransform = true;
          case 'transform':
            final rawMat = op['matrix'];
            if (rawMat is List && rawMat.length == 16) {
              final mat = Float64List(16);
              for (var i = 0; i < 16; i++) {
                mat[i] = _num(rawMat[i], i % 5 == 0 ? 1.0 : 0.0);
              }
              canvas.transform(mat);
              target.hasLocalTransform = true;
            }
          case 'clipRect':
            final rect = _readRect(op['rect']);
            if (rect != null) {
              canvas.clipRect(rect);
            }
          case 'clipRRect':
            final rrect = _readRRect(op);
            if (rrect != null) {
              canvas.clipRRect(rrect);
            }
          case 'clipPath':
            final path = parseComposePath(op['path'], fillType: op['fillType']);
            canvas.clipPath(path);
          case 'saveLayer':
            final effects = _parseEffectsList(op['effects']);
            final rect = _readRect(op['rect']);
            final opacity = _num(op['opacity'], 1).clamp(0.0, 1.0);
            final blendMode = _parseBlendMode(op['blendMode']);
            final blur = _num(op['blur'], 0);
            final colorMatrix = _parseColorMatrix(op['colorMatrix']);
            final textureKey = op['textureKey'];
            final cacheKey = textureKey is String
                ? '${logicalBounds.width}x${logicalBounds.height}/$pixelW/$pixelH/$textureKey'
                : null;
            if (cacheKey != null) {
              final cached = _layers.remove(cacheKey);
              if (cached != null) {
                _layers[cacheKey] = cached;
                staticLayerHits++;
                canvas.drawImageRect(
                  cached,
                  ui.Rect.fromLTWH(0, 0, pixelW.toDouble(), pixelH.toDouble()),
                  logicalBounds,
                  ui.Paint()..filterQuality = ui.FilterQuality.high,
                );
                opIndex += (op['groupLength'] as int) - 1;
                continue;
              }
            }
            if (effects.isNotEmpty || cacheKey != null) {
              final subRec = ui.PictureRecorder();
              final subCanvas = ui.Canvas(
                subRec,
                ui.Rect.fromLTWH(0, 0, pixelW.toDouble(), pixelH.toDouble()),
              );
              // 以父画布的局部坐标录制，允许平移后的子图层围绕原点向左或向上延伸。
              // 固定离屏纹理预算，缩放接近零时也不按逆变换后的局部宽高分配像素。
              final visible = rect ?? canvas.getLocalClipBounds();
              final bounds = visible.isFinite && !visible.isEmpty
                  ? visible
                  : logicalBounds;
              subCanvas.scale(pixelW / bounds.width, pixelH / bounds.height);
              subCanvas.translate(-bounds.left, -bounds.top);
              targets.add(
                _CanvasTarget(
                  canvas: subCanvas,
                  recorder: subRec,
                  isOffscreenLayer: true,
                  shaderInputs: inputs,
                  cacheKey: cacheKey,
                  offscreenRect: bounds,
                  offscreenEffects: effects,
                  offscreenOpacity: opacity,
                  offscreenBlendMode: blendMode,
                  offscreenBlur: blur,
                  offscreenColorMatrix: colorMatrix,
                ),
              );
            } else {
              final paint = ui.Paint()..blendMode = blendMode;
              if (opacity < 1.0) {
                paint.color = ui.Color.fromARGB(
                  (opacity * 255).round(),
                  255,
                  255,
                  255,
                );
              }
              if (blur > 0.05) {
                paint.imageFilter = ui.ImageFilter.blur(
                  sigmaX: blur,
                  sigmaY: blur,
                );
              }
              if (colorMatrix != null) {
                paint.colorFilter = ui.ColorFilter.matrix(colorMatrix);
              }
              target.saveTransformMarks.add(target.hasLocalTransform);
              canvas.saveLayer(rect, paint);
            }
          case 'drawRect':
            _drawRect(canvas, op);
          case 'drawRRect':
            _drawRRect(canvas, op);
          case 'drawOval':
            _drawOval(canvas, op);
          case 'drawLine':
            _drawLine(canvas, op);
          case 'drawPath':
            _drawPath(canvas, op);
          case 'drawText':
            _drawText(canvas, op);
          case 'drawVideo':
          case 'drawImage':
            await _drawMedia(
              target,
              op,
              decoder,
              sx: sx,
              sy: sy,
              isImage: kind == 'drawImage',
              tempImages: tempImages,
            );
          case 'drawMesh':
            opIndex =
                await gpuRenderer!.programs!.mesh(
                  canvas,
                  plan.ops,
                  opIndex,
                  logicalBounds.size,
                  tempImages,
                  targetWidth: pixelW,
                  targetHeight: pixelH,
                ) -
                1;
          case 'nextShaderInput':
          case 'endShaderInputs':
            // 输入是两段独立的画布。父级变换、裁剪、混合仅在合成结果上应用一次。
            final group = inputs!;
            final input = await targets.removeLast().snapshot(
              group.width,
              group.height,
            );
            tempImages.add(input);
            group.images.add(input);
            if (kind == 'nextShaderInput') {
              targets.add(group.newTarget());
            } else {
              await _drawFragment(
                targets.last.canvas,
                gpuRenderer!.programs!,
                group.op,
                group.dst,
                group.width,
                group.height,
                tempImages,
                inputs: group.images,
              );
            }
          case 'drawShader':
            if (op['program'] case final int program) {
              final dst = _readRect(op['rect']) ?? logicalBounds;
              if (!dst.isEmpty) {
                final programs = gpuRenderer!.programs!;
                final (w, h) = _fragmentSize(canvas, dst, programs.context);
                if (plan.programs[program].dualInput) {
                  programs.reserveInputs(w, h);
                  targets.add(_ShaderInputs(op, dst, w, h).newTarget());
                } else {
                  await _drawFragment(
                    canvas,
                    programs,
                    op,
                    dst,
                    w,
                    h,
                    tempImages,
                  );
                }
              }
              continue;
            }
            await _drawProceduralShader(
              target,
              op,
              logicalBounds: logicalBounds,
              sx: sx,
              sy: sy,
              tempImages: tempImages,
            );
          case 'drawParticles':
            _drawParticles(canvas, op);
          case 'drawAtlas':
            _drawAtlas(canvas, op, decoder);
          case 'drawVertices':
            _drawVertices(canvas, op);
        }
      }

      // 安全回滚未配对的离屏层与 save 状态，防止泄漏。
      while (targets.length > 1) {
        final top = targets.last;
        while (top.saveTransformMarks.isNotEmpty) {
          top.canvas.restore();
          top.saveTransformMarks.removeLast();
        }
        await _popOffscreenLayer(
          targets,
          outW: outW,
          outH: outH,
          tempImages: tempImages,
        );
      }
      final root = targets.first;
      while (root.saveTransformMarks.isNotEmpty) {
        root.canvas.restore();
        root.saveTransformMarks.removeLast();
      }

      if (drawForeground != null) {
        rootCanvas.restore();
        drawForeground!(rootCanvas, outW, outH);
      }
      final picture = rootRecorder.endRecording();
      ui.Image? image;
      try {
        image = await picture.toImage(outW, outH);
        return await output(image, gpuRenderer);
      } finally {
        image?.dispose();
        picture.dispose();
      }
    } on ComposeException catch (error) {
      if (opIndex >= plan.ops.length) {
        rethrow;
      }
      final kind = plan.ops[opIndex]['op'];
      throw ComposeException(
        error.code,
        'Frame ${plan.frame} op[$opIndex] $kind: ${error.message}',
        details: {
          'frame': plan.frame,
          'op_index': opIndex,
          'op': kind,
          ...?error.details,
        },
      );
    } finally {
      for (final target in targets) {
        if (target.recorder.isRecording) {
          target.recorder.endRecording().dispose();
        }
      }
      for (final img in tempImages) {
        img.dispose();
      }
    }
  }

  // 当前画布矩阵已包含预览、时间线及父图层缩放。按两条局部轴取样，
  // 避免旋转后用外接矩形放大纹理，或在嵌套输入上重复乘缩放。
  static (int, int) _fragmentSize(
    ui.Canvas canvas,
    ui.Rect dst,
    gpu.GpuContext context,
  ) {
    final m = canvas.getTransform();
    final double w, h;
    if (m[3] == 0 && m[7] == 0) {
      w = dst.width * math.sqrt(m[0] * m[0] + m[1] * m[1]) / m[15].abs();
      h = dst.height * math.sqrt(m[4] * m[4] + m[5] * m[5]) / m[15].abs();
    } else {
      // 透视投影的对边不等长，取较长一边，保留近处细节。
      ui.Offset project(double x, double y) =>
          ui.Offset(m[0] * x + m[4] * y + m[12], m[1] * x + m[5] * y + m[13]) /
          (m[3] * x + m[7] * y + m[15]);
      final a = project(dst.left, dst.top), b = project(dst.right, dst.top);
      final c = project(dst.left, dst.bottom),
          d = project(dst.right, dst.bottom);
      w = math.max((b - a).distance, (d - c).distance);
      h = math.max((c - a).distance, (d - b).distance);
    }
    if (!w.isFinite || !h.isFinite) {
      throw const ComposeException(
        'invalid_script',
        'Invalid projected shader dimensions.',
      );
    }
    // 超宽时间线只限制中间纹理，保持画幅比例和 GLSL 逻辑尺寸。
    final widthLimit = math.min(
      composeMaxDimension,
      context.maxRenderTargetWidth,
    );
    final heightLimit = math.min(
      composeMaxDimension,
      context.maxRenderTargetHeight,
    );
    final factor = math.max(1.0, math.max(w / widthLimit, h / heightLimit));
    return (
      math.max(1, (w / factor).round()),
      math.max(1, (h / factor).round()),
    );
  }

  Future<void> _drawFragment(
    ui.Canvas canvas,
    _GpuPrograms programs,
    Map<String, dynamic> op,
    ui.Rect dst,
    int width,
    int height,
    List<ui.Image> tempImages, {
    List<ui.Image>? inputs,
  }) async {
    final image = await programs.texture(
      op,
      width,
      height,
      dst.size,
      inputs: inputs,
    );
    tempImages.add(image);
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      dst,
      ui.Paint()
        ..blendMode = _parseBlendMode(op['blendMode'])
        ..filterQuality = ui.FilterQuality.low,
    );
  }

  Future<void> _popOffscreenLayer(
    List<_CanvasTarget> targets, {
    required int outW,
    required int outH,
    required List<ui.Image> tempImages,
  }) async {
    final popped = targets.removeLast();
    final layerImg = await popped.snapshot(outW, outH);
    tempImages.add(layerImg);
    if (popped.cacheKey case final key?) {
      if (!_layers.containsKey(key)) {
        _retainLayer(key, layerImg);
      }
    }
    final parent = targets.last;
    final dst = popped.offscreenRect!;
    await _drawImageWithEffects(
      parent,
      layerImg,
      ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
      dst,
      sx: outW / dst.width,
      sy: outH / dst.height,
      opacity: popped.offscreenOpacity,
      blendMode: popped.offscreenBlendMode,
      blur: popped.offscreenBlur,
      colorMatrix: popped.offscreenColorMatrix,
      effects: popped.offscreenEffects,
      tempImages: tempImages,
    );
  }

  Future<void> _drawProceduralShader(
    _CanvasTarget target,
    Map<String, dynamic> op, {
    required ui.Rect logicalBounds,
    required double sx,
    required double sy,
    required List<ui.Image> tempImages,
  }) async {
    final shaderName = op['shader'] as String? ?? '';
    final opacity = _num(op['opacity'], 1).clamp(0.0, 1.0);
    if (opacity <= 0.0005) {
      return;
    }
    final blendMode = _parseBlendMode(op['blendMode']);
    final params = op['params'] as Map? ?? const {};
    final dst = _readRect(op['rect']) ?? logicalBounds;

    final mode = switch (shaderName) {
      'noise' => 0.0,
      'fbm' => 1.0,
      'voronoi' => 2.0,
      _ => null,
    };
    if (mode != null) {
      if (dst.isEmpty) {
        return;
      }
      final shader = _texture!.fragmentShader();
      try {
        final colors = params['colors'] as List?;
        _setFieldUniforms(shader, params);
        shader
            .getUniformVec4('uDstRect')
            .set(dst.left, dst.top, dst.width, dst.height);
        shader.getUniformFloat('uMode').set(mode);
        shader.getUniformFloat('uOpacity').set(opacity);
        _setTextureColor(shader, 'uLow', _parseColor(colors?[0], 0xFF000000));
        _setTextureColor(shader, 'uHigh', _parseColor(colors?[1], 0xFFFFFFFF));
        target.canvas.drawRect(
          dst,
          ui.Paint()
            ..shader = shader
            ..blendMode = blendMode,
        );
      } finally {
        shader.dispose();
      }
      return;
    }

    final canDirectDraw =
        dst == logicalBounds && !target.hasLocalTransform && opacity >= 0.999;

    if (canDirectDraw) {
      _paintProceduralShader(
        target.canvas,
        shaderName,
        params,
        drawRect: logicalBounds,
        blendMode: blendMode,
      );
      return;
    }

    final tw = math.max(2, (dst.width * sx).round());
    final th = math.max(2, (dst.height * sy).round());
    _proceduralShaderBakes++;
    final baked = await _bakeShaderPass(tw, th, (c, rect) {
      _paintProceduralShader(
        c,
        shaderName,
        params,
        drawRect: rect,
        blendMode: ui.BlendMode.src,
      );
    });
    tempImages.add(baked);
    final paint = ui.Paint()
      ..filterQuality = ui.FilterQuality.high
      ..blendMode = blendMode;
    if (opacity < 1.0) {
      paint.color = ui.Color.fromARGB((opacity * 255).round(), 255, 255, 255);
    }
    target.canvas.drawImageRect(
      baked,
      ui.Rect.fromLTWH(0, 0, tw.toDouble(), th.toDouble()),
      dst,
      paint,
    );
  }

  static void _setFieldUniforms(ui.FragmentShader shader, Map params) {
    shader.getUniformFloat('uScale').set(_num(params['scale'], 6));
    shader.getUniformFloat('uTime').set(_num(params['time'], 0));
    shader.getUniformFloat('uSeed').set(_num(params['seed'], 0));
  }

  static void _setTextureColor(
    ui.FragmentShader shader,
    String name,
    ui.Color c,
  ) {
    shader.getUniformVec4(name).set(c.r * c.a, c.g * c.a, c.b * c.a, c.a);
  }

  void _paintProceduralShader(
    ui.Canvas canvas,
    String shaderName,
    Map params, {
    required ui.Rect drawRect,
    required ui.BlendMode blendMode,
  }) {
    if (shaderName == 'proceduralBg') {
      final shader = _proceduralBg!.fragmentShader();
      try {
        final base = _parseColorRgb(params['base'], const [
          8 / 255,
          9 / 255,
          12 / 255,
        ]);
        final rawGlows = params['glows'] is List
            ? (params['glows'] as List)
            : const [];
        List<double> glowParams(int index, List<double> fallback) {
          if (index >= rawGlows.length || rawGlows[index] is! Map) {
            return params.containsKey('glows') ? const [0, 0, 0, 0] : fallback;
          }
          final g = rawGlows[index] as Map;
          return [
            _num(g['x'], fallback[0]),
            _num(g['y'], fallback[1]),
            _num(g['falloff'], fallback[2]),
            _num(g['strength'], fallback[3]),
          ];
        }

        List<double> glowColor(int index, List<double> fallback) {
          if (index >= rawGlows.length || rawGlows[index] is! Map) {
            return fallback;
          }
          final g = rawGlows[index] as Map;
          return _parseColorRgb(g['color'], fallback);
        }

        final g1 = glowParams(0, const [0.50, 0.89, 3.0, 1.0]);
        final c1 = glowColor(0, const [9 / 255, 13 / 255, 20 / 255]);
        final g2 = glowParams(1, const [0.08, 0.64, 6.0, 1.0]);
        final c2 = glowColor(1, const [4 / 255, 9 / 255, 17 / 255]);
        final g3 = glowParams(2, const [0.90, 1.20, 7.0, 1.0]);
        final c3 = glowColor(2, const [4 / 255, 7 / 255, 11 / 255]);

        shader.getUniformVec2('uSize').set(drawRect.width, drawRect.height);
        shader.getUniformVec3('uBaseColor').set(base[0], base[1], base[2]);
        shader.getUniformVec4('uGlow1').set(g1[0], g1[1], g1[2], g1[3]);
        shader.getUniformVec3('uGlow1Color').set(c1[0], c1[1], c1[2]);
        shader.getUniformVec4('uGlow2').set(g2[0], g2[1], g2[2], g2[3]);
        shader.getUniformVec3('uGlow2Color').set(c2[0], c2[1], c2[2]);
        shader.getUniformVec4('uGlow3').set(g3[0], g3[1], g3[2], g3[3]);
        shader.getUniformVec3('uGlow3Color').set(c3[0], c3[1], c3[2]);
        shader.getUniformFloat('uGrain').set(_num(params['grain'], 0.004));
        shader.getUniformFloat('uSeed').set(_num(params['seed'], 3.0));
        canvas.drawRect(
          drawRect,
          ui.Paint()
            ..shader = shader
            ..blendMode = blendMode,
        );
      } finally {
        shader.dispose();
      }
      return;
    }

    if (shaderName == 'beamGlint') {
      final strength = _num(params['strength'], 1.0);
      final cut = _num(params['cut'], 0.0);
      if (strength <= 0.001 && cut <= 0.001) {
        return;
      }
      final haloColor = _parseColorRgb(params['haloColor'], const [
        65 / 255,
        151 / 255,
        255 / 255,
      ]);
      final coreColor = _parseColorRgb(params['coreColor'], const [
        250 / 255,
        245 / 255,
        234 / 255,
      ]);
      final flashColor = _parseColorRgb(params['flashColor'], const [
        213 / 255,
        227 / 255,
        245 / 255,
      ]);
      final shader = _beamGlint!.fragmentShader();
      try {
        shader.getUniformVec2('uSize').set(drawRect.width, drawRect.height);
        shader.getUniformFloat('uGlintX').set(_num(params['glintX'], 0.5));
        shader.getUniformFloat('uSlope').set(_num(params['slope'], 0.244));
        shader.getUniformFloat('uCenterY').set(_num(params['centerY'], 0.492));
        shader.getUniformFloat('uStrength').set(strength);
        shader.getUniformFloat('uCut').set(cut);
        shader
            .getUniformVec3('uHaloColor')
            .set(haloColor[0], haloColor[1], haloColor[2]);
        shader
            .getUniformVec3('uCoreColor')
            .set(coreColor[0], coreColor[1], coreColor[2]);
        shader
            .getUniformVec3('uFlashColor')
            .set(flashColor[0], flashColor[1], flashColor[2]);
        canvas.drawRect(
          drawRect,
          ui.Paint()
            ..shader = shader
            ..blendMode = blendMode,
        );
      } finally {
        shader.dispose();
      }
      return;
    }
    throw ComposeException(
      'invalid_script',
      'Unknown procedural shader "$shaderName".',
      details: {'field': 'shader'},
    );
  }

  Future<void> _drawMedia(
    _CanvasTarget target,
    Map<String, dynamic> op,
    ComposeFrameDecoder decoder, {
    required double sx,
    required double sy,
    required bool isImage,
    required List<ui.Image> tempImages,
  }) async {
    final source = op['source'];
    if (source is! String || source.isEmpty) {
      return;
    }
    final opacity = _num(op['opacity'], 1).clamp(0.0, 1.0);
    if (opacity <= 0.0005) {
      return;
    }
    final timeSec = isImage ? 0.0 : _num(op['timeSec'], 0);
    final image = decoder.getCached(source, timeSec);
    if (image == null) {
      throw ComposeException(
        'source_missing',
        'Missing decoded frame for "$source" at ${timeSec}s.',
        details: {'field': 'source', 'source': source, 'time_sec': timeSec},
      );
    }
    final dst = op.containsKey('dstRect')
        ? _readRect(op['dstRect'])
        : target.shaderInputs?.bounds;
    if (dst == null || dst.width <= 0.5 || dst.height <= 0.5) {
      return;
    }
    final crop = _readRect(op['srcRect']);
    final rawSrc = crop == null
        ? ui.Rect.fromLTWH(
            0,
            0,
            image.width.toDouble(),
            image.height.toDouble(),
          )
        : decoder.sourceRect(source, crop, image);
    final src = ui.Rect.fromLTWH(
      rawSrc.left.clamp(0.0, image.width.toDouble()),
      rawSrc.top.clamp(0.0, image.height.toDouble()),
      rawSrc.width.clamp(1.0, image.width.toDouble()),
      rawSrc.height.clamp(1.0, image.height.toDouble()),
    );
    final radius = _num(op['radius'], 0);
    final blur = _num(op['blur'], 0);
    final blendMode = _parseBlendMode(op['blendMode']);
    final colorMatrix = _parseColorMatrix(op['colorMatrix']);
    final effects = _parseEffectsList(op['effects']);

    final canvas = target.canvas;
    canvas.save();
    if (radius > 0.5) {
      canvas.clipRRect(
        ui.RRect.fromRectAndRadius(dst, ui.Radius.circular(radius)),
      );
    }

    await _drawImageWithEffects(
      target,
      image,
      src,
      dst,
      sx: sx,
      sy: sy,
      opacity: opacity,
      blendMode: blendMode,
      blur: blur,
      colorMatrix: colorMatrix,
      effects: effects,
      tempImages: tempImages,
      cacheSource: isImage,
    );

    canvas.restore();

    final border = op['border'];
    if (border is Map) {
      final bw = _num(border['width'], 1);
      if (bw > 0) {
        final borderColor = _parseColor(border['color'], 0xFFFFFFFF);
        final effAlpha = ((borderColor.a * opacity).clamp(0.0, 1.0) * 255)
            .round();
        final paint = ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = bw
          ..isAntiAlias = true
          ..color = borderColor.withAlpha(effAlpha);
        canvas.drawRRect(
          ui.RRect.fromRectAndRadius(
            dst.deflate(bw / 2),
            ui.Radius.circular(radius),
          ),
          paint,
        );
      }
    }
  }

  Future<void> _drawImageWithEffects(
    _CanvasTarget target,
    ui.Image image,
    ui.Rect src,
    ui.Rect dst, {
    required double sx,
    required double sy,
    required double opacity,
    required ui.BlendMode blendMode,
    required double blur,
    required List<double>? colorMatrix,
    required List<Map<String, dynamic>> effects,
    required List<ui.Image> tempImages,
    bool cacheSource = false,
  }) async {
    final canvas = target.canvas;
    final needsLayerForBlur = blur > 0.1;
    if (needsLayerForBlur) {
      canvas.saveLayer(
        dst.inflate(blur * 3),
        ui.Paint()
          ..imageFilter = ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
      );
    }

    if (effects.isEmpty) {
      final paint = ui.Paint()
        ..filterQuality = ui.FilterQuality.high
        ..blendMode = blendMode;
      if (opacity < 1.0) {
        paint.color = ui.Color.fromARGB((opacity * 255).round(), 255, 255, 255);
      }
      if (colorMatrix != null) {
        paint.colorFilter = ui.ColorFilter.matrix(colorMatrix);
      }
      canvas.drawImageRect(image, src, dst, paint);
    } else {
      var activeImage = image;
      var activeSrc = src;
      final tw = math.max(2, (dst.width * sx).round());
      final th = math.max(2, (dst.height * sy).round());
      final bakeAll =
          target.hasLocalTransform ||
          colorMatrix != null ||
          effects.last['type'] == 'custom';
      final lastBakeIndex = bakeAll ? effects.length : effects.length - 1;

      for (var i = 0; i < lastBakeIndex; i++) {
        final batch = await target.gpuRenderer?.effects(
          activeImage,
          activeSrc,
          tw,
          th,
          effects,
          i,
          lastBakeIndex,
        );
        if (batch != null) {
          tempImages.add(batch.image);
          activeImage = batch.image;
          activeSrc = ui.Rect.fromLTWH(0, 0, tw.toDouble(), th.toDouble());
          i = batch.end - 1;
          continue;
        }
        final effect = effects[i];
        if (effect['type'] == 'custom') {
          final image = await _gpu!.programs!.texture(
            effect,
            tw,
            th,
            dst.size,
            source: activeImage,
            crop: activeSrc,
            cacheSource: cacheSource && i == 0,
          );
          tempImages.add(image);
          activeImage = image;
          activeSrc = ui.Rect.fromLTWH(0, 0, tw.toDouble(), th.toDouble());
          continue;
        }
        final baked = await _bakeShaderPass(tw, th, (c, rect) {
          _applyPostShader(
            c,
            activeImage,
            activeSrc,
            drawRect: rect,
            effect: effect,
            opacity: 1.0,
            blendMode: ui.BlendMode.src,
          );
        });
        tempImages.add(baked);
        activeImage = baked;
        activeSrc = ui.Rect.fromLTWH(0, 0, tw.toDouble(), th.toDouble());
      }

      if (bakeAll) {
        final paint = ui.Paint()
          ..filterQuality = ui.FilterQuality.high
          ..blendMode = blendMode;
        if (opacity < 1.0) {
          paint.color = ui.Color.fromARGB(
            (opacity * 255).round(),
            255,
            255,
            255,
          );
        }
        if (colorMatrix != null) {
          paint.colorFilter = ui.ColorFilter.matrix(colorMatrix);
        }
        canvas.drawImageRect(activeImage, activeSrc, dst, paint);
      } else {
        _applyPostShader(
          canvas,
          activeImage,
          activeSrc,
          drawRect: dst,
          effect: effects.last,
          opacity: opacity,
          blendMode: blendMode,
        );
      }
    }

    if (needsLayerForBlur) {
      canvas.restore();
    }
  }

  Future<ui.Image> _bakeShaderPass(
    int w,
    int h,
    void Function(ui.Canvas canvas, ui.Rect rect) paintFn,
  ) async {
    final rec = ui.PictureRecorder();
    final rect = ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
    final c = ui.Canvas(rec, rect);
    ui.Picture? pic;
    try {
      paintFn(c, rect);
      pic = rec.endRecording();
      return await pic.toImage(w, h);
    } finally {
      (pic ?? rec.endRecording()).dispose();
    }
  }

  void _applyPostShader(
    ui.Canvas canvas,
    ui.Image image,
    ui.Rect src, {
    required ui.Rect drawRect,
    required Map<String, dynamic> effect,
    required double opacity,
    required ui.BlendMode blendMode,
  }) {
    final type = effect['type'] as String? ?? '';
    switch (type) {
      case 'sceneTransition':
        final shader = _sceneTransition!.fragmentShader();
        try {
          _setCommonRectUniforms(shader, image, src, drawRect);
          final center = _parseVec2(effect['center'], const [0.5, 0.5]);
          final direction = _parseVec2(effect['direction'], const [-1, 0]);
          shader.getUniformVec2('uCenter').set(center[0], center[1]);
          shader.getUniformVec2('uDirection').set(direction[0], direction[1]);
          shader
              .getUniformFloat('uMode')
              .set((effect['mode'] as int).toDouble());
          shader.getUniformFloat('uProgress').set(_num(effect['progress'], 0));
          shader
              .getUniformFloat('uIncoming')
              .set(effect['incoming'] == true ? 1 : 0);
          shader.getUniformFloat('uOpacity').set(opacity);
          shader.setImageSampler(0, image);
          canvas.drawRect(
            drawRect,
            ui.Paint()
              ..shader = shader
              ..blendMode = blendMode,
          );
        } finally {
          shader.dispose();
        }
      case 'colorGrade':
        _drawColorGradeShader(
          canvas,
          image,
          src,
          drawRect,
          effect,
          opacity: opacity,
          blendMode: blendMode,
        );
      case 'directionalBlur':
        _drawDirectionalBlurShader(
          canvas,
          image,
          src,
          drawRect,
          effect,
          opacity: opacity,
          blendMode: blendMode,
        );
      case 'radialBlur':
        _drawRadialBlurShader(
          canvas,
          image,
          src,
          drawRect,
          effect,
          opacity: opacity,
          blendMode: blendMode,
        );
      case 'flowDisplacement':
        final shader = _flowDisplacement!.fragmentShader();
        try {
          _setCommonRectUniforms(shader, image, src, drawRect);
          _setFieldUniforms(shader, effect);
          shader
              .getUniformFloat('uStrength')
              .set(_num(effect['strength'], 0.04));
          shader.getUniformFloat('uOpacity').set(opacity);
          shader.setImageSampler(0, image);
          canvas.drawRect(
            drawRect,
            ui.Paint()
              ..shader = shader
              ..blendMode = blendMode,
          );
        } finally {
          shader.dispose();
        }
      case 'displacement':
        _drawDisplacementShader(
          canvas,
          image,
          src,
          drawRect,
          effect,
          opacity: opacity,
          blendMode: blendMode,
        );
      case 'bloomGlow':
        _drawBloomGlowShader(
          canvas,
          image,
          src,
          drawRect,
          effect,
          opacity: opacity,
          blendMode: blendMode,
        );
      case 'lumaKey':
        _drawLumaKeyShader(
          canvas,
          image,
          src,
          drawRect,
          effect,
          opacity: opacity,
          blendMode: blendMode,
        );
      case 'chromaKey':
        _drawChromaKeyShader(
          canvas,
          image,
          src,
          drawRect,
          effect,
          opacity: opacity,
          blendMode: blendMode,
        );
      case 'chromaticGlitch':
        _drawChromaticShader(
          canvas,
          image,
          src,
          drawRect,
          effect,
          opacity: opacity,
          blendMode: blendMode,
        );
      default:
        throw ComposeException(
          'invalid_script',
          'Unknown effect type "$type".',
          details: {'field': 'effects.type'},
        );
    }
  }

  void _setCommonRectUniforms(
    ui.FragmentShader shader,
    ui.Image image,
    ui.Rect src,
    ui.Rect drawRect,
  ) {
    // FlutterFragCoord 使用画布局部坐标。源纹理按像素归一化，目标矩形随画布变换。
    shader
        .getUniformVec4('uDstRect')
        .set(drawRect.left, drawRect.top, drawRect.width, drawRect.height);
    shader
        .getUniformVec4('uSrcRect')
        .set(
          src.left / image.width,
          src.top / image.height,
          src.width / image.width,
          src.height / image.height,
        );
  }

  // 两种渲染后端共用参数解析，保持颜色与默认值一致。
  static ({
    double sCurve,
    double sharpen,
    double brightness,
    double contrast,
    double vignette,
  })
  _gradeParams(Map<String, dynamic> effect) => (
    sCurve: _num(effect['sCurve'], 6 / 255),
    sharpen: _num(effect['sharpen'], 0.14),
    brightness: _num(effect['brightness'], 0),
    contrast: _num(effect['contrast'], 1),
    vignette: _num(effect['vignette'], 0),
  );

  static ({
    double amount,
    double mix,
    double angle,
    double flashAlpha,
    double flashBeta,
    double streakStrength,
    double streakOffset,
    List<double> streakColor,
  })
  _motionParams(Map<String, dynamic> effect) => (
    amount: _num(effect['amount'], 0),
    mix: _num(effect['mix'], 0),
    angle: _num(effect['angle'], 0),
    flashAlpha: _num(effect['flashAlpha'], 1),
    flashBeta: _num(effect['flashBeta'], 0),
    streakStrength: _num(effect['streakStrength'], 0),
    streakOffset: _num(effect['streakOffset'], 0),
    streakColor: _parseColorRgb(effect['streakColor'], const [
      106 / 255,
      128 / 255,
      147 / 255,
    ]),
  );

  static ({List<double> center, double strength, double spin, double flash})
  _radialParams(Map<String, dynamic> effect) => (
    center: _parseVec2(effect['center'], const [0.5, 0.5]),
    strength: _num(effect['strength'], 0.12),
    spin: effect['mode'] == 'spin' ? 1.0 : 0.0,
    flash: _num(effect['flash'], 0),
  );

  void _drawColorGradeShader(
    ui.Canvas canvas,
    ui.Image image,
    ui.Rect src,
    ui.Rect drawRect,
    Map<String, dynamic> grade, {
    required double opacity,
    required ui.BlendMode blendMode,
  }) {
    final shader = _colorGrade!.fragmentShader();
    try {
      _setCommonRectUniforms(shader, image, src, drawRect);
      shader
          .getUniformVec2('uTexSize')
          .set(image.width.toDouble(), image.height.toDouble());
      final values = _gradeParams(grade);
      shader.getUniformFloat('uSCurve').set(values.sCurve);
      shader.getUniformFloat('uSharpen').set(values.sharpen);
      shader.getUniformFloat('uBrightness').set(values.brightness);
      shader.getUniformFloat('uContrast').set(values.contrast);
      shader.getUniformFloat('uVignette').set(values.vignette);
      shader.getUniformFloat('uOpacity').set(opacity);
      shader.setImageSampler(0, image);
      canvas.drawRect(
        drawRect,
        ui.Paint()
          ..shader = shader
          ..blendMode = blendMode,
      );
    } finally {
      shader.dispose();
    }
  }

  void _drawDirectionalBlurShader(
    ui.Canvas canvas,
    ui.Image image,
    ui.Rect src,
    ui.Rect drawRect,
    Map<String, dynamic> mb, {
    required double opacity,
    required ui.BlendMode blendMode,
  }) {
    final shader = _directionalBlur!.fragmentShader();
    try {
      final values = _motionParams(mb);
      final streakCol = values.streakColor;
      _setCommonRectUniforms(shader, image, src, drawRect);
      shader.getUniformFloat('uBlurAmount').set(values.amount);
      shader.getUniformFloat('uBlurMix').set(values.mix);
      shader.getUniformFloat('uAngle').set(values.angle);
      shader.getUniformFloat('uFlashAlpha').set(values.flashAlpha);
      shader.getUniformFloat('uFlashBeta').set(values.flashBeta);
      shader.getUniformFloat('uStreakStrength').set(values.streakStrength);
      shader.getUniformFloat('uStreakOffset').set(values.streakOffset);
      shader
          .getUniformVec3('uStreakColor')
          .set(streakCol[0], streakCol[1], streakCol[2]);
      shader.getUniformFloat('uOpacity').set(opacity);
      shader.setImageSampler(0, image);
      canvas.drawRect(
        drawRect,
        ui.Paint()
          ..shader = shader
          ..blendMode = blendMode,
      );
    } finally {
      shader.dispose();
    }
  }

  void _drawRadialBlurShader(
    ui.Canvas canvas,
    ui.Image image,
    ui.Rect src,
    ui.Rect drawRect,
    Map<String, dynamic> rb, {
    required double opacity,
    required ui.BlendMode blendMode,
  }) {
    final shader = _radialBlur!.fragmentShader();
    try {
      final values = _radialParams(rb);
      _setCommonRectUniforms(shader, image, src, drawRect);
      shader.getUniformVec2('uCenter').set(values.center[0], values.center[1]);
      shader.getUniformFloat('uStrength').set(values.strength);
      shader.getUniformFloat('uSpin').set(values.spin);
      shader.getUniformFloat('uFlash').set(values.flash);
      shader.getUniformFloat('uOpacity').set(opacity);
      shader.setImageSampler(0, image);
      canvas.drawRect(
        drawRect,
        ui.Paint()
          ..shader = shader
          ..blendMode = blendMode,
      );
    } finally {
      shader.dispose();
    }
  }

  void _drawDisplacementShader(
    ui.Canvas canvas,
    ui.Image image,
    ui.Rect src,
    ui.Rect drawRect,
    Map<String, dynamic> dp, {
    required double opacity,
    required ui.BlendMode blendMode,
  }) {
    final shader = _displacement!.fragmentShader();
    try {
      final center = _parseVec2(dp['center'], const [0.5, 0.5]);
      final isWave = dp['mode'] == 'wave';
      _setCommonRectUniforms(shader, image, src, drawRect);
      shader.getUniformVec2('uCenter').set(center[0], center[1]);
      shader.getUniformFloat('uMode').set(isWave ? 1.0 : 0.0);
      shader.getUniformFloat('uRadius').set(_num(dp['radius'], 0.25));
      shader
          .getUniformFloat('uWidth')
          .set(_num(dp['width'], isWave ? 16.0 : 0.08));
      shader.getUniformFloat('uStrength').set(_num(dp['strength'], 0.04));
      shader.getUniformFloat('uPhase').set(_num(dp['phase'], 0.0));
      shader.getUniformFloat('uOpacity').set(opacity);
      shader.setImageSampler(0, image);
      canvas.drawRect(
        drawRect,
        ui.Paint()
          ..shader = shader
          ..blendMode = blendMode,
      );
    } finally {
      shader.dispose();
    }
  }

  void _drawBloomGlowShader(
    ui.Canvas canvas,
    ui.Image image,
    ui.Rect src,
    ui.Rect drawRect,
    Map<String, dynamic> bg, {
    required double opacity,
    required ui.BlendMode blendMode,
  }) {
    final shader = _bloomGlow!.fragmentShader();
    try {
      _setCommonRectUniforms(shader, image, src, drawRect);
      shader.getUniformFloat('uThreshold').set(_num(bg['threshold'], 0.6));
      shader.getUniformFloat('uIntensity').set(_num(bg['intensity'], 0.85));
      shader.getUniformFloat('uRadius').set(_num(bg['radius'], 0.015));
      shader.getUniformFloat('uOpacity').set(opacity);
      shader.setImageSampler(0, image);
      canvas.drawRect(
        drawRect,
        ui.Paint()
          ..shader = shader
          ..blendMode = blendMode,
      );
    } finally {
      shader.dispose();
    }
  }

  void _drawLumaKeyShader(
    ui.Canvas canvas,
    ui.Image image,
    ui.Rect src,
    ui.Rect drawRect,
    Map<String, dynamic> lk, {
    required double opacity,
    required ui.BlendMode blendMode,
  }) {
    final shader = _lumaKey!.fragmentShader();
    try {
      final lift = _parseVec3(lk['lift'], const [0.0, 0.0, 0.0]);
      final mode = lk['mode'] == 'luma' ? 1.0 : 0.0;
      _setCommonRectUniforms(shader, image, src, drawRect);
      shader.getUniformFloat('uGain').set(_num(lk['gain'], 20.0));
      shader.getUniformVec3('uLift').set(lift[0], lift[1], lift[2]);
      shader.getUniformFloat('uOpacity').set(opacity);
      shader.getUniformFloat('uMode').set(mode);
      shader.setImageSampler(0, image);
      canvas.drawRect(
        drawRect,
        ui.Paint()
          ..shader = shader
          ..blendMode = blendMode,
      );
    } finally {
      shader.dispose();
    }
  }

  void _drawChromaKeyShader(
    ui.Canvas canvas,
    ui.Image image,
    ui.Rect src,
    ui.Rect drawRect,
    Map<String, dynamic> ck, {
    required double opacity,
    required ui.BlendMode blendMode,
  }) {
    final shader = _chromaKey!.fragmentShader();
    try {
      final keyColor = _parseColorRgb(ck['keyColor'], const [0.0, 1.0, 0.0]);
      _setCommonRectUniforms(shader, image, src, drawRect);
      shader
          .getUniformVec3('uKeyColor')
          .set(keyColor[0], keyColor[1], keyColor[2]);
      shader.getUniformFloat('uSimilarity').set(_num(ck['similarity'], 0.25));
      shader.getUniformFloat('uSmoothness').set(_num(ck['smoothness'], 0.1));
      shader.getUniformFloat('uSpill').set(_num(ck['spill'], 0.4));
      shader.getUniformFloat('uOpacity').set(opacity);
      shader.setImageSampler(0, image);
      canvas.drawRect(
        drawRect,
        ui.Paint()
          ..shader = shader
          ..blendMode = blendMode,
      );
    } finally {
      shader.dispose();
    }
  }

  void _drawChromaticShader(
    ui.Canvas canvas,
    ui.Image image,
    ui.Rect src,
    ui.Rect drawRect,
    Map<String, dynamic> ch, {
    required double opacity,
    required ui.BlendMode blendMode,
  }) {
    final shader = _chromaticGlitch!.fragmentShader();
    try {
      _setCommonRectUniforms(shader, image, src, drawRect);
      shader.getUniformFloat('uShift').set(_num(ch['shift'], 0.008));
      shader.getUniformFloat('uGlitch').set(_num(ch['glitch'], 0.0));
      shader.getUniformFloat('uTime').set(_num(ch['time'], 0.0));
      shader.getUniformFloat('uOpacity').set(opacity);
      shader.setImageSampler(0, image);
      canvas.drawRect(
        drawRect,
        ui.Paint()
          ..shader = shader
          ..blendMode = blendMode,
      );
    } finally {
      shader.dispose();
    }
  }

  void _drawRect(ui.Canvas canvas, Map<String, dynamic> op) {
    final rect = _readRect(op['rect']);
    if (rect == null) {
      return;
    }
    final paint = _buildPaint(op, bounds: rect);
    if (paint == null) {
      return;
    }
    final shadow = _buildShadow(op);
    if (shadow != null) {
      canvas.drawRect(rect.shift(shadow.offset), shadow.paint);
    }
    canvas.drawRect(rect, paint);
  }

  void _drawRRect(ui.Canvas canvas, Map<String, dynamic> op) {
    final rrect = _readRRect(op);
    if (rrect == null) {
      return;
    }
    final paint = _buildPaint(op, bounds: rrect.outerRect);
    if (paint == null) {
      return;
    }
    final shadow = _buildShadow(op);
    if (shadow != null) {
      canvas.drawRRect(rrect.shift(shadow.offset), shadow.paint);
    }
    canvas.drawRRect(rrect, paint);
  }

  void _drawOval(ui.Canvas canvas, Map<String, dynamic> op) {
    final cx = _num(op['cx'], 0);
    final cy = _num(op['cy'], 0);
    final rx = _num(op['rx'], 0);
    final ry = _num(op['ry'], rx);
    if (rx <= 0 || ry <= 0) {
      return;
    }
    final rect = ui.Rect.fromCenter(
      center: ui.Offset(cx, cy),
      width: rx * 2,
      height: ry * 2,
    );
    final paint = _buildPaint(op, bounds: rect);
    if (paint == null) {
      return;
    }
    final shadow = _buildShadow(op);
    if (shadow != null) {
      canvas.drawOval(rect.shift(shadow.offset), shadow.paint);
    }
    canvas.drawOval(rect, paint);
  }

  void _drawLine(ui.Canvas canvas, Map<String, dynamic> op) {
    final p1 = ui.Offset(_num(op['x1'], 0), _num(op['y1'], 0));
    final p2 = ui.Offset(_num(op['x2'], 0), _num(op['y2'], 0));
    final bounds = ui.Rect.fromPoints(p1, p2);
    final paint = _buildPaint(
      op,
      defaultStroke: true,
      defaultCap: ui.StrokeCap.round,
      bounds: bounds,
    );
    if (paint == null) {
      return;
    }
    final shadow = _buildShadow(
      op,
      stroke: true,
      strokeWidth: paint.strokeWidth,
    );
    if (shadow != null) {
      canvas.drawLine(p1 + shadow.offset, p2 + shadow.offset, shadow.paint);
    }
    canvas.drawLine(p1, p2, paint);
  }

  void _drawPath(ui.Canvas canvas, Map<String, dynamic> op) {
    var path = parseComposePath(op['path'], fillType: op['fillType']);
    final trimStart = _num(op['trimStart'], 0.0);
    final trimEnd = _num(op['trimEnd'], 1.0);
    if (trimStart > 0.0001 || trimEnd < 0.9999) {
      path = trimComposePath(path, trimStart, trimEnd);
    }
    final bounds = path.getBounds();
    final paint = _buildPaint(op, bounds: bounds);
    if (paint == null) {
      return;
    }
    final shadow = _buildShadow(
      op,
      stroke: paint.style == ui.PaintingStyle.stroke,
      strokeWidth: paint.strokeWidth,
    );
    if (shadow != null) {
      canvas.drawPath(path.shift(shadow.offset), shadow.paint);
    }
    canvas.drawPath(path, paint);
  }

  void _drawAtlas(
    ui.Canvas canvas,
    Map<String, dynamic> op,
    ComposeFrameDecoder decoder,
  ) {
    final source = op['source'] as String;
    final image = decoder.getCached(source, 0);
    if (image == null) {
      throw ComposeException(
        'source_missing',
        'Missing atlas image "$source".',
        details: const {'field': 'source'},
      );
    }
    final transforms = op['transforms'] as List;
    final rawRects = op['rects'] as List;
    final opacity = _num(op['opacity'], 1).clamp(0.0, 1.0);
    if (opacity <= 0.0005 || rawRects.isEmpty) {
      return;
    }
    final rects = Float32List(rawRects.length);
    for (var i = 0; i < rawRects.length; i += 4) {
      final x = _num(rawRects[i], 0);
      final y = _num(rawRects[i + 1], 0);
      rects[i] = x;
      rects[i + 1] = y;
      rects[i + 2] = x + _num(rawRects[i + 2], 0);
      rects[i + 3] = y + _num(rawRects[i + 3], 0);
    }
    final colors = _batchColors(op['colors'], rects.length ~/ 4);
    final paint = ui.Paint()
      ..blendMode = _parseBlendMode(op['blendMode'])
      ..filterQuality = ui.FilterQuality.low
      ..color = ui.Color.fromARGB((opacity * 255).round(), 255, 255, 255);
    canvas.drawRawAtlas(
      image,
      _coordinates(transforms),
      rects,
      colors,
      colors == null ? null : ui.BlendMode.modulate,
      null,
      paint,
    );
  }

  static Int32List? _batchColors(Object? raw, int count, {double opacity = 1}) {
    if (raw == null) {
      return null;
    }
    if (raw is! List || raw.length != count) {
      throw ComposeException(
        'invalid_script',
        'Expected $count colors.',
        details: const {'field': 'colors'},
      );
    }
    if (opacity == 1 && raw is Int32List) {
      return raw;
    }
    if (opacity == 1 && raw is Uint32List) {
      return Int32List.sublistView(raw);
    }
    final colors = Int32List(count);
    for (var i = 0; i < count; i++) {
      final color = _parseColor(raw[i], 0xFFFFFFFF);
      colors[i] = color.withAlpha((color.a * opacity * 255).round()).toARGB32();
    }
    return colors;
  }

  static Float32List _coordinates(List raw) {
    if (raw is Float32List) {
      return raw;
    }
    final coordinates = Float32List(raw.length);
    for (var i = 0; i < raw.length; i++) {
      coordinates[i] = _num(raw[i], 0);
    }
    return coordinates;
  }

  void _drawParticles(ui.Canvas canvas, Map<String, dynamic> op) {
    final raw = op['items'] as Float32List;
    if (raw.isEmpty) {
      return;
    }
    final opacity = _num(op['opacity'], 1).clamp(0.0, 1.0);
    if (opacity <= 0.0005) {
      return;
    }
    final kind = op['kind'] ?? 'circle';
    final circle = kind == 'circle';
    final rect = kind == 'rect';
    final fields = circle ? 3 : 4;
    final stride = op['stride'] as int;
    final count = math.min(raw.length ~/ stride, _maxParticlesPerOp);
    final color = _parseColor(op['color'], 0xFFFFFFFF);
    final base = color.withAlpha((color.a * opacity * 255).round());
    final lineWidth = _num(op['strokeWidth'], 2);
    final paint = ui.Paint()
      ..isAntiAlias = true
      ..blendMode = _parseBlendMode(op['blendMode'])
      ..strokeCap = circle
          ? ui.StrokeCap.round
          : rect
          ? ui.StrokeCap.butt
          : _parseStrokeCap(op['strokeCap'], ui.StrokeCap.round);
    final blur = _num(op['blur'], 0);
    if (blur > 0.1) {
      paint.maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, blur);
    }

    final mode = circle ? ui.PointMode.points : ui.PointMode.lines;
    if (kind == 'line' && stride == 4 && raw.length == count * 4) {
      paint
        ..strokeWidth = lineWidth
        ..color = base;
      canvas.drawRawPoints(mode, raw, paint);
      return;
    }
    // 仅合并相邻且同色同宽的粒子，保留半透明粒子的叠加顺序。
    final points = Float32List(count * (circle ? 2 : 4));
    var used = 0;
    ui.Color? lastColor;
    var lastWidth = 0.0;
    void flush() {
      if (used > 0) {
        paint
          ..strokeWidth = lastWidth
          ..color = lastColor!;
        canvas.drawRawPoints(
          mode,
          Float32List.sublistView(points, 0, used),
          paint,
        );
        used = 0;
      }
    }

    for (var i = 0; i < count; i++) {
      final start = i * stride;
      final x = raw[start];
      final y = raw[start + 1];
      final a = raw[start + 2];
      final b = circle ? 0.0 : raw[start + 3];
      final width = circle
          ? 2 * a
          : rect
          ? b
          : lineWidth;
      if ((circle || rect) && (width <= 0 || a <= 0)) {
        continue;
      }
      final tint = stride > fields
          ? _particleColor(raw, start + fields, opacity)
          : base;
      if (tint != lastColor || width != lastWidth) {
        flush();
        lastColor = tint;
        lastWidth = width;
      }
      points[used++] = x;
      points[used++] = rect ? y + b / 2 : y;
      if (!circle) {
        points[used++] = rect ? x + a : a;
        points[used++] = rect ? y + b / 2 : b;
      }
    }
    flush();
  }

  void _drawVertices(ui.Canvas canvas, Map<String, dynamic> op) {
    final rawPos = op['positions'];
    if (rawPos is! List || rawPos.length < 6 || rawPos.length.isOdd) {
      return;
    }
    final opacity = _num(op['opacity'], 1).clamp(0.0, 1.0);
    if (opacity <= 0.0005) {
      return;
    }
    final vertexCount = rawPos.length ~/ 2;
    final positions = _coordinates(rawPos);
    ui.Rect? bounds;
    if (op['gradient'] != null) {
      var minX = positions[0];
      var minY = positions[1];
      var maxX = minX;
      var maxY = minY;
      for (var i = 2; i < positions.length; i += 2) {
        minX = math.min(minX, positions[i]);
        minY = math.min(minY, positions[i + 1]);
        maxX = math.max(maxX, positions[i]);
        maxY = math.max(maxY, positions[i + 1]);
      }
      bounds = ui.Rect.fromLTRB(minX, minY, maxX, maxY);
    }
    final colors = _batchColors(op['colors'], vertexCount, opacity: opacity);
    Uint16List? indices;
    final rawIndices = op['indices'];
    if (rawIndices is Uint16List) {
      indices = rawIndices.isEmpty ? null : rawIndices;
    } else if (rawIndices is List && rawIndices.isNotEmpty) {
      indices = Uint16List(rawIndices.length);
      for (var i = 0; i < rawIndices.length; i++) {
        indices[i] = (rawIndices[i] as num).toInt();
      }
    }
    final mode = switch (op['mode']) {
      'triangleStrip' => ui.VertexMode.triangleStrip,
      'triangleFan' => ui.VertexMode.triangleFan,
      _ => ui.VertexMode.triangles,
    };
    final vertices = ui.Vertices.raw(
      mode,
      positions,
      colors: colors,
      indices: indices,
    );
    try {
      final paint = _buildPaint(op, bounds: bounds) ?? ui.Paint();
      if (colors != null) {
        // 每个顶点已带混合后的透明度，避免画笔 alpha 再次叠乘。
        paint.color = const ui.Color(0xFFFFFFFF);
      }
      canvas.drawVertices(
        vertices,
        colors != null ? ui.BlendMode.dst : ui.BlendMode.src,
        paint,
      );
    } finally {
      vertices.dispose();
    }
  }

  void _drawText(ui.Canvas canvas, Map<String, dynamic> op) {
    final opacity = _num(op['opacity'], 1).clamp(0.0, 1.0);
    if (opacity <= 0.001) {
      return;
    }
    final spans = _extractTextSpans(op);
    if (spans.isEmpty) {
      return;
    }
    final layout = ComposeTextLayout(op);
    final baseColor = _parseColor(op['color'], 0xFFFFFFFF);
    final blendMode = _parseBlendMode(op['blendMode']);
    final blur = _num(op['blur'], 0);
    final colorMatrix = _parseColorMatrix(op['colorMatrix']);

    ui.Paragraph buildParagraph({
      ui.Paint? overridePaint,
      required bool applyBackgrounds,
    }) => layout.buildParagraph(
      spans,
      baseColor: baseColor,
      opacity: opacity,
      overridePaint: overridePaint,
      applyBackgrounds: applyBackgrounds,
    );

    final probe = buildParagraph(applyBackgrounds: true);
    try {
      final measuredW = layout.widthOf(probe);
      final measuredH = probe.height;
      final anchorX = _num(op['anchorX'], 0);
      final anchorY = _num(op['anchorY'], 0);
      final originX = _num(op['x'], 0) - measuredW * anchorX;
      final originY = _num(op['y'], 0) - measuredH * anchorY;
      final localTextBounds = ui.Rect.fromLTWH(0, 0, measuredW, measuredH);

      final needsCustomFillPaint =
          op['gradient'] is Map ||
          blendMode != ui.BlendMode.srcOver ||
          blur > 0.1 ||
          colorMatrix != null;

      // 1. 可选文字投影
      final shadow = _buildShadow(op);
      if (shadow != null) {
        final shadowPara = buildParagraph(
          overridePaint: shadow.paint,
          applyBackgrounds: false,
        );
        canvas.drawParagraph(
          shadowPara,
          ui.Offset(originX + shadow.offset.dx, originY + shadow.offset.dy),
        );
        shadowPara.dispose();
      }

      // 2. 可选描边（支持纯色或渐变）
      final strokeWidth = _num(op['strokeWidth'], 0);
      if (strokeWidth > 0) {
        final strokeColor = _parseColor(
          op['strokeColor'],
          baseColor.toARGB32(),
        );
        final strokePaint = ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = strokeWidth * 2
          ..strokeJoin = _parseStrokeJoin(op['strokeJoin'], ui.StrokeJoin.round)
          ..strokeCap = _parseStrokeCap(op['strokeCap'], ui.StrokeCap.round)
          ..isAntiAlias = true
          ..blendMode = blendMode
          ..color = strokeColor.withAlpha(
            ((strokeColor.a * opacity).clamp(0.0, 1.0) * 255).round(),
          );
        final strokeGrad = op['strokeGradient'] is Map
            ? op['strokeGradient'] as Map
            : (op['gradient'] is Map && op['strokeColor'] == null
                  ? op['gradient'] as Map
                  : null);
        if (strokeGrad != null) {
          final shader = _buildGradientShader(
            strokeGrad,
            opacity: opacity,
            bounds: localTextBounds,
            userSpaceOffset: ui.Offset(-originX, -originY),
          );
          if (shader != null) {
            strokePaint.shader = shader;
          }
        }
        if (blur > 0.1) {
          strokePaint.maskFilter = ui.MaskFilter.blur(
            ui.BlurStyle.normal,
            blur,
          );
        }
        if (colorMatrix != null) {
          strokePaint.colorFilter = ui.ColorFilter.matrix(colorMatrix);
        }
        final strokePara = buildParagraph(
          overridePaint: strokePaint,
          applyBackgrounds: false,
        );
        canvas.drawParagraph(strokePara, ui.Offset(originX, originY));
        strokePara.dispose();
      }

      // 3. 主填充文字
      if (!needsCustomFillPaint) {
        canvas.drawParagraph(probe, ui.Offset(originX, originY));
        return;
      }

      final fillPaint = ui.Paint()
        ..isAntiAlias = true
        ..blendMode = blendMode
        ..color = baseColor.withAlpha(
          ((baseColor.a * opacity).clamp(0.0, 1.0) * 255).round(),
        );
      if (op['gradient'] is Map) {
        final shader = _buildGradientShader(
          op['gradient'] as Map,
          opacity: opacity,
          bounds: localTextBounds,
          userSpaceOffset: ui.Offset(-originX, -originY),
        );
        if (shader != null) {
          fillPaint.shader = shader;
        }
      }
      if (blur > 0.1) {
        fillPaint.maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, blur);
      }
      if (colorMatrix != null) {
        fillPaint.colorFilter = ui.ColorFilter.matrix(colorMatrix);
      }
      final fillPara = buildParagraph(
        overridePaint: fillPaint,
        applyBackgrounds: true,
      );
      canvas.drawParagraph(fillPara, ui.Offset(originX, originY));
      fillPara.dispose();
    } finally {
      probe.dispose();
    }
  }

  List<ComposeTextSpan> _extractTextSpans(Map<String, dynamic> op) {
    final maxCharsRaw = op['maxChars'];
    int? remaining = maxCharsRaw is num ? maxCharsRaw.floor() : null;
    if (remaining != null && remaining <= 0) {
      return const [];
    }

    String clampRunes(String s) {
      if (remaining == null) {
        return s;
      }
      if (remaining! <= 0) {
        return '';
      }
      final runes = s.runes.toList(growable: false);
      if (runes.length <= remaining!) {
        remaining = remaining! - runes.length;
        return s;
      }
      final take = remaining!;
      remaining = 0;
      return String.fromCharCodes(runes.take(take));
    }

    final rawSpans = op['spans'];
    if (rawSpans is List && rawSpans.isNotEmpty) {
      final out = <ComposeTextSpan>[];
      for (final item in rawSpans) {
        if (item is! Map) {
          continue;
        }
        final rawText = item['text']?.toString() ?? '';
        final text = clampRunes(rawText);
        if (text.isEmpty) {
          continue;
        }
        out.add(
          ComposeTextSpan(
            text: text,
            color: item['color'] != null
                ? _parseColor(item['color'], 0xFFFFFFFF)
                : null,
            backgroundColor: item['backgroundColor'] != null
                ? _parseColor(item['backgroundColor'], 0x00000000)
                : null,
            fontSize: item['fontSize'] is num
                ? (item['fontSize'] as num).toDouble()
                : null,
            weight: item['weight'] != null
                ? ComposeTextLayout.parseFontWeight(item['weight'])
                : null,
            fontFamily: item['fontFamily'] is String
                ? ComposeTextLayout.resolveFontFamily(
                    item['fontFamily'] as String,
                  )
                : null,
            italic: item['italic'] is bool ? item['italic'] as bool : null,
            letterSpacing: item['letterSpacing'] is num
                ? (item['letterSpacing'] as num).toDouble()
                : null,
          ),
        );
        if (remaining != null && remaining! <= 0) {
          break;
        }
      }
      return out;
    }

    final rawText = op['text'] as String? ?? '';
    final text = clampRunes(rawText);
    if (text.isEmpty) {
      return const [];
    }
    return [ComposeTextSpan(text: text)];
  }

  ui.Paint? _buildPaint(
    Map<String, dynamic> op, {
    bool defaultStroke = false,
    ui.StrokeCap defaultCap = ui.StrokeCap.butt,
    ui.Rect? bounds,
  }) {
    final opacity = _num(op['opacity'], 1).clamp(0.0, 1.0);
    if (opacity <= 0.0005) {
      return null;
    }
    final isStroke =
        op['style'] == 'stroke' || (op['style'] == null && defaultStroke);
    final color = _parseColor(op['color'], 0xFFFFFFFF);
    final paint = ui.Paint()
      ..isAntiAlias = true
      ..style = isStroke ? ui.PaintingStyle.stroke : ui.PaintingStyle.fill
      ..blendMode = _parseBlendMode(op['blendMode'])
      ..color = color.withAlpha(
        ((color.a * opacity).clamp(0.0, 1.0) * 255).round(),
      );
    if (isStroke) {
      paint
        ..strokeWidth = _num(op['strokeWidth'], 1)
        ..strokeCap = _parseStrokeCap(op['strokeCap'], defaultCap)
        ..strokeJoin = _parseStrokeJoin(op['strokeJoin'], ui.StrokeJoin.miter);
      if (op['miterLimit'] is num) {
        paint.strokeMiterLimit = _num(op['miterLimit'], 4);
      }
    }
    if (op['gradient'] is Map) {
      final shader = _buildGradientShader(
        op['gradient'] as Map,
        opacity: opacity,
        bounds: bounds,
      );
      if (shader != null) {
        paint.shader = shader;
      }
    }
    final blur = _num(op['blur'], 0);
    if (blur > 0.1) {
      final blurStyle = switch (op['blurStyle']) {
        'solid' => ui.BlurStyle.solid,
        'outer' => ui.BlurStyle.outer,
        'inner' => ui.BlurStyle.inner,
        _ => ui.BlurStyle.normal,
      };
      paint.maskFilter = ui.MaskFilter.blur(blurStyle, blur);
    }
    final cm = _parseColorMatrix(op['colorMatrix']);
    if (cm != null) {
      paint.colorFilter = ui.ColorFilter.matrix(cm);
    }
    return paint;
  }

  _ShadowSpec? _buildShadow(
    Map<String, dynamic> op, {
    bool stroke = false,
    double strokeWidth = 1,
  }) {
    final raw = op['shadow'];
    if (raw is! Map) {
      return null;
    }
    final opacity = _num(op['opacity'], 1).clamp(0.0, 1.0);
    final col = _parseColor(raw['color'], 0x80000000);
    final effAlpha = ((col.a * opacity).clamp(0.0, 1.0) * 255).round();
    if (effAlpha <= 0) {
      return null;
    }
    final blur = _num(raw['blur'], 12);
    final paint = ui.Paint()
      ..isAntiAlias = true
      ..style = stroke ? ui.PaintingStyle.stroke : ui.PaintingStyle.fill
      ..strokeWidth = strokeWidth
      ..color = col.withAlpha(effAlpha);
    if (blur > 0.1) {
      paint.maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, blur);
    }
    return _ShadowSpec(
      offset: ui.Offset(_num(raw['dx'], 0), _num(raw['dy'], 4)),
      paint: paint,
    );
  }

  ui.Shader? _buildGradientShader(
    Map grad, {
    required double opacity,
    ui.Rect? bounds,
    ui.Offset userSpaceOffset = ui.Offset.zero,
  }) {
    final rawColors = grad['colors'];
    if (rawColors is! List || rawColors.length < 2) {
      return null;
    }
    final colors = <ui.Color>[
      for (final c in rawColors)
        (() {
          final parsed = _parseColor(c, 0xFFFFFFFF);
          return parsed.withAlpha(
            ((parsed.a * opacity).clamp(0.0, 1.0) * 255).round(),
          );
        })(),
    ];
    List<double>? stops;
    final rawStops = grad['stops'];
    if (rawStops is List && rawStops.length == colors.length) {
      stops = [for (final s in rawStops) _num(s, 0.0)];
    } else if (rawStops == null && colors.length > 2) {
      // Compose 允许省略色标位置，dart:ui 仅对双色渐变自动分布。
      stops = List.generate(colors.length, (i) => i / (colors.length - 1));
    }
    final tileMode = switch (grad['tileMode']) {
      'repeated' => ui.TileMode.repeated,
      'mirror' => ui.TileMode.mirror,
      'decal' => ui.TileMode.decal,
      _ => ui.TileMode.clamp,
    };
    final useBounds = grad['units'] == 'bounds' && bounds != null;

    ui.Offset mapPoint(double x, double y) {
      if (useBounds) {
        return ui.Offset(
          bounds.left + x * bounds.width,
          bounds.top + y * bounds.height,
        );
      }
      return ui.Offset(x + userSpaceOffset.dx, y + userSpaceOffset.dy);
    }

    final type = grad['type'] as String? ?? 'linear';
    if (type == 'radial') {
      final center = _parseVec2(grad['center'], const [0.5, 0.5]);
      final rawRadius = _num(grad['radius'], useBounds ? 0.5 : 100);
      final radius = useBounds
          ? rawRadius * math.max(bounds.width, bounds.height)
          : rawRadius;
      ui.Offset? focal;
      if (grad['focal'] is List) {
        final f = _parseVec2(grad['focal'], center);
        focal = mapPoint(f[0], f[1]);
      }
      final focalRadius = _num(grad['focalRadius'], 0);
      return ui.Gradient.radial(
        mapPoint(center[0], center[1]),
        math.max(0.001, radius),
        colors,
        stops,
        tileMode,
        null,
        focal,
        focalRadius,
      );
    }
    if (type == 'sweep') {
      final center = _parseVec2(grad['center'], const [0.5, 0.5]);
      return ui.Gradient.sweep(
        mapPoint(center[0], center[1]),
        colors,
        stops,
        tileMode,
        _num(grad['startAngle'], 0.0),
        _num(grad['endAngle'], math.pi * 2),
      );
    }
    final from = _parseVec2(grad['from'], const [0.0, 0.0]);
    final to = _parseVec2(
      grad['to'],
      useBounds ? const [1.0, 0.0] : const [100.0, 0.0],
    );
    return ui.Gradient.linear(
      mapPoint(from[0], from[1]),
      mapPoint(to[0], to[1]),
      colors,
      stops,
      tileMode,
    );
  }

  static ui.Color _particleColor(
    Float32List items,
    int offset,
    double opacity,
  ) => ui.Color.from(
    red: items[offset].clamp(0.0, 1.0),
    green: items[offset + 1].clamp(0.0, 1.0),
    blue: items[offset + 2].clamp(0.0, 1.0),
    alpha: (items[offset + 3] * opacity).clamp(0.0, 1.0),
  );

  static List<Map<String, dynamic>> _parseEffectsList(Object? raw) {
    if (raw is! List || raw.isEmpty) {
      return const [];
    }
    return [
      for (final item in raw)
        if (item is Map &&
            !(item['type'] == 'flowDisplacement' && item['strength'] == 0))
          Map<String, dynamic>.from(item),
    ];
  }

  static List<double>? _parseColorMatrix(Object? raw) {
    if (raw is! List || raw.length != 20) {
      return null;
    }
    return [for (var i = 0; i < 20; i++) _num(raw[i], 0.0)];
  }

  static ui.RRect? _readRRect(Map<String, dynamic> op) {
    final rect = _readRect(op['rect']);
    if (rect == null) {
      return null;
    }
    final radii = op['radii'];
    if (radii is List && radii.length == 4) {
      return ui.RRect.fromRectAndCorners(
        rect,
        topLeft: ui.Radius.circular(_num(radii[0], 0)),
        topRight: ui.Radius.circular(_num(radii[1], 0)),
        bottomRight: ui.Radius.circular(_num(radii[2], 0)),
        bottomLeft: ui.Radius.circular(_num(radii[3], 0)),
      );
    }
    final r = _num(op['radius'], 0);
    return ui.RRect.fromRectAndRadius(rect, ui.Radius.circular(r));
  }

  static ui.StrokeCap _parseStrokeCap(Object? raw, ui.StrokeCap fallback) =>
      switch (raw) {
        'butt' => ui.StrokeCap.butt,
        'round' => ui.StrokeCap.round,
        'square' => ui.StrokeCap.square,
        _ => fallback,
      };

  static ui.StrokeJoin _parseStrokeJoin(Object? raw, ui.StrokeJoin fallback) =>
      switch (raw) {
        'miter' => ui.StrokeJoin.miter,
        'round' => ui.StrokeJoin.round,
        'bevel' => ui.StrokeJoin.bevel,
        _ => fallback,
      };

  static ui.BlendMode _parseBlendMode(Object? raw) => switch (raw) {
    'clear' => ui.BlendMode.clear,
    'src' => ui.BlendMode.src,
    'dst' => ui.BlendMode.dst,
    'srcOver' => ui.BlendMode.srcOver,
    'dstOver' => ui.BlendMode.dstOver,
    'srcIn' => ui.BlendMode.srcIn,
    'dstIn' => ui.BlendMode.dstIn,
    'srcOut' => ui.BlendMode.srcOut,
    'dstOut' => ui.BlendMode.dstOut,
    'srcATop' => ui.BlendMode.srcATop,
    'dstATop' => ui.BlendMode.dstATop,
    'xor' => ui.BlendMode.xor,
    'plus' => ui.BlendMode.plus,
    'screen' => ui.BlendMode.screen,
    'multiply' => ui.BlendMode.multiply,
    'overlay' => ui.BlendMode.overlay,
    'darken' => ui.BlendMode.darken,
    'lighten' => ui.BlendMode.lighten,
    'colorDodge' => ui.BlendMode.colorDodge,
    'colorBurn' => ui.BlendMode.colorBurn,
    'hardLight' => ui.BlendMode.hardLight,
    'softLight' => ui.BlendMode.softLight,
    'difference' => ui.BlendMode.difference,
    'exclusion' => ui.BlendMode.exclusion,
    'hue' => ui.BlendMode.hue,
    'saturation' => ui.BlendMode.saturation,
    'color' => ui.BlendMode.color,
    'luminosity' => ui.BlendMode.luminosity,
    _ => ui.BlendMode.srcOver,
  };

  static double _num(Object? value, double fallback) =>
      value is num && value.isFinite ? value.toDouble() : fallback;

  static ui.Rect? _readRect(Object? raw) {
    if (raw is List && raw.length == 4) {
      return ui.Rect.fromLTWH(
        _num(raw[0], 0),
        _num(raw[1], 0),
        _num(raw[2], 0),
        _num(raw[3], 0),
      );
    }
    return null;
  }

  static List<double> _parseVec2(Object? raw, List<double> fallback) {
    if (raw is List && raw.length >= 2) {
      return [_num(raw[0], fallback[0]), _num(raw[1], fallback[1])];
    }
    return fallback;
  }

  static List<double> _parseVec3(Object? raw, List<double> fallback) {
    if (raw is List && raw.length >= 3) {
      return [
        _num(raw[0], fallback[0]),
        _num(raw[1], fallback[1]),
        _num(raw[2], fallback[2]),
      ];
    }
    return fallback;
  }

  static List<double> _parseColorRgb(Object? raw, List<double> fallback) {
    if (raw is List && raw.length >= 3) {
      final a = _num(raw[0], fallback[0]);
      final b = _num(raw[1], fallback[1]);
      final c = _num(raw[2], fallback[2]);
      if (a > 1.0 || b > 1.0 || c > 1.0) {
        return [a / 255.0, b / 255.0, c / 255.0];
      }
      return [a, b, c];
    }
    if (raw is String) {
      final col = _parseColor(raw, 0xFF000000);
      return [col.r, col.g, col.b];
    }
    return fallback;
  }

  static ui.Color _parseColor(Object? raw, int fallbackArgb) {
    if (raw is int) {
      return ui.Color(raw);
    }
    if (raw is String) {
      final s = raw.trim();
      if (s.startsWith('#')) {
        final hex = s.substring(1);
        if (hex.length == 3) {
          final r = int.tryParse('${hex[0]}${hex[0]}', radix: 16);
          final g = int.tryParse('${hex[1]}${hex[1]}', radix: 16);
          final b = int.tryParse('${hex[2]}${hex[2]}', radix: 16);
          if (r != null && g != null && b != null) {
            return ui.Color.fromARGB(255, r, g, b);
          }
        } else if (hex.length == 6) {
          final v = int.tryParse(hex, radix: 16);
          if (v != null) {
            return ui.Color(0xFF000000 | v);
          }
        } else if (hex.length == 8) {
          final v = int.tryParse(hex, radix: 16);
          if (v != null) {
            return ui.Color(v);
          }
        }
      } else if ((s.startsWith('rgba(') || s.startsWith('rgb(')) &&
          s.endsWith(')')) {
        final withAlpha = s.startsWith('rgba(');
        final parts = s.substring(withAlpha ? 5 : 4, s.length - 1).split(',');
        if (parts.length == (withAlpha ? 4 : 3)) {
          int component(int i) {
            final channel = double.tryParse(parts[i].trim());
            if (channel == null || !channel.isFinite) {
              throw ComposeException(
                'invalid_script',
                'Color channel $i must be finite.',
                details: {'field': 'color[$i]'},
              );
            }
            return (i == 3 ? channel.clamp(0, 1) * 255 : channel.clamp(0, 255))
                .round();
          }

          return ui.Color.fromARGB(
            withAlpha ? component(3) : 255,
            component(0),
            component(1),
            component(2),
          );
        }
      }
    }
    return ui.Color(fallbackArgb);
  }
}

class _ShaderInputs {
  _ShaderInputs(this.op, this.dst, this.width, this.height);

  final Map<String, dynamic> op;
  final ui.Rect dst;
  final int width, height;
  final images = <ui.Image>[];
  late final bounds = ui.Offset.zero & dst.size;
  late final scaleX = width / dst.width, scaleY = height / dst.height;

  _CanvasTarget newTarget() {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    );
    canvas.scale(scaleX, scaleY);
    return _CanvasTarget(
      canvas: canvas,
      recorder: recorder,
      shaderInputs: this,
    );
  }
}

class _CanvasTarget {
  _CanvasTarget({
    required this.canvas,
    required this.recorder,
    this.gpuRenderer,
    this.isOffscreenLayer = false,
    this.shaderInputs,
    this.cacheKey,
    this.offscreenRect,
    this.offscreenEffects = const [],
    this.offscreenOpacity = 1.0,
    this.offscreenBlendMode = ui.BlendMode.srcOver,
    this.offscreenBlur = 0.0,
    this.offscreenColorMatrix,
  });

  final ui.Canvas canvas;
  final ui.PictureRecorder recorder;
  final _GpuRenderer? gpuRenderer;
  final List<bool> saveTransformMarks = [];
  bool hasLocalTransform = false;
  final bool isOffscreenLayer;
  final _ShaderInputs? shaderInputs;
  final String? cacheKey;
  final ui.Rect? offscreenRect;
  final List<Map<String, dynamic>> offscreenEffects;
  final double offscreenOpacity;
  final ui.BlendMode offscreenBlendMode;
  final double offscreenBlur;
  final List<double>? offscreenColorMatrix;

  Future<ui.Image> snapshot(int width, int height) async {
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(width, height);
    } finally {
      picture.dispose();
    }
  }
}

class _ShadowSpec {
  const _ShadowSpec({required this.offset, required this.paint});
  final ui.Offset offset;
  final ui.Paint paint;
}
