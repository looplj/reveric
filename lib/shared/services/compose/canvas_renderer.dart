// 职责: 使用 Flutter dart:ui GPU 画布与内置 GLSL FragmentShader 离屏合成单帧图像。
// 关联文件:
//   lib/shared/services/compose/draw_list.dart
//   lib/shared/services/compose/frame_decoder.dart
//   lib/shared/services/compose/render_orchestrator.dart
//   shaders/compose/energy_slash.frag
//   shaders/compose/motion_blur.frag

import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'draw_list.dart';
import 'frame_decoder.dart';

class ComposeCanvasRenderer {
  ComposeCanvasRenderer();

  ui.FragmentProgram? _ambientBg;
  ui.FragmentProgram? _filmGrade;
  ui.FragmentProgram? _motionBlur;
  ui.FragmentProgram? _energySlash;
  ui.FragmentProgram? _lumaKey;
  ui.FragmentProgram? _chromaticGlitch;
  bool _shadersLoaded = false;

  Future<void> _ensureShaders() async {
    if (_shadersLoaded) {
      return;
    }
    final programs = await Future.wait([
      ui.FragmentProgram.fromAsset('shaders/compose/ambient_bg.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/film_grade.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/motion_blur.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/energy_slash.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/luma_key.frag'),
      ui.FragmentProgram.fromAsset('shaders/compose/chromatic_glitch.frag'),
    ]);
    _ambientBg = programs[0];
    _filmGrade = programs[1];
    _motionBlur = programs[2];
    _energySlash = programs[3];
    _lumaKey = programs[4];
    _chromaticGlitch = programs[5];
    _shadersLoaded = true;
  }

  /// 渲染一帧并输出原始 RGBA 字节（视频分块流式编码）或 PNG 字节（抽帧拼图）。
  Future<Uint8List> renderFrame(
    ComposeFramePlan plan, {
    required int width,
    required int height,
    required ComposeFrameDecoder decoder,
    double scale = 1.0,
    bool asPng = false,
  }) async {
    await _ensureShaders();
    final outW = math.max(2, ((width * scale) / 2).round() * 2);
    final outH = math.max(2, ((height * scale) / 2).round() * 2);
    final sx = outW / width;
    final sy = outH / height;

    // 预渲染同一帧中需要两遍着色器的临时图像（如 colorGrade + directionalBlur），在 finally 中统一释放。
    final tempImages = <ui.Image>[];
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
    );
    var savedDepth = 0;
    try {
      canvas.drawColor(const ui.Color(0xFF000000), ui.BlendMode.src);

      for (final op in plan.ops) {
        final kind = op['op'] as String;
        switch (kind) {
          case 'clear':
            canvas.drawColor(_parseColor(op['color'], 0xFF000000), ui.BlendMode.src);
          case 'ambientBg':
            _drawAmbientBg(canvas, op, outW.toDouble(), outH.toDouble());
          case 'drawVideo':
          case 'drawImage':
            await _drawMedia(
              canvas,
              op,
              decoder,
              sx: sx,
              sy: sy,
              isImage: kind == 'drawImage',
              tempImages: tempImages,
            );
          case 'fillRRect':
            _drawRRect(canvas, op, sx: sx, sy: sy, stroke: false);
          case 'strokeRRect':
            _drawRRect(canvas, op, sx: sx, sy: sy, stroke: true);
          case 'fillOval':
            _drawOval(canvas, op, sx: sx, sy: sy, stroke: false);
          case 'strokeOval':
            _drawOval(canvas, op, sx: sx, sy: sy, stroke: true);
          case 'drawLine':
            _drawLine(canvas, op, sx: sx, sy: sy);
          case 'glow':
            _drawGlow(canvas, op, sx: sx, sy: sy);
          case 'rimLight':
            _drawRimLight(canvas, op, sx: sx, sy: sy);
          case 'tapRipple':
            _drawTapRipple(canvas, op, sx: sx, sy: sy);
          case 'drawText':
            _drawText(canvas, op, sx: sx, sy: sy);
          case 'splitTitle':
            _drawSplitTitle(canvas, op, sx: sx, sy: sy);
          case 'energySlash':
            _drawEnergySlash(canvas, op, outW.toDouble(), outH.toDouble());
          case 'save':
            canvas.save();
            savedDepth++;
          case 'restore':
            if (savedDepth > 0) {
              canvas.restore();
              savedDepth--;
            }
          case 'clipRRect':
            final rect = _scaleRect(_readRect(op['rect']), sx, sy);
            final r = _num(op['radius'], 0) * sx;
            if (rect != null) {
              canvas.clipRRect(
                ui.RRect.fromRectAndRadius(rect, ui.Radius.circular(r)),
              );
            }
          case 'saveLayer':
            final paint = ui.Paint();
            final opacity = _num(op['opacity'], 1).clamp(0.0, 1.0);
            if (opacity < 1.0) {
              paint.color = ui.Color.fromARGB((opacity * 255).round(), 255, 255, 255);
            }
            paint.blendMode = _parseBlendMode(op['blendMode']);
            final blur = _num(op['blur'], 0) * sx;
            if (blur > 0.05) {
              paint.imageFilter = ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur);
            }
            canvas.saveLayer(
              ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
              paint,
            );
            savedDepth++;
        }
      }
      while (savedDepth > 0) {
        canvas.restore();
        savedDepth--;
      }

