// 职责: 按脚本复用 GPU 管线和网格，合成自定义纹理、单输入滤镜、双输入画面和相邻网格。
// 关联文件:
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/gpu_renderer.dart
//   lib/shared/services/compose/shader_compiler.dart
//   lib/shared/services/compose/draw_list.dart

part of 'canvas_renderer.dart';

class _Program {
  _Program(this.pipeline, this.vertices, this.indices, this.indexCount);
  final gpu.RenderPipeline pipeline;
  final gpu.BufferView vertices;
  final gpu.BufferView? indices;
  final int indexCount;
}

class _GpuPrograms {
  _GpuPrograms(this.gpuRenderer, this.definitions);
  final _GpuRenderer gpuRenderer;
  final List<ComposeProgram> definitions;
  gpu.GpuContext get context => gpuRenderer._context;
  final _programs = <int, _Program>{};
  // 画布回读前所有在用的纹理都不可覆盖。仅跨帧复用相同序号的目标。
  final _targets = <gpu.Texture>[];
  final _uploads = <gpu.Texture>[];
  int _used = 0, _pixels = 0, _uploadsUsed = 0;

  void begin() {
    _used = 0;
    _uploadsUsed = 0;
    _pixels = 0;
  }

  void end() {
    if (_used < _targets.length) {
      _targets.length = _used;
    }
    if (_uploadsUsed < _uploads.length) {
      _uploads.length = _uploadsUsed;
    }
  }

  // 静态图片可跨帧命中。视频帧、离屏图和特效中间结果只复用上传纹理。
  Future<gpu.Texture> _sourceTexture(ui.Image image, bool cacheSource) async {
    if (gpuRenderer._wrapsImages || cacheSource) {
      return gpuRenderer._resolveAtlasTexture(image);
    }
    final slot = _uploadsUsed;
    if (slot == _uploads.length) {
      _uploads.add(await gpuRenderer._uploadImage(image, null));
    } else {
      _uploads[slot] = await gpuRenderer._uploadImage(image, _uploads[slot]);
    }
    _uploadsUsed++;
    return _uploads[slot];
  }

  gpu.BufferView _upload(TypedData data) {
    final bytes = ByteData.sublistView(data);
    return gpu.BufferView(
      context.createDeviceBufferWithCopy(bytes),
      offsetInBytes: 0,
      lengthInBytes: bytes.lengthInBytes,
    );
  }

  // fromBytes 每次都分配新的原生库标识。复用同一源码的库，几何缓冲仍按脚本隔离。
  static final _libraries = <String, gpu.ShaderLibrary>{};
  Future<void> _load(int id) async {
    final def = definitions[id];
    final library =
        _libraries.remove(def.key) ??
        (await gpu.ShaderLibrary.fromBytes(ByteData.sublistView(def.bundle)))!;
    _libraries[def.key] = library;
    if (_libraries.length > 16) {
      _libraries.remove(_libraries.keys.first);
    }
    final vertex = def.mesh
        ? library['vertex']!
        : gpuRenderer._library['BlitV']!;
    final fragment = library['fragment']!;
    final pipeline = context.createRenderPipeline(vertex, fragment);
    _programs[id] = _Program(
      pipeline,
      def.mesh ? _upload(def.vertices!) : gpuRenderer._triangle,
      def.mesh ? _upload(def.indices!) : null,
      def.indices?.length ?? 0,
    );
  }

  void _checkTargets(int w, int h, int count) {
    if (w <= 0 ||
        h <= 0 ||
        w > composeMaxDimension ||
        h > composeMaxDimension ||
        w > context.maxRenderTargetWidth ||
        h > context.maxRenderTargetHeight ||
        _pixels + count * w * h > 32 * 1024 * 1024) {
      throw const ComposeException(
        'resource_limit',
        'Custom shader render target limit exceeded.',
      );
    }
  }

  // 开始离屏绘制前检查两路输入和输出。输出在实际分配时计入，包含嵌套着色器的开销。
  void reserveInputs(int w, int h) {
    _checkTargets(w, h, 3);
    _pixels += 2 * w * h;
  }

  gpu.Texture _output(int w, int h) {
    _checkTargets(w, h, 1);
    _pixels += w * h;
    final slot = _used++;
    if (slot == _targets.length) {
      _targets.add(gpuRenderer._target(null, w, h));
    } else {
      _targets[slot] = gpuRenderer._target(_targets[slot], w, h);
    }
    return _targets[slot];
  }

  static final _linearSampler = gpu.SamplerOptions(
    minFilter: gpu.MinMagFilter.linear,
    magFilter: gpu.MinMagFilter.linear,
  );

