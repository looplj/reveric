// 职责: 用采样帧的色彩与空间分布选择覆盖视频内容的概览画面。
// 关联文件:
//   lib/shared/services/ai/media/video.dart
//   lib/shared/services/production/contact_sheet.dart
part of 'video.dart';

class _Fingerprint {
  static const _columns = 16, _rows = 9;
  final _grid = Uint8List(_columns * _rows * 3);
  final _colors = Uint16List(64);

  // 只惩罚极端曝光，不以纹理多少判断人物或背景的清晰度。
  bool get clipped => _grid.every((v) => v < 12) || _grid.every((v) => v > 243);

  _Fingerprint(Uint8List rgb) {
    var cell = 0;
    for (var row = 0; row < _rows; row++) {
      final top = (row * _height / _rows).round();
      final bottom = ((row + 1) * _height / _rows).round();
      for (var col = 0; col < _columns; col++) {
        final left = col * _width ~/ _columns;
        final right = (col + 1) * _width ~/ _columns;
        var red = 0, green = 0, blue = 0;
        for (var y = top; y < bottom; y++) {
          var p = (y * _width + left) * 3;
          for (var x = left; x < right; x++) {
            final r = rgb[p++], g = rgb[p++], b = rgb[p++];
            red += r;
            green += g;
            blue += b;
            _colors[(r >> 6) * 16 + (g >> 6) * 4 + (b >> 6)]++;
          }
        }
        final pixels = (bottom - top) * (right - left);
        _grid[cell++] = (red / pixels).round();
        _grid[cell++] = (green / pixels).round();
        _grid[cell++] = (blue / pixels).round();
      }
    }
  }

  double colorDistance(_Fingerprint other) {
    var total = 0;
    for (var i = 0; i < _colors.length; i++) {
      total += (_colors[i] - other._colors[i]).abs();
    }
    return total / (2 * _width * _height);
  }

  double distance(_Fingerprint other) {
    var total = 0;
    for (var i = 0; i < _grid.length; i++) {
      total += (_grid[i] - other._grid[i]).abs();
    }
    final spatial = total / (_grid.length * 255);
    // 细微亮度波动跨过量化边界时，直方图差异会被放大。
    return (spatial + math.min(colorDistance(other), 4 * spatial)) / 2;
  }
}

Map<int, String> _selectOverview(
  List<int> pts,
  List<_Fingerprint> frames,
  Map<int, _Change> changes,
  Set<int> cuts,
  int durationMs,
) {
  final count = pts.length;
  // 每 5 秒增加一个采样步长，短片至少 125ms，长片至多 500ms。
  final gapUs = (durationMs ~/ 5000).clamp(1, 4) * _stepUs;
  final selected = <int, String>{0: 'first'};
  if (pts.last - pts.first >= gapUs) {
    selected[count - 1] = 'last';
  }
  if (count <= 2 || changes.isEmpty) {
    return selected;
  }

  // 最多 480 帧。每对指纹只比较一次，矩阵约 900 KiB。
  final distances = List.generate(count, (_) => Float32List(count));
  final distribution = Uint32List(256);
  for (var i = 0; i < count; i++) {
    for (var j = 0; j < i; j++) {
      final d = frames[i].distance(frames[j]);
      distances[i][j] = distances[j][i] = d;
      distribution[(d * 255).round()]++;
    }
  }
  // 以帧间差异的上四分位数封顶，避免一次闪光或爆炸占走多个名额。
  final pairs = count * (count - 1) ~/ 2;
  var remaining = (pairs * 0.75).ceil();
  var bin = 0;
  while (remaining > distribution[bin]) {
    remaining -= distribution[bin++];
  }
  final nearest = Float64List(count)
    ..fillRange(0, count, math.max(0.04, bin / 255));
  final candidates = <int>{for (var i = 1; i < count - 1; i++) i};
  // 只给突发、集中的局部变化加分，避免连续对话时每次嘴部动作都占一格。
  final localChanges = <int>{
    for (final MapEntry(key: i, value: delta) in changes.entries)
      if (delta.ratio < 0.15 &&
          delta.local > 0.3 &&
          delta.local > 3 * delta.global &&
          delta.local > 2 * (changes[i - 1]?.local ?? 0))
        i,
  };
  final flashes = <int>{
    for (final i in candidates)
      if (frames[i].clipped &&
          distances[i][i - 1] > 0.1 &&
          distances[i][i + 1] > 0.1)
        i,
  };
  void cover(int index) {
    final row = distances[index];
    for (var i = 0; i < count; i++) {
      nearest[i] = math.min(nearest[i], row[i]);
    }
    // 以真实时间戳约束所有候选，包括切点两侧和首尾附近的画面。
    candidates.removeWhere((i) => (pts[i] - pts[index]).abs() < gapUs);
  }

  for (final index in selected.keys) {
    cover(index);
  }
  while (selected.length < contactSheetMaxFrames) {
    var best = -1, bestGain = 0.0;
    for (final i in candidates) {
      final local = localChanges.contains(i);
      // 变化集中在少数分块时，允许短暂的字幕、表情等细节独立入选。
      if (nearest[i] < (local ? 0.005 : 0.02)) {
        continue;
      }
      var gain = local ? nearest[i] : 0.0;
      final row = distances[i];
      for (var j = 0; j < count; j++) {
        if (row[j] < nearest[j]) {
          gain += nearest[j] - row[j];
        }
      }
      if (flashes.contains(i)) {
        gain *= 0.25;
      }
      if (gain > bestGain) {
        best = i;
        bestGain = gain;
      }
    }
    if (best < 0) {
      break;
    }
    selected[best] = cuts.contains(best)
        ? 'after_cut'
        : cuts.contains(best + 1)
        ? 'before_cut'
        : localChanges.contains(best)
        ? 'local_change'
        : 'motion';
    cover(best);
  }
  return selected;
}
