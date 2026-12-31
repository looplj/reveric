// 职责: 规范化原视频坐标下的主体选择，并为正反向追踪生成确定的锚点顺序。
// 关联文件:
//   lib/shared/services/tracking/orchestrator.dart
//   third/depth-native/tracking.cpp
List<Map<String, dynamic>> trackingKeys(
  List<Map<String, dynamic>> keys,
  int frames,
) {
  Never invalid() => throw const FormatException(
    'Invalid subject frame, point or bounding box',
  );
  double coordinate(Object? v) {
    if (v is! num || !v.isFinite || v < 0 || v > 1) {
      invalid();
    }
    return v == 0 ? 0.0 : v.toDouble();
  }

  if (keys.isEmpty || keys.length > 512) {
    invalid();
  }
  final seen = <int>{};
  final result = <Map<String, dynamic>>[];
  for (final key in keys) {
    final index = key['frame'];
    if (index is! int ||
        index < 0 ||
        index >= frames ||
        !seen.add(index) ||
        key.keys.any((k) => !const {'frame', 'points', 'box'}.contains(k))) {
      invalid();
    }
    final raw = key['points'] ?? const [];
    if (raw is! List || raw.length > 64) {
      invalid();
    }
    final points = <List<num>>[];
    for (final point in raw) {
      if (point is! List ||
          point.length != 3 ||
          point.last is! int ||
          (point.last != 0 && point.last != 1)) {
        invalid();
      }
      points.add([coordinate(point[0]), coordinate(point[1]), point[2] as int]);
    }
    final box = key['box'];
    List<double>? bounds;
    if (box != null) {
      if (box is! List || box.length != 4) {
        invalid();
      }
      bounds = box.map(coordinate).toList();
      if (bounds[0] >= bounds[2] || bounds[1] >= bounds[3]) {
        invalid();
      }
    } else if (!points.any((p) => p[2] == 1)) {
      invalid();
    }
    result.add({
      'frame': index,
      'box': ?bounds,
      if (points.isNotEmpty) 'points': points,
    });
  }
  return result
    ..sort((a, b) => (a['frame'] as int).compareTo(b['frame'] as int));
}