  Future<ui.Image> _render(
    List<Map<String, dynamic>> calls,
    int start,
    int end,
    int w,
    int h,
    ui.Size logical, {
    Float64List? transform,
    ui.Image? source,
    List<ui.Image>? inputs,
    ui.Rect? crop,
    bool cacheSource = false,
  }) async {
    final mesh = transform != null;
    var id = calls[start]['program'] as int;
    assert(definitions[id].dualInput == (inputs != null));
    assert(inputs == null || (source == null && inputs.length == 2));
    assert(
      inputs == null ||
          inputs.every((image) => image.width == w && image.height == h),
    );
    try {
      for (var i = start; i < end; i++) {
        id = calls[i]['program'] as int;
        if (!_programs.containsKey(id)) {
          await _load(id);
        }
      }
      final output = _output(w, h);
      // 上传槽位在上传完成后推进，按声明顺序逐张取纹理，防止两路复用同一槽位。
      final sampled = <gpu.Texture>[
        if (source != null) await _sourceTexture(source, cacheSource),
        if (inputs != null)
          for (final image in inputs) await _sourceTexture(image, false),
      ];

      final attachment = mesh && context.doesSupportOffscreenMSAA
          ? gpu.ColorAttachment(
              texture: context.createTexture(
                gpu.StorageMode.deviceTransient,
                w,
                h,
                sampleCount: 4,
                enableShaderReadUsage: false,
              ),
              resolveTexture: output,
              storeAction: gpu.StoreAction.multisampleResolve,
            )
          : gpu.ColorAttachment(texture: output);
      final command = context.createCommandBuffer();
      final pass = command.createRenderPass(
        gpu.RenderTarget.singleColor(attachment),
      );
      try {
        if (mesh) {
          pass
            ..setColorBlendEnable(true)
            ..setColorBlendEquation(gpu.ColorBlendEquation());
        }
        for (var i = start; i < end; i++) {
          final op = calls[i];
          id = op['program'] as int;
          final program = _programs[id]!;
          final pipeline = program.pipeline;
          final values = op['values'] as List;
          // clock, size, crop, texel, mat4 transform, one padded vec4 per user parameter.
          final data = Float32List(28 + values.length);
          for (var j = 0; j < values.length; j++) {
            data[j < 4 ? j : j + 28] = (values[j] as num).toDouble();
          }
          data[4] = logical.width;
          data[5] = logical.height;
          data[6] = w.toDouble();
          data[7] = h.toDouble();
          if (source != null) {
            final src = crop!;
            data[8] = src.left / source.width;
            data[9] = src.top / source.height;
            data[10] = src.width / source.width;
            data[11] = src.height / source.height;
            data[12] = 1 / source.width;
            data[13] = 1 / source.height;
          }
          if (transform != null) {
            data.setRange(16, 32, transform);
          }
          final uniform = _upload(data);
          pass
            ..clearBindings()
            ..bindPipeline(pipeline)
            ..bindVertexBuffer(program.vertices)
            ..bindUniform(
              pipeline.fragmentShader.getUniformSlot('FragmentParams'),
              uniform,
            );
          for (var index = 0; index < sampled.length; index++) {
            final name = inputs == null ? 'rv_image' : 'rv_image$index';
            pass.bindTexture(
              pipeline.fragmentShader.getUniformSlot(name),
              sampled[index],
              sampler: _linearSampler,
            );
          }
          if (mesh) {
            pass
              ..bindIndexBuffer(program.indices!, gpu.IndexType.int16)
              ..bindUniform(
                pipeline.vertexShader.getUniformSlot('VertexParams'),
                uniform,
              )
              ..drawIndexed(program.indexCount);
          } else {
            pass.draw(3);
          }
        }
      } finally {
        pass.end();
      }
      gpuRenderer._submit(command);
      return output.asImage();
    } on ComposeException {
      rethrow;
    } catch (e) {
      throw ComposeException(
        'shader_render_error',
        '${definitions[id].name}: $e',
        details: {'shader': definitions[id].name},
      );
    }
  }

  Future<ui.Image> texture(
    Map<String, dynamic> op,
    int w,
    int h,
    ui.Size logical, {
    ui.Image? source,
    List<ui.Image>? inputs,
    ui.Rect? crop,
    bool cacheSource = false,
  }) {
    return _render(
      [op],
      0,
      1,
      w,
      h,
      logical,
      source: source,
      inputs: inputs,
      crop: crop,
      cacheSource: cacheSource,
    );
  }

  Future<int> mesh(
    ui.Canvas canvas,
    List<Map<String, dynamic>> ops,
    int start,
    ui.Size logical,
    List<ui.Image> images, {
    required int targetWidth,
    required int targetHeight,
  }) async {
    final blend = ComposeCanvasRenderer._parseBlendMode(
      ops[start]['blendMode'],
    );
    var end = start + 1;
    if (blend == ui.BlendMode.srcOver) {
      while (end < ops.length &&
          ops[end]['op'] == 'drawMesh' &&
          ComposeCanvasRenderer._parseBlendMode(ops[end]['blendMode']) ==
              blend) {
        end++;
      }
    }
    final matrix = canvas.getTransform();
    final inverse = Matrix4.tryInvert(Matrix4.fromFloat64List(matrix));
    if (inverse == null) {
      return end;
    }
    // 顶点使用当前画布的逻辑坐标，矩阵已包含当前离屏目标的缩放。
    final image = await _render(
      ops,
      start,
      end,
      targetWidth,
      targetHeight,
      logical,
      transform: matrix,
    );
    images.add(image);
    canvas.save();
    canvas.transform(inverse.storage);
    canvas.drawImage(image, ui.Offset.zero, ui.Paint()..blendMode = blend);
    canvas.restore();
    return end;
  }
}
