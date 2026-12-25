// 职责: 将连续的密集粒子和图集指令实例化为一张保序的透明图层。
// 关联文件:
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/draw_list.dart
//   shaders/compose/gpu_particle.vert
//   shaders/compose/gpu_particle_atlas.vert

part of 'canvas_renderer.dart';

class _GpuParticles {
  _GpuParticles(
    this._context,
    this._library,
    this._submit,
    this._resolveAtlasTexture,
  );

  final gpu.GpuContext _context;
  final gpu.ShaderLibrary _library;
  final void Function(gpu.CommandBuffer) _submit;
  final Future<gpu.Texture> Function(ui.Image) _resolveAtlasTexture;

  // 每个实例共用一条三角形带。线段以局部距离计算端帽，精灵多一组旋转缩放。
  static const _strip = gpu.VertexBuffer(
    strideInBytes: 12,
    attributes: [
      gpu.VertexAttribute(name: 'position', format: gpu.VertexFormat.float32x3),
    ],
  );
  static const _instance = gpu.VertexBuffer(
    strideInBytes: 32,
    stepMode: gpu.VertexStepMode.instance,
    attributes: [
      gpu.VertexAttribute(name: 'box', format: gpu.VertexFormat.float32x4),
      gpu.VertexAttribute(
        name: 'tint',
        format: gpu.VertexFormat.float32x4,
        offsetInBytes: 16,
      ),
    ],
  );
  static const _transform = gpu.VertexBuffer(
    strideInBytes: 16,
    stepMode: gpu.VertexStepMode.instance,
    attributes: [
      gpu.VertexAttribute(name: 'xform', format: gpu.VertexFormat.float32x4),
    ],
  );

  late final _shape = _context.createRenderPipeline(
    _library['ParticleV']!,
    _library['ParticleF']!,
    vertexLayout: const gpu.VertexLayout(buffers: [_strip, _instance]),
  );
  late final _atlas = _context.createRenderPipeline(
    _library['ParticleAtlasV']!,
    _library['ParticleAtlasF']!,
    vertexLayout: const gpu.VertexLayout(
      buffers: [_strip, _instance, _transform],
    ),
  );

  gpu.BufferView _upload(Float32List values) => gpu.BufferView(
    _context.createDeviceBufferWithCopy(ByteData.sublistView(values)),
    offsetInBytes: 0,
    lengthInBytes: values.lengthInBytes,
  );

  late final _butt = _upload(
    Float32List.fromList([0, 0, -1, 0, 0, 1, 1, 0, -1, 1, 0, 1]),
  );
  late final _square = _upload(
    Float32List.fromList([0, -1, -1, 0, -1, 1, 1, 1, -1, 1, 1, 1]),
  );
  final _roundStrips = <int, gpu.BufferView>{};

  gpu.BufferView _round(double pixelRadius) {
    // 与 Impeller 的圆形细分保持相同的 0.1 像素弦高误差，按本批最大半径选网格。
    // 限制分段数，避免异常大的半径导致无界上传。
    final radius = pixelRadius.clamp(1.0, 1024.0).ceil();
    final steps = (math.pi / 4 / math.acos(1 - 0.1 / radius)).ceil();
    return _roundStrips.putIfAbsent(steps, () => _roundStrip(steps));
  }

  gpu.BufferView _roundStrip(int steps) {
    // 两半圆在中心处相接。
    final vertices = <double>[];
    for (final side in [0.0, 1.0]) {
      for (var i = 0; i <= steps; i++) {
        final angle = (side + i / steps) * math.pi / 2;
        final x = -math.cos(angle);
        final y = math.sin(angle);
        vertices.addAll([side, x, -y, side, x, y]);
      }
    }
    return _upload(Float32List.fromList(vertices));
  }

  static int _count(Map<String, dynamic> op) {
    final atlas = op['op'] == 'drawAtlas';
    if ((!atlas && op['op'] != 'drawParticles') ||
        ComposeCanvasRenderer._parseBlendMode(op['blendMode']) !=
            ui.BlendMode.srcOver ||
        ComposeCanvasRenderer._num(op['opacity'], 1) <= 0.0005 ||
        (!atlas && ComposeCanvasRenderer._num(op['blur'], 0) > 0.1)) {
      return 0;
    }
    if (atlas) {
      return (op['rects'] as List).length ~/ 4;
    }
    return (op['items'] as Float32List).length ~/ (op['stride'] as int);
  }

