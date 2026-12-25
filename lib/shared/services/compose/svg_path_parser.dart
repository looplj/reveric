// 职责: 解析 SVG 路径语法与结构化路径指令为 dart:ui Path，并支持按比例截取路径生长动画（trimStart/trimEnd）。
// 关联文件:
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/draw_list.dart

import 'dart:math' as math;
import 'dart:ui' as ui;

/// 将 SVG path 字符串或指令数组解析为 `ui.Path`。
ui.Path parseComposePath(Object? raw, {Object? fillType}) {
  final path = ui.Path();
  if (fillType == 'evenOdd') {
    path.fillType = ui.PathFillType.evenOdd;
  }
  if (raw is String && raw.isNotEmpty) {
    _parseSvgPathString(raw, path);
  } else if (raw is List) {
    _parseCommandList(raw, path);
  }
  return path;
}

/// 按归一化进度 `[trimStart, trimEnd]`（0..1）截取路径片段，支持多子轮廓。
ui.Path trimComposePath(ui.Path source, double trimStart, double trimEnd) {
  final start = trimStart.clamp(0.0, 1.0);
  final end = trimEnd.clamp(0.0, 1.0);
  if (start <= 0.0001 && end >= 0.9999) {
    return source;
  }
  if (end <= start + 0.00001) {
    return ui.Path();
  }
  final metrics = source.computeMetrics(forceClosed: false).toList(growable: false);
  if (metrics.isEmpty) {
    return ui.Path();
  }
  var totalLength = 0.0;
  for (final metric in metrics) {
    totalLength += metric.length;
  }
  if (totalLength <= 0.0) {
    return ui.Path();
  }
  final targetStart = totalLength * start;
  final targetEnd = totalLength * end;
  final out = ui.Path()..fillType = source.fillType;
  var cursor = 0.0;
  for (final metric in metrics) {
    final len = metric.length;
    final segStart = math.max(0.0, targetStart - cursor);
    final segEnd = math.min(len, targetEnd - cursor);
    if (segEnd > segStart) {
      out.addPath(
        metric.extractPath(segStart, segEnd, startWithMoveTo: true),
        ui.Offset.zero,
      );
    }
    cursor += len;
    if (cursor >= targetEnd) {
      break;
    }
  }
  return out;
}

void _parseCommandList(List<dynamic> commands, ui.Path path) {
  for (final item in commands) {
    if (item is! List || item.isEmpty) {
      continue;
    }
    final cmd = item[0];
    if (cmd is! String || cmd.isEmpty) {
      continue;
    }
    double n(int i) =>
        i < item.length && item[i] is num ? (item[i] as num).toDouble() : 0.0;
    switch (cmd) {
      case 'M':
        path.moveTo(n(1), n(2));
      case 'm':
        path.relativeMoveTo(n(1), n(2));
      case 'L':
        path.lineTo(n(1), n(2));
      case 'l':
        path.relativeLineTo(n(1), n(2));
      case 'Q':
        path.quadraticBezierTo(n(1), n(2), n(3), n(4));
      case 'q':
        path.relativeQuadraticBezierTo(n(1), n(2), n(3), n(4));
      case 'C':
        path.cubicTo(n(1), n(2), n(3), n(4), n(5), n(6));
      case 'c':
        path.relativeCubicTo(n(1), n(2), n(3), n(4), n(5), n(6));
      case 'A':
        path.arcToPoint(
          ui.Offset(n(6), n(7)),
          radius: ui.Radius.elliptical(n(1), n(2)),
          rotation: n(3),
          largeArc: n(4) != 0,
          clockwise: n(5) != 0,
        );
      case 'a':
        path.relativeArcToPoint(
          ui.Offset(n(6), n(7)),
          radius: ui.Radius.elliptical(n(1), n(2)),
          rotation: n(3),
          largeArc: n(4) != 0,
          clockwise: n(5) != 0,
        );
      case 'Z' || 'z':
        path.close();
    }
  }
}

