// 职责: 按脚本复用 GPU 管线和网格，合成自定义纹理、单输入滤镜和相邻网格。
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
  late int width, height;
  void begin(int w, int h) {
    width = w;
    height = h;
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

  gpu.Texture _output(int w, int h) {
    if (w > composeMaxDimension ||
        h > composeMaxDimension ||
        w > context.maxRenderTargetWidth ||
        h > context.maxRenderTargetHeight ||
        (_pixels += w * h) > 32 * 1024 * 1024) {
      throw const ComposeException(
        'resource_limit',
        'Custom shader render target limit exceeded.',
      );
    }
    final slot = _used++;
    if (slot == _targets.length) {
      _targets.add(gpuRenderer._target(null, w, h));
    } else {
      _targets[slot] = gpuRenderer._target(_targets[slot], w, h);
    }
    return _targets[slot];
  }

  Future<ui.Image> _render(
    List<Map<String, dynamic>> calls,
    int start,
    int end,
    int w,
    int h,
    ui.Size logical, {
    Float64List? transform,
    ui.Image? source,
    ui.Rect? crop,
    bool cacheSource = false,
  }) async {
    final mesh = transform != null;
    var id = calls[start]['program'] as int;
    try {
      for (var i = start; i < end; i++) {
        id = calls[i]['program'] as int;
        if (!_programs.containsKey(id)) {
          await _load(id);
        }
      }
      final output = _output(w, h);
      final sampled = source == null
          ? null
          : await _sourceTexture(source, cacheSource);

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
          if (sampled != null) {
            pass.bindTexture(
              pipeline.fragmentShader.getUniformSlot('rv_image'),
              sampled,
              sampler: gpu.SamplerOptions(
                minFilter: gpu.MinMagFilter.linear,
                magFilter: gpu.MinMagFilter.linear,
              ),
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
      crop: crop,
      cacheSource: cacheSource,
    );
  }

  Future<int> mesh(
    ui.Canvas canvas,
    List<Map<String, dynamic>> ops,
    int start,
    ui.Size logical,
    List<ui.Image> images,
  ) async {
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
    final image = await _render(
      ops,
      start,
      end,
      width,
      height,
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
