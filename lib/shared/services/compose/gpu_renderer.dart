// 职责: 复用每次合成导出的 Flutter GPU 纹理，执行离屏特效、粒子批绘与回读校验。
// 关联文件:
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/gpu_particles.dart
//   shaders/compose/gpu_blit.frag
//   shaders/compose/gpu_grade.frag
// 遵循的 Rules:
//   .agents/rules/flutter-workarounds.md

part of 'canvas_renderer.dart';

final _gpuLog = AppLogger.forModule('ComposeGpu');

/// 只包装 GPU 资源和命令错误。脚本及 Canvas 的错误仍保留原始帧号与操作索引。
class _GpuFailure implements Exception {
  const _GpuFailure(this.cause);
  final Object cause;
}

class _GpuRenderer {
  _GpuRenderer(this._context, this._library, this._wrapsImages);

  // Flutter #195989: Texture.fromImage 在 UI 线程构造临时 AiksContext，
  // GLES 后端（Windows ANGLE / Linux OpenGL / Android GLES）永久卡死提交水位线导致逐帧泄漏，
  // Vulkan 后端每次调用触发两次 vkDeviceWaitIdle 阻塞 UI 线程。
  // 仅 Metal 使用 Texture.fromImage。其他后端用 Canvas 处理连续特效和 I420，仅自定义程序和图集需要上传。
  // 见 https://github.com/flutter/flutter/issues/195989 与 .agents/rules/flutter-workarounds.md。
  static bool shouldWrapImages({bool? isApple}) =>
      isApple ?? (Platform.isMacOS || Platform.isIOS);

  static const _maxUploadedImages = 16;

  static Future<_GpuRenderer?> load({bool? wrapsImages}) async {
    try {
      final context = gpu.gpuContext;
      final library = await gpu.ShaderLibrary.fromAsset(
        'build/shaderbundles/compose.shaderbundle',
      );
      if (library == null) {
        throw StateError('Invalid compose shader bundle.');
      }
      return _GpuRenderer(context, library, wrapsImages ?? shouldWrapImages());
    } catch (error, stack) {
      _gpuLog.error(
        'Flutter GPU unavailable, using Canvas.',
        error: error,
        stackTrace: stack,
      );
      return null;
    }
  }

  final gpu.GpuContext _context;
  final gpu.ShaderLibrary _library;
  final bool _wrapsImages;
  late final _particles = _GpuParticles(
    _context,
    _library,
    _submit,
    _resolveAtlasTexture,
  );
  late final _blit = _context.createRenderPipeline(
    _library['BlitV']!,
    _library['BlitF']!,
  );
  late final _i420 = _context.createRenderPipeline(
    _library['BlitV']!,
    _library['I420F']!,
  );
  int packedReadbacks = 0;
  bool canPack(ui.Image image) =>
      _wrapsImages &&
      image.width % 8 == 0 &&
      image.height % 4 == 0 &&
      image.height * 3 ~/ 2 <= _context.maxRenderTargetHeight;

  final _effectPipelines = <String, gpu.RenderPipeline>{};
  late final _triangle = _buffer([-1, -1, 3, -1, -1, 3]);
  final _commands = <Future<bool>>[];
  gpu.Texture? _readTarget;
  ({int width, int height, gpu.BufferView buffer})? _i420Params;
  final _effectTargets = List<gpu.Texture?>.filled(2, null);
  final _uploadedImages = LinkedHashMap<ui.Image, gpu.Texture>.identity();
  _GpuPrograms? programs;
  bool _busy = false;
  bool _usedEffects = false;
  int _layers = 0;

  int readbacks = 0;
  int particleLayers = 0;
  int effectPasses = 0;

  bool begin(int width, int height) {
    // 并发预览或渲染不可覆盖另一帧尚未回读的纹理。
    if (_busy ||
        width > _context.maxRenderTargetWidth ||
        height > _context.maxRenderTargetHeight) {
      return false;
    }
    _busy = true;
    _usedEffects = false;
    _layers = 0;
    return true;
  }

  void end() {
    programs?.end();
    _commands.clear();
    _busy = false;
  }

  void releaseTextures() {
    programs = null;
    _readTarget = null;
    _i420Params = null;
    _effectTargets.fillRange(0, _effectTargets.length, null);
    _uploadedImages.clear();
  }

  void _submit(gpu.CommandBuffer command) {
    final done = Completer<bool>();
    command.submit(completionCallback: done.complete);
    _commands.add(done.future);
  }