void _parseSvgPathString(String d, ui.Path path) {
  final scanner = _SvgPathScanner(d);
  var curX = 0.0;
  var curY = 0.0;
  var startX = 0.0;
  var startY = 0.0;
  var lastCtrlX = 0.0;
  var lastCtrlY = 0.0;
  var lastCmd = '';
  var cmd = '';

  while (scanner.skipSeparators()) {
    if (scanner.isCommandChar()) {
      cmd = scanner.readCommand();
    } else if (cmd.isEmpty) {
      break;
    } else if (cmd == 'M') {
      cmd = 'L';
    } else if (cmd == 'm') {
      cmd = 'l';
    }

    switch (cmd) {
      case 'M' || 'm':
        final x = scanner.readNumber();
        final y = scanner.readNumber();
        if (x == null || y == null) {
          return;
        }
        if (cmd == 'm') {
          curX += x;
          curY += y;
        } else {
          curX = x;
          curY = y;
        }
        startX = curX;
        startY = curY;
        path.moveTo(curX, curY);
        lastCmd = cmd;
      case 'L' || 'l':
        final x = scanner.readNumber();
        final y = scanner.readNumber();
        if (x == null || y == null) {
          return;
        }
        if (cmd == 'l') {
          curX += x;
          curY += y;
        } else {
          curX = x;
          curY = y;
        }
        path.lineTo(curX, curY);
        lastCmd = cmd;
      case 'H' || 'h':
        final x = scanner.readNumber();
        if (x == null) {
          return;
        }
        curX = cmd == 'h' ? curX + x : x;
        path.lineTo(curX, curY);
        lastCmd = cmd;
      case 'V' || 'v':
        final y = scanner.readNumber();
        if (y == null) {
          return;
        }
        curY = cmd == 'v' ? curY + y : y;
        path.lineTo(curX, curY);
        lastCmd = cmd;
      case 'Q' || 'q':
        final cx = scanner.readNumber();
        final cy = scanner.readNumber();
        final x = scanner.readNumber();
        final y = scanner.readNumber();
        if (cx == null || cy == null || x == null || y == null) {
          return;
        }
        final absCx = cmd == 'q' ? curX + cx : cx;
        final absCy = cmd == 'q' ? curY + cy : cy;
        final absX = cmd == 'q' ? curX + x : x;
        final absY = cmd == 'q' ? curY + y : y;
        path.quadraticBezierTo(absCx, absCy, absX, absY);
        lastCtrlX = absCx;
        lastCtrlY = absCy;
        curX = absX;
        curY = absY;
        lastCmd = cmd;
      case 'T' || 't':
        final x = scanner.readNumber();
        final y = scanner.readNumber();
        if (x == null || y == null) {
          return;
        }
        final reflect =
            lastCmd == 'Q' || lastCmd == 'q' || lastCmd == 'T' || lastCmd == 't';
        final absCx = reflect ? 2 * curX - lastCtrlX : curX;
        final absCy = reflect ? 2 * curY - lastCtrlY : curY;
        final absX = cmd == 't' ? curX + x : x;
        final absY = cmd == 't' ? curY + y : y;
        path.quadraticBezierTo(absCx, absCy, absX, absY);
        lastCtrlX = absCx;
        lastCtrlY = absCy;
        curX = absX;
        curY = absY;
        lastCmd = cmd;
      case 'C' || 'c':
        final x1 = scanner.readNumber();
        final y1 = scanner.readNumber();
        final x2 = scanner.readNumber();
        final y2 = scanner.readNumber();
        final x = scanner.readNumber();
        final y = scanner.readNumber();
        if (x1 == null ||
            y1 == null ||
            x2 == null ||
            y2 == null ||
            x == null ||
            y == null) {
          return;
        }
        final absX1 = cmd == 'c' ? curX + x1 : x1;
        final absY1 = cmd == 'c' ? curY + y1 : y1;
        final absX2 = cmd == 'c' ? curX + x2 : x2;
        final absY2 = cmd == 'c' ? curY + y2 : y2;
        final absX = cmd == 'c' ? curX + x : x;
        final absY = cmd == 'c' ? curY + y : y;
        path.cubicTo(absX1, absY1, absX2, absY2, absX, absY);
        lastCtrlX = absX2;
        lastCtrlY = absY2;
        curX = absX;
        curY = absY;
        lastCmd = cmd;
      case 'S' || 's':
        final x2 = scanner.readNumber();
        final y2 = scanner.readNumber();
        final x = scanner.readNumber();
        final y = scanner.readNumber();
        if (x2 == null || y2 == null || x == null || y == null) {
          return;
        }
        final reflect =
            lastCmd == 'C' || lastCmd == 'c' || lastCmd == 'S' || lastCmd == 's';
        final absX1 = reflect ? 2 * curX - lastCtrlX : curX;
        final absY1 = reflect ? 2 * curY - lastCtrlY : curY;
        final absX2 = cmd == 's' ? curX + x2 : x2;
        final absY2 = cmd == 's' ? curY + y2 : y2;
        final absX = cmd == 's' ? curX + x : x;
        final absY = cmd == 's' ? curY + y : y;
        path.cubicTo(absX1, absY1, absX2, absY2, absX, absY);
        lastCtrlX = absX2;
        lastCtrlY = absY2;
        curX = absX;
        curY = absY;
        lastCmd = cmd;
      case 'A' || 'a':
        final rx = scanner.readNumber();
        final ry = scanner.readNumber();
        final rot = scanner.readNumber();
        final largeArc = scanner.readFlag();
        final sweep = scanner.readFlag();
        final x = scanner.readNumber();
        final y = scanner.readNumber();
        if (rx == null ||
            ry == null ||
            rot == null ||
            largeArc == null ||
            sweep == null ||
            x == null ||
            y == null) {
          return;
        }
        final absX = cmd == 'a' ? curX + x : x;
        final absY = cmd == 'a' ? curY + y : y;
        path.arcToPoint(
          ui.Offset(absX, absY),
          radius: ui.Radius.elliptical(rx.abs(), ry.abs()),
          rotation: rot,
          largeArc: largeArc,
          clockwise: sweep,
        );
        curX = absX;
        curY = absY;
        lastCmd = cmd;
      case 'Z' || 'z':
        path.close();
        curX = startX;
        curY = startY;
        lastCmd = cmd;
        cmd = '';
      default:
        return;
    }
  }
}

