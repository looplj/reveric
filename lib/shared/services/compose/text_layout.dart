// 职责: 共享合成文字的原生排版逻辑，向动效脚本提供行、光标与字形位置。
// 关联文件:
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/js_runtime.dart
//   lib/shared/services/compose/text_prelude.dart
//   lib/shared/services/compose/draw_list.dart

import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:characters/characters.dart';

import 'draw_list.dart';

class ComposeTextSpan {
  const ComposeTextSpan({
    required this.text,
    this.color,
    this.backgroundColor,
    this.fontSize,
    this.weight,
    this.fontFamily,
    this.italic,
    this.letterSpacing,
  });

  final String text;
  final ui.Color? color;
  final ui.Color? backgroundColor;
  final double? fontSize;
  final ui.FontWeight? weight;
  final String? fontFamily;
  final bool? italic;
  final double? letterSpacing;
}

class ComposeTextLayout {
  ComposeTextLayout(this.options);

  final Map<String, dynamic> options;
  late final ui.TextAlign align = _parseTextAlign(options['align']);
  late final double? maxWidth = (options['maxWidth'] as num?)?.toDouble();

  double widthOf(ui.Paragraph paragraph) =>
      align != ui.TextAlign.left ? paragraph.width : paragraph.longestLine;

  ui.Paragraph buildParagraph(
    List<ComposeTextSpan> spans, {
    ui.Color baseColor = const ui.Color(0xFFFFFFFF),
    double opacity = 1,
    ui.Paint? overridePaint,
    bool applyBackgrounds = false,
  }) {
    final op = options;
    final fontSize = (op['fontSize'] as num?)?.toDouble() ?? 48.0;
    final weight = parseFontWeight(op['weight']);
    final family = resolveFontFamily(op['fontFamily'] as String?);
    final lineHeight = op['lineHeight'] is num
        ? (op['lineHeight'] as num).toDouble()
        : null;
    final letterSpacing = op['letterSpacing'] is num
        ? (op['letterSpacing'] as num).toDouble()
        : null;
    final maxLines = op['maxLines'] is num
        ? (op['maxLines'] as num).round().clamp(1, 1000)
        : null;
    final ellipsis = op['ellipsis'] is String ? op['ellipsis'] as String : null;
    final italic = op['italic'] == true;
    final pb = ui.ParagraphBuilder(
      ui.ParagraphStyle(
        textAlign: align,
        fontFamily: family,
        fontSize: fontSize,
        fontWeight: weight,
        fontStyle: italic ? ui.FontStyle.italic : ui.FontStyle.normal,
        height: lineHeight,
        maxLines: maxLines,
        ellipsis: ellipsis,
      ),
    );
    for (final span in spans) {
      final spanColor = span.color ?? baseColor;
      final effColor = spanColor.withAlpha(
        ((spanColor.a * opacity).clamp(0.0, 1.0) * 255).round(),
      );
      ui.Paint? bgPaint;
      if (applyBackgrounds && span.backgroundColor != null) {
        final bg = span.backgroundColor!;
        bgPaint = ui.Paint()
          ..color = bg.withAlpha(
            ((bg.a * opacity).clamp(0.0, 1.0) * 255).round(),
          );
      }
      pb.pushStyle(
        ui.TextStyle(
          fontFamily: span.fontFamily ?? family,
          fontFamilyFallback: _fontFallbacks,
          fontSize: span.fontSize ?? fontSize,
          fontWeight: span.weight ?? weight,
          fontStyle: (span.italic ?? italic)
              ? ui.FontStyle.italic
              : ui.FontStyle.normal,
          color: overridePaint == null ? effColor : null,
          foreground: overridePaint,
          background: bgPaint,
          height: lineHeight,
          letterSpacing: span.letterSpacing ?? letterSpacing,
        ),
      );
      pb.addText(span.text);
      pb.pop();
    }
    final para = pb.build();

    para.layout(ui.ParagraphConstraints(width: maxWidth ?? 4000));
    // 居中或右对齐时，段落内部对齐宽度必须与锚点计算宽度相同。
    if (maxWidth == null && align != ui.TextAlign.left) {
      para.layout(
        ui.ParagraphConstraints(width: para.longestLine.ceilToDouble()),
      );
    }
    return para;
  }

  static final List<String> _fontFallbacks = [
    if (Platform.isMacOS || Platform.isIOS) 'PingFang SC',
    if (Platform.isWindows) 'Microsoft YaHei',
    'LXGWWenKai',
    'Noto Sans CJK SC',
    'sans-serif',
  ];

  static String resolveFontFamily(String? requested) {
    if (requested != null && requested.trim().isNotEmpty) {
      if (requested == 'sans' || requested == 'system') {
        return Platform.isMacOS || Platform.isIOS
            ? 'PingFang SC'
            : 'LXGWWenKai';
      }
      return requested.trim();
    }
    return Platform.isMacOS || Platform.isIOS ? 'PingFang SC' : 'LXGWWenKai';
  }

  static ui.FontWeight parseFontWeight(Object? raw) {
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
    'justify' => ui.TextAlign.justify,
    _ => ui.TextAlign.left,
  };
}