  gpu.BufferView _buffer(List<double> values) {
    final data = ByteData.sublistView(Float32List.fromList(values));
    return gpu.BufferView(
      _context.createDeviceBufferWithCopy(data),
      offsetInBytes: 0,
      lengthInBytes: data.lengthInBytes,
    );
  }

  gpu.Texture _target(gpu.Texture? previous, int width, int height) {
    if (previous != null &&
        previous.width == width &&
        previous.height == height) {
      return previous;
    }
    return _context.createTexture(
      gpu.StorageMode.devicePrivate,
      width,
      height,
      format: gpu.PixelFormat.r8g8b8a8UNormInt,
    );
  }

  gpu.Texture _uploadTexture(gpu.Texture? previous, int width, int height) {
    if (previous != null &&
        previous.width == width &&
        previous.height == height) {
      return previous;
    }
    return _context.createTexture(
      gpu.StorageMode.devicePrivate,
      width,
      height,
      format: gpu.PixelFormat.r8g8b8a8UNormInt,
      enableRenderTargetUsage: false,
    );
  }

  Future<ByteData> _imageRgbaBytes(ui.Image image) async {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (bytes == null ||
        bytes.lengthInBytes != image.width * image.height * 4) {
      throw StateError('Failed to read image pixels for Flutter GPU upload.');
    }
    return bytes;
  }

  Future<gpu.Texture> _uploadImage(
    ui.Image image,
    gpu.Texture? previous,
  ) async {
    final bytes = await _imageRgbaBytes(image);
    final texture = _uploadTexture(previous, image.width, image.height);
    texture.overwrite(bytes);
    return texture;
  }

  Future<gpu.Texture> _resolveAtlasTexture(ui.Image image) async {
    if (_wrapsImages) {
      return gpu.Texture.fromImage(_context, image);
    }
    final cached = _uploadedImages.remove(image);
    if (cached != null) {
      _uploadedImages[image] = cached;
      return cached;
    }
    final texture = await _uploadImage(image, null);
    _uploadedImages[image] = texture;
    while (_uploadedImages.length > _maxUploadedImages) {
      _uploadedImages.remove(_uploadedImages.keys.first);
    }
    return texture;
  }

  gpu.RenderPass _fullScreen(
    gpu.CommandBuffer command,
    gpu.Texture target,
    gpu.RenderPipeline pipeline,
  ) =>
      command.createRenderPass(
          gpu.RenderTarget.singleColor(gpu.ColorAttachment(texture: target)),
        )
        ..bindPipeline(pipeline)
        ..bindVertexBuffer(_triangle);

  Future<({ui.Image image, int end})?> particles(
    List<Map<String, dynamic>> ops,
    int start,
    ComposeFrameDecoder decoder,
    int width,
    int height,
    double sx,
    double sy,
  ) async {
    if (_layers >= 2) {
      return null;
    }
    try {
      final result = await _particles.render(
        ops,
        start,
        decoder,
        width,
        height,
        sx,
        sy,
      );
      if (result != null) {
        _layers++;
        particleLayers++;
      }
      return result;
    } on ComposeException {
      rethrow;
    } catch (error) {
      throw _GpuFailure(error);
    }
  }

  static String? _effectShader(Object? type) => switch (type) {
    'colorGrade' => 'GradeF',
    'directionalBlur' => 'MotionF',
    'radialBlur' => 'RadialF',
    _ => null,
  };

  // 对齐 shader 中的 vec4 分组。除第一道裁剪外，每层均采样上一层的完整输出。
  gpu.BufferView _uniforms(
    String name,
    Map<String, dynamic> effect,
    double w,
    double h,
    ui.Rect? src,
  ) {
    final values = <double>[
      if (src == null) ...[
        0,
        0,
        1,
        1,
      ] else ...[
        src.left / w,
        src.top / h,
        src.width / w,
        src.height / h,
      ],
    ];
    switch (name) {
      case 'GradeF':
        final p = ComposeCanvasRenderer._gradeParams(effect);
        values.addAll([
          w,
          h,
          p.sCurve,
          p.sharpen,
          p.brightness,
          p.contrast,
          p.vignette,
          0,
        ]);
      case 'MotionF':
        final p = ComposeCanvasRenderer._motionParams(effect);
        values.addAll([
          p.amount,
          p.mix,
          p.angle,
          p.flashAlpha,
          p.flashBeta,
          p.streakStrength,
          p.streakOffset,
          0,
          ...p.streakColor,
          0,
        ]);
      case 'RadialF':
        final p = ComposeCanvasRenderer._radialParams(effect);
        values.addAll([...p.center, p.strength, p.spin, p.flash, 0, 0, 0]);
    }
    return _buffer(values);
  }