class _SvgPathScanner {
  _SvgPathScanner(this.source);

  final String source;
  int _pos = 0;

  bool skipSeparators() {
    while (_pos < source.length) {
      final code = source.codeUnitAt(_pos);
      if (code == 0x20 ||
          code == 0x09 ||
          code == 0x0A ||
          code == 0x0D ||
          code == 0x2C) {
        _pos++;
      } else {
        return true;
      }
    }
    return false;
  }

  bool isCommandChar() {
    if (_pos >= source.length) {
      return false;
    }
    final ch = source.codeUnitAt(_pos);
    return (ch >= 0x41 && ch <= 0x5A) || (ch >= 0x61 && ch <= 0x7A);
  }

  String readCommand() => source[_pos++];

  bool? readFlag() {
    if (!skipSeparators()) {
      return null;
    }
    final ch = source.codeUnitAt(_pos);
    if (ch == 0x30) {
      _pos++;
      return false;
    }
    if (ch == 0x31) {
      _pos++;
      return true;
    }
    return null;
  }

  double? readNumber() {
    if (!skipSeparators()) {
      return null;
    }
    final start = _pos;
    if (_pos < source.length &&
        (source.codeUnitAt(_pos) == 0x2B || source.codeUnitAt(_pos) == 0x2D)) {
      _pos++;
    }
    var hasDigit = false;
    while (_pos < source.length && _isDigit(source.codeUnitAt(_pos))) {
      hasDigit = true;
      _pos++;
    }
    if (_pos < source.length && source.codeUnitAt(_pos) == 0x2E) {
      _pos++;
      while (_pos < source.length && _isDigit(source.codeUnitAt(_pos))) {
        hasDigit = true;
        _pos++;
      }
    }
    if (!hasDigit) {
      _pos = start;
      return null;
    }
    if (_pos < source.length &&
        (source.codeUnitAt(_pos) == 0x65 || source.codeUnitAt(_pos) == 0x45)) {
      final expStart = _pos;
      _pos++;
      if (_pos < source.length &&
          (source.codeUnitAt(_pos) == 0x2B || source.codeUnitAt(_pos) == 0x2D)) {
        _pos++;
      }
      var hasExpDigit = false;
      while (_pos < source.length && _isDigit(source.codeUnitAt(_pos))) {
        hasExpDigit = true;
        _pos++;
      }
      if (!hasExpDigit) {
        _pos = expStart;
      }
    }
    return double.tryParse(source.substring(start, _pos));
  }

  static bool _isDigit(int code) => code >= 0x30 && code <= 0x39;
}