  // 独立图集和同色等径点已由 Canvas 批绘，无需另开全屏图层。
  // 它们仍可与前面的实例化指令共用一次提交。
  static bool _needsLayer(Map<String, dynamic> op) {
    if (op['op'] == 'drawAtlas') {
      return false;
    }
    if ((op['kind'] ?? 'circle') != 'circle' || op['stride'] != 3) {
      return true;
    }
    final items = op['items'] as Float32List;
    for (var i = 5; i < items.length; i += 3) {
      if (items[i] != items[2]) {
        return true;
      }
    }
    return false;
  }

  Future<({ui.Image image, int end})?> render(
    List<Map<String, dynamic>> ops,
    int start,
    ComposeFrameDecoder decoder,
    int width,
    int height,
    double sx,
    double sy,
  ) async {
    // 小批次直接走 Canvas，避免整帧纹理开销。限制在途实例缓冲区大小。
    final threshold = width * height > 2 * 1920 * 1080 ? 4096 : 1024;
    var instances = 0;
    var end = start;
    while (end < ops.length && end - start < 32) {
      final n = _count(ops[end]);
      if (n < 512 || n > _maxParticlesPerOp) {
        break;
      }
      if (end == start && !_needsLayer(ops[start])) {
        return null;
      }
      instances += n;
      end++;
    }
    if (instances < threshold || !_context.doesSupportOffscreenMSAA) {
      return null;
    }

    // 在开启 RenderPass 前异步备齐图集纹理，避免持有未结束的编码器跨 await，
    // 且非 Metal 后端由此走 overwrite 上传缓存以规避 Flutter #195989。
    Map<int, ({ui.Image image, gpu.Texture texture})>? atlases;
    for (var i = start; i < end; i++) {
      final op = ops[i];
      if (op['op'] == 'drawAtlas') {
        final source = op['source'];
        if (source is! String) {
          return null;
        }
        final image = decoder.getCached(source, 0);
        if (image == null ||
            image.width > _context.maxRenderTargetWidth ||
            image.height > _context.maxRenderTargetHeight) {
          return null;
        }
        final texture = await _resolveAtlasTexture(image);
        (atlases ??= {})[i] = (image: image, texture: texture);
      }
    }

    final output = _context.createTexture(
      gpu.StorageMode.devicePrivate,
      width,
      height,
      format: gpu.PixelFormat.r8g8b8a8UNormInt,
    );
    final attachment = gpu.ColorAttachment(
      texture: _context.createTexture(
        gpu.StorageMode.deviceTransient,
        width,
        height,
        format: output.format,
        sampleCount: 4,
        enableShaderReadUsage: false,
      ),
      resolveTexture: output,
      storeAction: gpu.StoreAction.multisampleResolve,
    );
    final command = _context.createCommandBuffer();
    final pass =
        command.createRenderPass(gpu.RenderTarget.singleColor(attachment))
          ..setColorBlendEnable(true)
          ..setColorBlendEquation(gpu.ColorBlendEquation())
          ..setPrimitiveType(gpu.PrimitiveType.triangleStrip);
    final scaleX = 2 * sx / width;
    final scaleY = -2 * sy / height;
    try {
      for (var i = start; i < end; i++) {
        final op = ops[i];
        pass.clearBindings();
        if (op['op'] == 'drawAtlas') {
          final atlas = atlases![i]!;
          _drawAtlas(pass, op, atlas.image, atlas.texture, scaleX, scaleY);
        } else {
          _drawShapes(pass, op, scaleX, scaleY, 0.5 / math.max(sx, sy));
        }
      }
    } on ComposeException {
      // 不提交部分图层，让逐条执行的 Canvas 报告准确的帧号、操作下标与字段。
      return null;
    } finally {
      pass.end();
    }
    _submit(command);
    return (image: output.asImage(), end: end);
  }