  /// 仅接管需要烘焙的连续特效。最后一层的混合、裁剪及透明度仍由 Canvas 处理。
  Future<({ui.Image image, int end})?> effects(
    ui.Image image,
    ui.Rect src,
    int width,
    int height,
    List<Map<String, dynamic>> effects,
    int start,
    int limit,
  ) async {
    // 返回的图像仍由本帧 Picture 引用。本帧完成回读前不复用这对纹理。
    // 非 Metal 使用 Canvas 的连续 FragmentShader，不为进入 Flutter GPU
    // 额外回读再上传源图。自定义 GPU 程序与粒子图集仍走独立的上传路径。
    if (!_wrapsImages ||
        _usedEffects ||
        limit - start < 2 ||
        width > composeMaxDimension ||
        height > composeMaxDimension ||
        width > _context.maxRenderTargetWidth ||
        height > _context.maxRenderTargetHeight ||
        image.width > _context.maxRenderTargetWidth ||
        image.height > _context.maxRenderTargetHeight) {
      return null;
    }
    var end = start;
    while (end < limit && _effectShader(effects[end]['type']) != null) {
      end++;
    }
    if (end - start < 2) {
      return null;
    }

    try {
      var texture = gpu.Texture.fromImage(_context, image);
      final command = _context.createCommandBuffer();
      for (var i = start; i < end; i++) {
        final slot = (i - start) % 2;
        final output = _effectTargets[slot] = _target(
          _effectTargets[slot],
          width,
          height,
        );
        final effect = effects[i];
        final name = _effectShader(effect['type'])!;
        final shader = _library[name]!;
        final pipeline = _effectPipelines.putIfAbsent(
          name,
          () => _context.createRenderPipeline(_library['BlitV']!, shader),
        );
        final uniform = _uniforms(
          name,
          effect,
          texture.width.toDouble(),
          texture.height.toDouble(),
          i == start ? src : null,
        );
        _fullScreen(command, output, pipeline)
          ..bindTexture(shader.getUniformSlot('uTexture'), texture)
          ..bindUniform(shader.getUniformSlot('Params'), uniform)
          ..draw(3)
          ..end();
        texture = output;
      }
      _submit(command);
      _usedEffects = true;
      effectPasses += end - start;
      return (image: texture.asImage(), end: end);
    } on ComposeException {
      rethrow;
    } catch (error) {
      throw _GpuFailure(error);
    }
  }

  Future<ByteData> read(
    ui.Image image, {
    bool planar = false,
    Stopwatch? conversion,
  }) async {
    ui.Image? rgba;
    try {
      final ByteData? data;
      if (_wrapsImages) {
        conversion?.start();
        final source = gpu.Texture.fromImage(_context, image);
        final target = _readTarget = _target(
          _readTarget,
          planar ? image.width ~/ 4 : image.width,
          planar ? image.height * 3 ~/ 2 : image.height,
        );
        final command = _context.createCommandBuffer();
        final shader = _library[planar ? 'I420F' : 'BlitF']!;
        final pass = _fullScreen(command, target, planar ? _i420 : _blit)
          ..bindTexture(shader.getUniformSlot('uImage'), source);
        if (planar) {
          final width = image.width;
          final height = image.height;
          var params = _i420Params;
          if (params == null ||
              params.width != width ||
              params.height != height) {
            params = _i420Params = (
              width: width,
              height: height,
              buffer: _buffer([
                width.toDouble(),
                height.toDouble(),
                1 / width,
                1 / height,
              ]),
            );
          }
          pass.bindUniform(shader.getUniformSlot('Params'), params.buffer);
        }
        pass
          ..draw(3)
          ..end();
        _submit(command);
        rgba = target.asImage();
        conversion?.stop();
        data = await rgba.toByteData(format: ui.ImageByteFormat.rawRgba);
      } else {
        data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      }
      if (data == null ||
          data.lengthInBytes !=
              (planar
                  ? image.width * image.height * 3 ~/ 2
                  : image.width * image.height * 4) ||
          (await Future.wait(_commands)).contains(false)) {
        throw StateError('Flutter GPU frame submission or readback failed.');
      }
      if (_wrapsImages) {
        readbacks++;
        if (planar) {
          packedReadbacks++;
        }
      }
      return data;
    } catch (error) {
      throw _GpuFailure(error);
    } finally {
      rgba?.dispose();
    }
  }
}