      final picture = recorder.endRecording();
      ui.Image? image;
      try {
        image = await picture.toImage(outW, outH);
        final data = await image.toByteData(
          format: asPng ? ui.ImageByteFormat.png : ui.ImageByteFormat.rawRgba,
        );
        if (data == null) {
          throw const ComposeException('render_failed', 'Failed to read frame pixels.');
        }
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        image?.dispose();
        picture.dispose();
      }
    } finally {
      for (final img in tempImages) {
        img.dispose();
      }
    }
  }

  void _drawAmbientBg(
    ui.Canvas canvas,
    Map<String, dynamic> op,
    double w,
    double h,
  ) {
    final shader = _ambientBg!.fragmentShader();
    try {
      final base = _parseColorRgb(op['base'], const [8 / 255, 9 / 255, 12 / 255]);
      final rawGlows = op['glows'] is List ? (op['glows'] as List) : const [];
      List<double> glowParams(int index, List<double> fallback) {
        if (index >= rawGlows.length || rawGlows[index] is! Map) {
          return fallback;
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

      shader.getUniformVec2('uSize').set(w, h);
      shader.getUniformVec3('uBaseColor').set(base[0], base[1], base[2]);
      shader.getUniformVec4('uGlow1').set(g1[0], g1[1], g1[2], g1[3]);
      shader.getUniformVec3('uGlow1Color').set(c1[0], c1[1], c1[2]);
      shader.getUniformVec4('uGlow2').set(g2[0], g2[1], g2[2], g2[3]);
      shader.getUniformVec3('uGlow2Color').set(c2[0], c2[1], c2[2]);
      shader.getUniformVec4('uGlow3').set(g3[0], g3[1], g3[2], g3[3]);
      shader.getUniformVec3('uGlow3Color').set(c3[0], c3[1], c3[2]);
      shader.getUniformFloat('uGrain').set(_num(op['grain'], 0.004));
      shader.getUniformFloat('uSeed').set(_num(op['seed'], 3.0));
      canvas.drawRect(ui.Rect.fromLTWH(0, 0, w, h), ui.Paint()..shader = shader);
    } finally {
      shader.dispose();
    }
  }

  Future<void> _drawMedia(
    ui.Canvas canvas,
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
      return;
    }
    final dst = _scaleRect(_readRect(op['dstRect']), sx, sy);
    if (dst == null || dst.width <= 0.5 || dst.height <= 0.5) {
      return;
    }
    final rawSrc = _readRect(op['srcRect']) ??
        ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
    final src = ui.Rect.fromLTWH(
      rawSrc.left.clamp(0.0, image.width.toDouble()),
      rawSrc.top.clamp(0.0, image.height.toDouble()),
      rawSrc.width.clamp(1.0, image.width.toDouble()),
      rawSrc.height.clamp(1.0, image.height.toDouble()),
    );
    final radius = _num(op['radius'], 0) * sx;
    final blur = _num(op['blur'], 0) * sx;
    final blendMode = _parseBlendMode(op['blendMode']);
    final effects = <String, Map>{
      for (final effect in (op['effects'] as List? ?? const []).whereType<Map>())
        effect['type'] as String: effect,
    };
    final grade = effects['colorGrade'];
    final motionBlur = effects['directionalBlur'];
    final lumaKey = effects['lumaKey'];
    final chromatic = effects['chromaticGlitch'];

    canvas.save();
    if (radius > 0.5) {
      canvas.clipRRect(
        ui.RRect.fromRectAndRadius(dst, ui.Radius.circular(radius)),
      );
    }
    if (blur > 0.1) {
      canvas.saveLayer(
        dst.inflate(blur * 3),
        ui.Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
      );
    }

    var activeImage = image;
    var activeSrc = src;

    // 若同时启用调色和动感模糊，先把调色结果离屏烘培到目标尺寸的临时纹理。
    if (grade != null && (motionBlur != null || chromatic != null)) {
      final tw = math.max(2, dst.width.round());
      final th = math.max(2, dst.height.round());
      final graded = await _bakeShaderPass(tw, th, (c, rect) {
        _drawFilmGradeShader(
          c,
          activeImage,
          activeSrc,
          rect,
          grade,
          opacity: 1.0,
          blendMode: ui.BlendMode.src,
        );
      });
      tempImages.add(graded);
      activeImage = graded;
      activeSrc = ui.Rect.fromLTWH(0, 0, tw.toDouble(), th.toDouble());
    }

    if (lumaKey != null) {
      _drawLumaKeyShader(
        canvas,
        activeImage,
        activeSrc,
        dst,
        lumaKey,
        opacity: opacity,
        blendMode: blendMode,
      );
    } else if (motionBlur != null) {
      _drawMotionBlurShader(
        canvas,
        activeImage,
        activeSrc,
        dst,
        motionBlur,
        opacity: opacity,
        blendMode: blendMode,
      );
    } else if (chromatic != null) {
      _drawChromaticShader(
        canvas,
        activeImage,
        activeSrc,
        dst,
        chromatic,
        opacity: opacity,
        blendMode: blendMode,
      );
    } else if (grade != null) {
      _drawFilmGradeShader(
        canvas,
        activeImage,
        activeSrc,
        dst,
        grade,
        opacity: opacity,
        blendMode: blendMode,
      );
    } else {
      final paint = ui.Paint()
        ..filterQuality = ui.FilterQuality.high
        ..blendMode = blendMode;
      if (opacity < 1.0) {
        paint.color = ui.Color.fromARGB((opacity * 255).round(), 255, 255, 255);
      }
      canvas.drawImageRect(activeImage, activeSrc, dst, paint);
    }

    if (blur > 0.1) {
      canvas.restore();
    }
    canvas.restore();

    final border = op['border'];
    if (border is Map) {
      final bw = _num(border['width'], 1) * sx;
      if (bw > 0) {
        final borderColor = _parseColor(border['color'], 0xFFFFFFFF);
        final effAlpha = ((borderColor.a * opacity).clamp(0.0, 1.0) * 255).round();
        final paint = ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = bw
          ..isAntiAlias = true
          ..color = borderColor.withAlpha(effAlpha);
        canvas.drawRRect(
          ui.RRect.fromRectAndRadius(dst.deflate(bw / 2), ui.Radius.circular(radius)),
          paint,
        );
      }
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
    paintFn(c, rect);
    final pic = rec.endRecording();
    try {
      return await pic.toImage(w, h);
    } finally {
      pic.dispose();
    }
  }

  void _drawFilmGradeShader(
    ui.Canvas canvas,
    ui.Image image,
    ui.Rect src,
    ui.Rect dst,
    Map grade, {
    required double opacity,
    required ui.BlendMode blendMode,
  }) {
    final shader = _filmGrade!.fragmentShader();
    try {
      shader.getUniformVec4('uDstRect').set(dst.left, dst.top, dst.width, dst.height);
      shader.getUniformVec4('uSrcRect').set(
        src.left / image.width,
        src.top / image.height,
        src.width / image.width,
        src.height / image.height,
      );
      shader.getUniformVec2('uTexSize').set(
        image.width.toDouble(),
        image.height.toDouble(),
      );
      shader.getUniformFloat('uSCurve').set(_num(grade['sCurve'], 6.0 / 255.0));
      shader.getUniformFloat('uSharpen').set(_num(grade['sharpen'], 0.14));
      shader.getUniformFloat('uBrightness').set(_num(grade['brightness'], 0.0));
      shader.getUniformFloat('uContrast').set(_num(grade['contrast'], 1.0));
      shader.getUniformFloat('uVignette').set(_num(grade['vignette'], 0.0));
      shader.getUniformFloat('uOpacity').set(opacity);
      shader.setImageSampler(0, image);
      canvas.drawRect(
        dst,
        ui.Paint()
          ..shader = shader
          ..blendMode = blendMode,
      );
    } finally {
      shader.dispose();
    }
  }

  void _drawMotionBlurShader(
    ui.Canvas canvas,
    ui.Image image,
    ui.Rect src,
    ui.Rect dst,
    Map mb, {
    required double opacity,
    required ui.BlendMode blendMode,
  }) {
    final shader = _motionBlur!.fragmentShader();
    try {
      final streakCol = _parseColorRgb(
        mb['streakColor'],
        const [106 / 255, 128 / 255, 147 / 255],
      );
      shader.getUniformVec4('uDstRect').set(dst.left, dst.top, dst.width, dst.height);
      shader.getUniformVec4('uSrcRect').set(
        src.left / image.width,
        src.top / image.height,
        src.width / image.width,
        src.height / image.height,
      );
      shader.getUniformFloat('uBlurAmount').set(_num(mb['amount'], 0.0));
      shader.getUniformFloat('uBlurMix').set(_num(mb['mix'], 0.0));
      shader.getUniformFloat('uAngle').set(_num(mb['angle'], 0.0));
      shader.getUniformFloat('uFlashAlpha').set(_num(mb['flashAlpha'], 1.0));
      shader.getUniformFloat('uFlashBeta').set(_num(mb['flashBeta'], 0.0));
      shader.getUniformFloat('uStreakStrength').set(_num(mb['streakStrength'], 0.0));
      shader.getUniformFloat('uStreakOffset').set(_num(mb['streakOffset'], 0.0));
      shader.getUniformVec3('uStreakColor').set(
        streakCol[0],
        streakCol[1],
        streakCol[2],
      );
      shader.getUniformFloat('uOpacity').set(opacity);
      shader.setImageSampler(0, image);
      canvas.drawRect(
        dst,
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
    ui.Rect dst,
    Map lk, {
    required double opacity,
    required ui.BlendMode blendMode,
  }) {
    final shader = _lumaKey!.fragmentShader();
    try {
      final lift = _parseVec3(lk['lift'], const [0.0, 0.0, 0.0]);
      final mode = lk['mode'] == 'luma' ? 1.0 : 0.0;
      shader.getUniformVec4('uDstRect').set(dst.left, dst.top, dst.width, dst.height);
      shader.getUniformVec4('uSrcRect').set(
        src.left / image.width,
        src.top / image.height,
        src.width / image.width,
        src.height / image.height,
      );
      shader.getUniformFloat('uGain').set(_num(lk['gain'], 20.0));
      shader.getUniformVec3('uLift').set(lift[0], lift[1], lift[2]);
      shader.getUniformFloat('uOpacity').set(opacity);
      shader.getUniformFloat('uMode').set(mode);
      shader.setImageSampler(0, image);
      canvas.drawRect(
        dst,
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
    ui.Rect dst,
    Map ch, {
    required double opacity,
    required ui.BlendMode blendMode,
  }) {
    final shader = _chromaticGlitch!.fragmentShader();
    try {
      shader.getUniformVec4('uDstRect').set(dst.left, dst.top, dst.width, dst.height);
      shader.getUniformVec4('uSrcRect').set(
        src.left / image.width,
        src.top / image.height,
        src.width / image.width,
        src.height / image.height,
      );
      shader.getUniformFloat('uShift').set(_num(ch['shift'], 0.008));
      shader.getUniformFloat('uGlitch').set(_num(ch['glitch'], 0.0));
      shader.getUniformFloat('uTime').set(_num(ch['time'], 0.0));
      shader.getUniformFloat('uOpacity').set(opacity);
      shader.setImageSampler(0, image);
      canvas.drawRect(
        dst,
        ui.Paint()
          ..shader = shader
          ..blendMode = blendMode,
      );
    } finally {
      shader.dispose();
    }
  }

  void _drawRRect(
    ui.Canvas canvas,
    Map<String, dynamic> op, {
    required double sx,
    required double sy,
    required bool stroke,
  }) {
    final rect = _scaleRect(_readRect(op['rect']), sx, sy);
    if (rect == null) {
      return;
    }
    final opacity = _num(op['opacity'], 1).clamp(0.0, 1.0);
    if (opacity <= 0) {
      return;
    }
    final color = _parseColor(op['color'], 0xFFFFFFFF);
    final paint = ui.Paint()
      ..isAntiAlias = true
      ..blendMode = _parseBlendMode(op['blendMode'])
      ..color = color.withAlpha(((color.a * opacity).clamp(0.0, 1.0) * 255).round());
    if (stroke) {
      paint
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = _num(op['strokeWidth'], 1) * sx;
    } else {
      paint.style = ui.PaintingStyle.fill;
      final blur = _num(op['blur'], 0) * sx;
      if (blur > 0.1) {
        paint.maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, blur);
      }
    }
    final radius = _num(op['radius'], 0) * sx;
    canvas.drawRRect(
      ui.RRect.fromRectAndRadius(rect, ui.Radius.circular(radius)),
      paint,
    );
  }

  void _drawOval(
    ui.Canvas canvas,
    Map<String, dynamic> op, {
    required double sx,
    required double sy,
    required bool stroke,
  }) {
    final cx = _num(op['cx'], 0) * sx;
    final cy = _num(op['cy'], 0) * sy;
    final rx = _num(op['rx'], 0) * sx;
    final ry = _num(op['ry'], 0) * sy;
    final opacity = _num(op['opacity'], 1).clamp(0.0, 1.0);
    if (rx <= 0 || ry <= 0 || opacity <= 0) {
      return;
    }
    final color = _parseColor(op['color'], 0xFFFFFFFF);
    final paint = ui.Paint()
      ..isAntiAlias = true
      ..color = color.withAlpha(((color.a * opacity).clamp(0.0, 1.0) * 255).round());
    if (stroke) {
      paint
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = _num(op['strokeWidth'], 1) * sx;
    } else {
      final blur = _num(op['blur'], 0) * sx;
      if (blur > 0.1) {
        paint.maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, blur);
      }
    }
    canvas.drawOval(
      ui.Rect.fromCenter(center: ui.Offset(cx, cy), width: rx * 2, height: ry * 2),
      paint,
    );
  }

  void _drawLine(
    ui.Canvas canvas,
    Map<String, dynamic> op, {
    required double sx,
    required double sy,
  }) {
    final opacity = _num(op['opacity'], 1).clamp(0.0, 1.0);
    if (opacity <= 0) {
      return;
    }
    final color = _parseColor(op['color'], 0xFFFFFFFF);
    final paint = ui.Paint()
      ..isAntiAlias = true
      ..strokeCap = ui.StrokeCap.round
      ..blendMode = _parseBlendMode(op['blendMode'])
      ..strokeWidth = _num(op['strokeWidth'], 1) * sx
      ..color = color.withAlpha(((color.a * opacity).clamp(0.0, 1.0) * 255).round());
    canvas.drawLine(
      ui.Offset(_num(op['x1'], 0) * sx, _num(op['y1'], 0) * sy),
      ui.Offset(_num(op['x2'], 0) * sx, _num(op['y2'], 0) * sy),
      paint,
    );
  }

  void _drawGlow(
    ui.Canvas canvas,
    Map<String, dynamic> op, {
    required double sx,
    required double sy,
  }) {
    final opacity = _num(op['opacity'], 0.4).clamp(0.0, 1.0);
    if (opacity <= 0.001) {
      return;
    }
    final cx = _num(op['cx'], 0) * sx;
    final cy = _num(op['cy'], 0) * sy;
    final w = _num(op['w'], 0) * sx;
    final h = _num(op['h'], 0) * sy;
    final radius = _num(op['radius'], 24) * sx;
    final blur = _num(op['blur'], 26) * sx;
    final color = _parseColor(op['color'], 0xFF8974FF);
    final paint = ui.Paint()
      ..isAntiAlias = true
      ..color = color.withAlpha(((color.a * opacity).clamp(0.0, 1.0) * 255).round());
    if (blur > 0.1) {
      paint.maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, blur);
    }
    canvas.drawRRect(
      ui.RRect.fromRectAndRadius(
        ui.Rect.fromCenter(center: ui.Offset(cx, cy), width: w, height: h),
        ui.Radius.circular(radius),
      ),
      paint,
    );
  }

  void _drawRimLight(
    ui.Canvas canvas,
    Map<String, dynamic> op, {
    required double sx,
    required double sy,
  }) {
    final rect = _scaleRect(_readRect(op['rect']), sx, sy);
    if (rect == null) {
      return;
    }
    final opacity = _num(op['opacity'], 1).clamp(0.0, 1.0);
    if (opacity <= 0.001) {
      return;
    }
    final centerX = rect.left + _num(op['centerX'], 0) * sx;
    final spread = math.max(1.0, _num(op['spread'], 170) * sx);
    final width = _num(op['width'], 3) * sx;
    final radius = _num(op['radius'], 28) * sx;
    final col = _parseColor(op['color'], 0xFFB3DDFF);
    final a = (col.a * opacity).clamp(0.0, 1.0);
    final shader = ui.Gradient.linear(
      ui.Offset(centerX - spread * 2.2, rect.top),
      ui.Offset(centerX + spread * 2.2, rect.top),
      [
        col.withAlpha(0),
        col.withAlpha((a * 0.45 * 255).round()),
        col.withAlpha((a * 255).round()),
        col.withAlpha((a * 0.45 * 255).round()),
        col.withAlpha(0),
      ],
      const [0.0, 0.30, 0.50, 0.70, 1.0],
    );
    final paint = ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = width
      ..isAntiAlias = true
      ..shader = shader;
    canvas.drawRRect(
      ui.RRect.fromRectAndRadius(rect.deflate(width / 2), ui.Radius.circular(radius)),
      paint,
    );
  }

  void _drawTapRipple(
    ui.Canvas canvas,
    Map<String, dynamic> op, {
    required double sx,
    required double sy,
  }) {
    final u = _num(op['progress'], 0);
    if (u <= 0 || u >= 1) {
      return;
    }
    final cx = _num(op['cx'], 0) * sx;
    final cy = _num(op['cy'], 0) * sy;
    final minR = _num(op['minRadius'], 17) * sx;
    final maxR = _num(op['maxRadius'], 91) * sx;
    final r = minR + (maxR - minR) * (1 - (1 - u) * (1 - u));
    final fillColor = _parseColor(op['fillColor'], 0xFFA9CDFF);
    final strokeColor = _parseColor(op['strokeColor'], 0xFFD8EAFF);
    final fillAlpha = ((70 / 255) * (1 - u) * 255).round().clamp(0, 255);
    final strokeAlpha = ((1 - u) * 255).round().clamp(0, 255);
    canvas.drawCircle(
      ui.Offset(cx, cy),
      r,
      ui.Paint()
        ..isAntiAlias = true
        ..color = fillColor.withAlpha(fillAlpha),
    );
    canvas.drawCircle(
      ui.Offset(cx, cy),
      r,
      ui.Paint()
        ..isAntiAlias = true
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = _num(op['strokeWidth'], 4) * sx
        ..color = strokeColor.withAlpha(strokeAlpha),
    );
  }

  void _drawText(
    ui.Canvas canvas,
    Map<String, dynamic> op, {
    required double sx,
    required double sy,
  }) {
    var text = op['text'] as String? ?? '';
    final maxChars = op['maxChars'];
    if (maxChars is num) {
      final count = maxChars.floor();
      if (count <= 0) {
        return;
      }
      final runes = text.runes.toList();
      if (count < runes.length) {
        text = String.fromCharCodes(runes.take(count));
      }
    }
    if (text.isEmpty) {
      return;
    }
    final opacity = _num(op['opacity'], 1).clamp(0.0, 1.0);
    if (opacity <= 0.001) {
      return;
    }
    final fontSize = _num(op['fontSize'], 48) * sx;
    final weight = _parseFontWeight(op['weight']);
    final family = _resolveFontFamily(op['fontFamily'] as String?);
    final align = _parseTextAlign(op['align']);
    final maxWidth = _num(op['maxWidth'], 2000) * sx;
    final lineHeight = op['lineHeight'] is num
        ? (op['lineHeight'] as num).toDouble()
        : null;
    final color = _parseColor(op['color'], 0xFFFFFFFF);
    final effColor = color.withAlpha(((color.a * opacity).clamp(0.0, 1.0) * 255).round());

    final strokeWidth = _num(op['strokeWidth'], 0) * sx;
    ui.Paragraph buildParagraph(ui.Paint? foreground) {
      final pb = ui.ParagraphBuilder(
        ui.ParagraphStyle(
          textAlign: align,
          fontFamily: family,
          fontSize: fontSize,
          fontWeight: weight,
          height: lineHeight,
        ),
      );
      pb.pushStyle(
        ui.TextStyle(
          fontFamily: family,
          fontFamilyFallback: _fontFallbacks,
          fontSize: fontSize,
          fontWeight: weight,
          color: foreground == null ? effColor : null,
          foreground: foreground,
          height: lineHeight,
        ),
      );
      pb.addText(text);
      final p = pb.build();
      p.layout(ui.ParagraphConstraints(width: maxWidth));
      return p;
    }

    final fillPara = buildParagraph(null);
    final measuredW = fillPara.maxIntrinsicWidth;
    final measuredH = fillPara.height;
    final anchorX = _num(op['anchorX'], 0);
    final anchorY = _num(op['anchorY'], 0);
    final x = _num(op['x'], 0) * sx - measuredW * anchorX;
    final y = _num(op['y'], 0) * sy - measuredH * anchorY;

    if (strokeWidth > 0) {
      final strokeCol = _parseColor(op['strokeColor'], color.toARGB32());
      final strokePaint = ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = strokeWidth * 2
        ..strokeJoin = ui.StrokeJoin.round
        ..isAntiAlias = true
        ..color = strokeCol.withAlpha(
          ((strokeCol.a * opacity).clamp(0.0, 1.0) * 255).round(),
        );
      final strokePara = buildParagraph(strokePaint);
      canvas.drawParagraph(strokePara, ui.Offset(x, y));
      strokePara.dispose();
    }
    canvas.drawParagraph(fillPara, ui.Offset(x, y));
    fillPara.dispose();
  }

  /// 渲染带金属光泽扫光 + 斜向刀光劈裂分离的标题（精准还原「姿势要帅」劈裂效果）。
  void _drawSplitTitle(
    ui.Canvas canvas,
    Map<String, dynamic> op, {
    required double sx,
    required double sy,
  }) {
    final text = op['text'] as String? ?? '';
    if (text.isEmpty) {
      return;
    }
    final opacity = _num(op['opacity'], 1).clamp(0.0, 1.0);
    if (opacity <= 0.001) {
      return;
    }
    final cx = _num(op['cx'], 540) * sx;
    final cy = _num(op['cy'], 945) * sy;
    final fontSize = _num(op['fontSize'], 164) * sx;
    final weight = _parseFontWeight(op['weight'] ?? 800);
    final family = _resolveFontFamily(op['fontFamily'] as String?);
    final slope = _num(op['slope'], 0.244);
    final splitOffset = _num(op['splitOffset'], 0) * sx;
    final sheenProgress = _num(op['sheenProgress'], -1.0);
    final sheenStrength = _num(op['sheenStrength'], 0.0);
    final shadowStrength = _num(op['shadowStrength'], 0.0).clamp(0.0, 1.0);
    final strokeWidth = _num(op['strokeWidth'], 4) * sx;
    final baseColor = _parseColor(op['color'], 0xFFF3F9FF);

    ui.Paragraph makeParagraph(ui.Paint paint) {
      final pb = ui.ParagraphBuilder(
        ui.ParagraphStyle(
          textAlign: ui.TextAlign.left,
          fontFamily: family,
          fontSize: fontSize,
          fontWeight: weight,
        ),
      );
      pb.pushStyle(
        ui.TextStyle(
          fontFamily: family,
          fontFamilyFallback: _fontFallbacks,
          fontSize: fontSize,
          fontWeight: weight,
          foreground: paint,
        ),
      );
      pb.addText(text);
      final para = pb.build();
      para.layout(const ui.ParagraphConstraints(width: 4000));
      return para;
    }

    // 先测量精确包围尺寸
    final probe = makeParagraph(ui.Paint()..color = baseColor);
    final tw = probe.maxIntrinsicWidth;
    final th = probe.height;
    probe.dispose();

    final originX = cx - tw / 2;
    final originY = cy - th / 2;

    // 构造从上到下微冷金属渐变 + 扫光高光
    final topCol = baseColor.withAlpha((opacity * 255).round());
    final botR = (baseColor.r * (1 - 0.22 * shadowStrength)).clamp(0.0, 1.0);
    final botG = (baseColor.g * (1 - 0.22 * shadowStrength) + 7 / 255 * shadowStrength).clamp(0.0, 1.0);
    final botB = (baseColor.b * (1 - 0.22 * shadowStrength) + 16 / 255 * shadowStrength).clamp(0.0, 1.0);
    final botCol = ui.Color.from(alpha: opacity, red: botR, green: botG, blue: botB);

    final fillShader = ui.Gradient.linear(
      ui.Offset(originX, originY),
      ui.Offset(originX, originY + th),
      [topCol, botCol],
    );

    final fillPaint = ui.Paint()..shader = fillShader;
    final strokePaint = strokeWidth > 0
        ? (ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = strokeWidth * 2
          ..strokeJoin = ui.StrokeJoin.round
          ..isAntiAlias = true
          ..shader = fillShader)
        : null;

    // 扫光叠加画笔
    ui.Paint? sheenPaint;
    if (sheenStrength > 0.005 && sheenProgress > -0.6 && sheenProgress < 1.8) {
      final sweepX = originX + tw * sheenProgress;
      final halfW = math.max(20.0, tw * 0.22);
      sheenPaint = ui.Paint()
        ..blendMode = ui.BlendMode.plus
        ..shader = ui.Gradient.linear(
          ui.Offset(sweepX - halfW, originY - th * 0.3),
          ui.Offset(sweepX + halfW, originY + th * 0.3),
          [
            const ui.Color(0x00FFFFFF),
            ui.Color.fromARGB((sheenStrength * 0.45 * opacity * 255).round(), 220, 240, 255),
            const ui.Color(0x00FFFFFF),
          ],
          const [0.0, 0.5, 1.0],
        );
    }

    final fillPara = makeParagraph(fillPaint);
    final strokePara = strokePaint != null ? makeParagraph(strokePaint) : null;
    final sheenPara = sheenPaint != null ? makeParagraph(sheenPaint) : null;

    try {
      const extent = 4000.0;
      for (final side in const [-1.0, 1.0]) {
        canvas.save();
        // 与 edit.py 一致：上/下半块沿对角线分离 (-side*offset, +side*offset)
        canvas.translate(-side * splitOffset, side * splitOffset);

        // 构造半平面裁剪多边形：axis = (y - cy) + slope * (x - cx); axis * side > 0
        final xL = cx - extent;
        final xR = cx + extent;
        final yL = cy - slope * (xL - cx);
        final yR = cy - slope * (xR - cx);
        final farY = side > 0 ? cy + extent : cy - extent;
        final clip = ui.Path()
          ..moveTo(xL, yL)
          ..lineTo(xR, yR)
          ..lineTo(xR, farY)
          ..lineTo(xL, farY)
          ..close();
        canvas.clipPath(clip);

        if (strokePara != null) {
          canvas.drawParagraph(strokePara, ui.Offset(originX, originY));
        }
        canvas.drawParagraph(fillPara, ui.Offset(originX, originY));
        if (sheenPara != null) {
          canvas.drawParagraph(sheenPara, ui.Offset(originX, originY));
        }
        canvas.restore();
      }
    } finally {
      fillPara.dispose();
      strokePara?.dispose();
      sheenPara?.dispose();
    }
  }

  /// 渲染斜向银蓝剑光 + 拖尾光带 + 飞溅火花 + 闪白高光（加法混合）。
  void _drawEnergySlash(
    ui.Canvas canvas,
    Map<String, dynamic> op,
    double w,
    double h,
  ) {
    final strength = _num(op['strength'], 1.0);
    final cut = _num(op['cut'], 0.0);
    if (strength <= 0.001 && cut <= 0.001) {
      return;
    }
    final glintX = _num(op['glintX'], 0.5);
    final slope = _num(op['slope'], 0.244);
    final centerY = _num(op['centerY'], 0.492);
    final haloColor = _parseColorRgb(
      op['haloColor'],
      const [65 / 255, 151 / 255, 255 / 255],
    );
    final coreColor = _parseColorRgb(
      op['coreColor'],
      const [250 / 255, 245 / 255, 234 / 255],
    );
    final flashColor = _parseColorRgb(
      op['flashColor'],
      const [213 / 255, 227 / 255, 245 / 255],
    );

    final shader = _energySlash!.fragmentShader();
    try {
      shader.getUniformVec2('uSize').set(w, h);
      shader.getUniformFloat('uGlintX').set(glintX);
      shader.getUniformFloat('uSlope').set(slope);
      shader.getUniformFloat('uCenterY').set(centerY);
      shader.getUniformFloat('uStrength').set(strength);
      shader.getUniformFloat('uCut').set(cut);
      shader.getUniformVec3('uHaloColor').set(
        haloColor[0],
        haloColor[1],
        haloColor[2],
      );
      shader.getUniformVec3('uCoreColor').set(
        coreColor[0],
        coreColor[1],
        coreColor[2],
      );
      shader.getUniformVec3('uFlashColor').set(
        flashColor[0],
        flashColor[1],
        flashColor[2],
      );
      canvas.drawRect(
        ui.Rect.fromLTWH(0, 0, w, h),
        ui.Paint()
          ..shader = shader
          ..blendMode = ui.BlendMode.plus,
      );
    } finally {
      shader.dispose();
    }

    // 确定性飞溅火星线条（复刻 edit.py 140 条抗锯齿火花）
    final sparkTime = _num(op['sparkTime'], -1);
    final sparkCount = _num(op['sparkCount'], 140).round().clamp(0, 300);
    if (sparkTime > 0 && sparkCount > 0) {
      final seed = _num(op['seed'], 197).round();
      final rand = _DetRng(seed);
      final sx = w / 540.0;
      final sy = h / 960.0;
      final cyRef = centerY * 960.0;
      final sparkCol = _parseColorRgb(
        op['sparkColor'],
        const [0.66, 0.82, 1.0],
      );
      final paint = ui.Paint()
        ..isAntiAlias = true
        ..strokeCap = ui.StrokeCap.round
        ..strokeWidth = math.max(1.2, 1.6 * sx)
        ..blendMode = ui.BlendMode.plus;

      for (var j = 0; j < sparkCount; j++) {
        var x = rand.range(0, 540);
        var y = cyRef - (x - 270) * slope;
        final dx = rand.range(0, 5);
        final dy = rand.normal() * 4;
        final jitter = rand.range(-1, 2);
        final bright = rand.range(80 / 255, 1.0);
        final age = sparkTime - x * 0.021 - jitter;
        if (age > 0 && age < 20) {
          x += age * dx;
          y += age * dy;
          final fade = (1.0 - age / 20.0) * bright;
          paint.color = ui.Color.from(
            alpha: 1.0,
            red: (sparkCol[0] * fade).clamp(0.0, 1.0),
            green: (sparkCol[1] * fade).clamp(0.0, 1.0),
            blue: (sparkCol[2] * fade).clamp(0.0, 1.0),
          );
          canvas.drawLine(
            ui.Offset(x * sx, y * sy),
            ui.Offset((x + dx * 1.4) * sx, (y + dy * 1.4) * sy),
            paint,
          );
        }
      }
    }
  }

  static final List<String> _fontFallbacks = [
    if (Platform.isMacOS || Platform.isIOS) 'PingFang SC',
    if (Platform.isWindows) 'Microsoft YaHei',
    'LXGWWenKai',
    'Noto Sans CJK SC',
    'sans-serif',
  ];

  static String _resolveFontFamily(String? requested) {
    if (requested != null && requested.trim().isNotEmpty) {
      if (requested == 'sans' || requested == 'system') {
        return Platform.isMacOS || Platform.isIOS ? 'PingFang SC' : 'LXGWWenKai';
      }
      return requested.trim();
    }
    return Platform.isMacOS || Platform.isIOS ? 'PingFang SC' : 'LXGWWenKai';
  }

  static ui.FontWeight _parseFontWeight(Object? raw) {
    final w = raw is num ? raw.round() : 400;
    if (w >= 900) {
      return ui.FontWeight.w900;
    }
    if (w >= 800) {
      return ui.FontWeight.w800;
    }
    if (w >= 700) {
      return ui.FontWeight.w700;
    }
    if (w >= 600) {
      return ui.FontWeight.w600;
    }
    if (w >= 500) {
      return ui.FontWeight.w500;
    }
    if (w >= 400) {
      return ui.FontWeight.w400;
    }
    return ui.FontWeight.w300;
  }

  static ui.TextAlign _parseTextAlign(Object? raw) => switch (raw) {
    'center' => ui.TextAlign.center,
    'right' => ui.TextAlign.right,
    _ => ui.TextAlign.left,
  };

  static ui.BlendMode _parseBlendMode(Object? raw) => switch (raw) {
    'plus' => ui.BlendMode.plus,
    'screen' => ui.BlendMode.screen,
    'multiply' => ui.BlendMode.multiply,
    'overlay' => ui.BlendMode.overlay,
    'lighten' => ui.BlendMode.lighten,
    'src' => ui.BlendMode.src,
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

  static ui.Rect? _scaleRect(ui.Rect? r, double sx, double sy) {
    if (r == null) {
      return null;
    }
    return ui.Rect.fromLTWH(r.left * sx, r.top * sy, r.width * sx, r.height * sy);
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
      // 自动兼容 [0..255] 与 [0..1] 两种写法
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
        if (hex.length == 6) {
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
      } else if (s.startsWith('rgba(') && s.endsWith(')')) {
        final parts = s.substring(5, s.length - 1).split(',');
        if (parts.length == 4) {
          final r = (double.tryParse(parts[0].trim()) ?? 255).round().clamp(0, 255);
          final g = (double.tryParse(parts[1].trim()) ?? 255).round().clamp(0, 255);
          final b = (double.tryParse(parts[2].trim()) ?? 255).round().clamp(0, 255);
          final a = ((double.tryParse(parts[3].trim()) ?? 1.0) * 255).round().clamp(0, 255);
          return ui.Color.fromARGB(a, r, g, b);
        }
      }
    }
    return ui.Color(fallbackArgb);
  }
}

class _DetRng {
  _DetRng(int seed) : _state = (seed == 0 ? 1 : seed) & 0xFFFFFFFF;
  int _state;

  double next() {
    _state = (_state + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = _imul(_state ^ (_state >> 15), 1 | _state);
    t = (t + _imul(t ^ (t >> 7), 61 | t)) ^ t;
    return ((t ^ (t >> 14)) & 0xFFFFFFFF) / 4294967296.0;
  }

  double range(double a, double b) => a + (b - a) * next();

  double normal() {
    final u = math.max(1e-12, next());
    final v = next();
    return math.sqrt(-2.0 * math.log(u)) * math.cos(2.0 * math.pi * v);
  }

  static int _imul(int a, int b) => (a * b) & 0xFFFFFFFF;
}