  void _drawShapes(
    gpu.RenderPass pass,
    Map<String, dynamic> op,
    double scaleX,
    double scaleY,
    double minRadius,
  ) {
    final kind = op['kind'] ?? 'circle';
    final circle = kind == 'circle';
    final rect = kind == 'rect';
    final raw = op['items'] as Float32List;
    final fields = circle ? 3 : 4;
    final stride = op['stride'] as int;
    final opacity = ComposeCanvasRenderer._num(
      op['opacity'],
      1,
    ).clamp(0.0, 1.0);
    final color = ComposeCanvasRenderer._parseColor(op['color'], 0xFFFFFFFF);
    final base = color.withAlpha((color.a * opacity * 255).round());
    final data = Float32List((raw.length ~/ stride) * 8);
    final lineRadius = ComposeCanvasRenderer._num(op['strokeWidth'], 2) / 2;
    var maxRadius = 0.0;
    var used = 0;
    for (var i = 0; i < raw.length; i += stride) {
      final a = raw[i + 2];
      final b = circle ? 0.0 : raw[i + 3];
      if ((circle || rect) && (a <= 0 || (rect && b <= 0))) {
        continue;
      }
      if (circle && a > maxRadius) {
        maxRadius = a;
      }
      final tint = stride > fields
          ? ComposeCanvasRenderer._particleColor(raw, i + fields, opacity)
          : base;
      data[used++] = raw[i];
      data[used++] = raw[i + 1];
      data[used++] = a;
      data[used++] = b;
      data[used++] = tint.r;
      data[used++] = tint.g;
      data[used++] = tint.b;
      data[used++] = tint.a;
    }
    if (used == 0) {
      return;
    }
    final cap = ComposeCanvasRenderer._parseStrokeCap(
      op['strokeCap'],
      ui.StrokeCap.round,
    );
    final pixelsPerUnit = 0.5 / minRadius;
    final vertices = circle
        ? _round(maxRadius * pixelsPerUnit)
        : rect
        ? _butt
        : _square;
    final params = Float32List.fromList([
      scaleX,
      scaleY,
      minRadius,
      lineRadius,
      circle ? 1 : 0,
      rect ? 1 : 0,
      cap == ui.StrokeCap.round ? 1 : 0,
      cap == ui.StrokeCap.butt ? 0 : 1,
    ]);
    pass
      ..bindPipeline(_shape)
      ..bindUniform(
        _library['ParticleV']!.getUniformSlot('ParticleView'),
        _upload(params),
      )
      ..bindVertexBuffer(vertices)
      ..bindVertexBuffer(
        _upload(Float32List.sublistView(data, 0, used)),
        slot: 1,
      )
      ..draw(
        vertices.lengthInBytes ~/ _strip.strideInBytes,
        instanceCount: used ~/ 8,
      );
  }

  void _drawAtlas(
    gpu.RenderPass pass,
    Map<String, dynamic> op,
    ui.Image image,
    gpu.Texture texture,
    double scaleX,
    double scaleY,
  ) {
    final rects = op['rects'] as List;
    final count = rects.length ~/ 4;
    final colors = ComposeCanvasRenderer._batchColors(op['colors'], count);
    final opacity =
        (ComposeCanvasRenderer._num(op['opacity'], 1).clamp(0.0, 1.0) * 255)
            .round() /
        255;
    final data = Float32List(count * 8);
    for (var i = 0; i < count; i++) {
      final tint = ui.Color(colors?[i] ?? 0xffffffff);
      for (var j = 0; j < 4; j++) {
        data[i * 8 + j] = (rects[i * 4 + j] as num).toDouble();
      }
      data[i * 8 + 4] = tint.r;
      data[i * 8 + 5] = tint.g;
      data[i * 8 + 6] = tint.b;
      data[i * 8 + 7] = tint.a * opacity;
    }
    final params = Float32List.fromList([
      scaleX,
      scaleY,
      1 / image.width,
      1 / image.height,
    ]);
    pass
      ..bindPipeline(_atlas)
      ..bindUniform(
        _library['ParticleAtlasV']!.getUniformSlot('AtlasView'),
        _upload(params),
      )
      ..bindTexture(
        _library['ParticleAtlasF']!.getUniformSlot('uAtlas'),
        texture,
        sampler: gpu.SamplerOptions(
          minFilter: gpu.MinMagFilter.linear,
          magFilter: gpu.MinMagFilter.linear,
        ),
      )
      ..bindVertexBuffer(_butt)
      ..bindVertexBuffer(_upload(data), slot: 1)
      ..bindVertexBuffer(
        _upload(ComposeCanvasRenderer._coordinates(op['transforms'] as List)),
        slot: 2,
      )
      ..draw(4, instanceCount: count);
  }
}