/// 坐标相对于段落左上角，索引与 JS 字符串相同，按 UTF-16 计数。
Map<String, dynamic> measureComposeText(
  String text,
  Map<String, dynamic> opts,
) {
  if (text.length > 4096) {
    throw const ComposeException(
      'resource_limit',
      'layoutText supports at most 4096 UTF-16 code units.',
    );
  }
  for (final (key, min, max) in const [
    ('fontSize', 0, 4096),
    ('maxWidth', 1, 65536),
    ('letterSpacing', -4096, 4096),
    ('lineHeight', 0, 100),
    ('maxLines', 1, 1000),
    ('weight', 0, 1000),
  ]) {
    final value = opts[key];
    if (value != null &&
        (value is! num || !value.isFinite || value < min || value > max)) {
      throw ComposeException(
        'invalid_script',
        'layoutText.$key must be a number in $min..$max.',
        details: {'field': key},
      );
    }
  }
  for (final key in const ['fontFamily', 'ellipsis']) {
    final value = opts[key];
    if (value != null && (value is! String || value.length > 256)) {
      throw ComposeException(
        'invalid_script',
        'layoutText.$key must be a string of up to 256 UTF-16 code units.',
        details: {'field': key},
      );
    }
  }
  final layout = ComposeTextLayout(opts);
  final spans = opts['_runs'];
  if (spans is List) {
    if (spans.length > 4096 ||
        spans.any(
          (r) =>
              r is! Map ||
              r['text'] is! String ||
              (r['fontSize'] != null &&
                  (r['fontSize'] is! num ||
                      r['fontSize'] < 0 ||
                      r['fontSize'] > 4096)) ||
              (r['fontFamily'] != null && r['fontFamily'] is! String) ||
              (r['italic'] != null && r['italic'] is! bool) ||
              (r['letterSpacing'] != null && r['letterSpacing'] is! num),
        ) ||
        spans.map((r) => r['text']).join() != text) {
      throw const ComposeException('invalid_script', 'Invalid rich text runs.');
    }
  }
  final paragraph = layout.buildParagraph(
    spans is List
        ? [
            for (final run in spans.whereType<Map>())
              ComposeTextSpan(
                text: run['text'] as String,
                fontSize: (run['fontSize'] as num?)?.toDouble(),
                fontFamily: run['fontFamily'] == null
                    ? null
                    : ComposeTextLayout.resolveFontFamily(
                        run['fontFamily'] as String,
                      ),
                weight: run['weight'] == null
                    ? null
                    : ComposeTextLayout.parseFontWeight(run['weight']),
                italic: run['italic'] as bool?,
                letterSpacing: (run['letterSpacing'] as num?)?.toDouble(),
              ),
          ]
        : [ComposeTextSpan(text: text)],
  );
  try {
    final metrics = paragraph.computeLineMetrics();
    final glyphs = <List<double>>[];
    final carets = <List<double>>[];
    final ends = List<int>.filled(metrics.length, 0);
    var tail = <double>[0, 0, paragraph.height];
    for (var i = 0; i < text.length; i++) {
      final line = paragraph.getLineNumberAt(i);
      if (line != null) {
        ends[line] = i + 1;
      }
      final info = paragraph.getGlyphInfoAt(i);
      if (info == null) {
        // 被省略的字符不占宽度，光标停留在最后可见字形之后。
        carets.add(tail);
        glyphs.add([tail[0], tail[1], 0, 0]);
        continue;
      }
      final rect = info.graphemeClusterLayoutBounds;
      final ltr = info.writingDirection == ui.TextDirection.ltr;
      glyphs.add([rect.left, rect.top, rect.width, rect.height]);
      carets.add([ltr ? rect.left : rect.right, rect.top, rect.height]);
      tail = [ltr ? rect.right : rect.left, rect.top, rect.height];
    }
    final lines = <Map<String, dynamic>>[];
    var start = 0;
    for (final line in metrics) {
      final top = line.baseline - line.ascent;
      final end = ends[line.lineNumber];
      if (end == 0) {
        tail = [line.left, top, line.height];
      }
      lines.add({
        'start': start,
        'end': end == 0 ? start : end,
        'left': line.left,
        'top': top,
        'width': line.width,
        'height': line.height,
        'baseline': line.baseline,
      });
      if (end > 0) {
        start = end;
      }
    }
    carets.add(tail);
    final ranges = <List<int>>[];
    final split = opts['_split'];
    if (split != null) {
      var offset = 0;
      var lastGroup = -1;
      var lastLine = -1;
      for (final cluster in text.characters) {
        final i = offset;
        offset += cluster.length;
        // 打字机按原文计数，空格和没有可见字形的字素也要占一拍。
        if (split == 'typewriter') {
          ranges.add([i, offset]);
          continue;
        }
        final line = paragraph.getLineNumberAt(i);
        if (line == null || cluster.trim().isEmpty || glyphs[i][2] == 0) {
          continue;
        }
        final group = switch (split) {
          'line' => line,
          'word' => paragraph.getWordBoundary(ui.TextPosition(offset: i)).start,
          _ => i,
        };
        if (line != lastLine || group != lastGroup) {
          ranges.add([i, offset]);
        } else {
          ranges.last[1] = offset;
        }
        lastGroup = group;
        lastLine = line;
      }
    }
    return {
      if (split != null) 'ranges': ranges,
      'width': layout.widthOf(paragraph),
      'height': paragraph.height,
      'lines': lines,
      'carets': carets,
      'glyphs': glyphs,
      'truncated': paragraph.didExceedMaxLines,
    };
  } finally {
    paragraph.dispose();
  }
}
