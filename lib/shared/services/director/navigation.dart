// 职责: 按演员占地扩张场景和道具的障碍，规划地面可见折线。
// 关联文件:
//   lib/shared/services/director/sets.dart
//   lib/shared/services/director/performance.dart
//   lib/shared/services/director/walkers.dart
//   lib/shared/models/director/prop_catalog.dart
import 'dart:math' as math;
import 'package:collection/collection.dart';
import '../../models/director/prop_catalog.dart';
import '../../models/director/sampling.dart';
import 'sets.dart';

typedef FloorPoint = (double, double);

double floorDistance(FloorPoint a, FloorPoint b) =>
    math.sqrt(math.pow(a.$1 - b.$1, 2) + math.pow(a.$2 - b.$2, 2));

/// 以几何中心、底面半长和半宽及局部 X 轴定义障碍。对角线墙按墙的朝向计算，
/// 不用整块轴对齐外框阻断墙边的可行走区域。
extension on SetObstacle {
  double get w => halfWidth;
  double get d => halfDepth;

  (double, double)? clip(FloorPoint from, FloorPoint to) {
    final dx = from.$1 - x, dz = from.$2 - z;
    final ex = to.$1 - from.$1, ez = to.$2 - from.$2;
    double lo = 0, hi = 1;
    bool axis(double p, double delta, double r) {
      if (delta.abs() < 1e-10) {
        return p.abs() <= r;
      }
      final a = (-r - p) / delta, b = (r - p) / delta;
      lo = math.max(lo, math.min(a, b));
      hi = math.min(hi, math.max(a, b));
      return lo <= hi;
    }

    return axis(dx * u + dz * v, ex * u + ez * v, w) &&
            axis(dz * u - dx * v, ez * u - ex * v, d)
        ? (lo, hi)
        : null;
  }

  Iterable<FloorPoint> get corners sync* {
    for (final a in [-w - .02, w + .02]) {
      for (final b in [-d - .02, d + .02]) {
        yield (x + a * u - b * v, z + a * v + b * u);
      }
    }
  }
}

class StageNavigation {
  final _boxes = <SetObstacle>[];
  final _bridges = <SetObstacle>[];
  final double radius;
  StageNavigation(
    Map<String, dynamic>? world,
    List<Map<String, dynamic>> objects, {
    this.radius = .36,
    double ground = 0,
    double height = 1.85,
    double floor = .04,
    bool includeWater = true,
    FloorPoint? origin,
  }) {
    if (world != null) {
      for (final b in setObstacles(
        world,
        height: height,
        floor: floor,
        includeWater: includeWater,
      )) {
        if (b.surface == 'bridge' && b.halfDepth > radius) {
          _bridges.add(b);
          continue;
        }
        _boxes.add(
          SetObstacle(
            b.x,
            b.z,
            b.halfWidth + radius,
            b.halfDepth + radius,
            b.u,
            b.v,
            b.surface,
          ),
        );
      }
    }
    final baseGround = origin == null ? ground : groundLevel(origin, ground);
    for (final object in objects) {
      if (object['kind'] != 'prop' || object['visible'] != true) {
        continue;
      }
      final List<double> low, high;
      if (object['local_size_m'] case final List size) {
        low = [-size[0] / 2, 0, -size[2] / 2];
        high = [size[0] / 2, (size[1] as num).toDouble(), size[2] / 2];
      } else {
        final prop = propByGeometry(object['geometry_key'])!;
        low = prop.minimum;
        high = prop.maximum;
      }
      final points = [
        for (final x in [low[0], high[0]])
          for (final y in [low[1], high[1]])
            for (final z in [low[2], high[2]])
              objectWorldPoint(object, [x, y, z]),
      ];
      double min(int i) => points.map((p) => p[i]).reduce(math.min);
      double max(int i) => points.map((p) => p[i]).reduce(math.max);
      final centerX = (min(0) + max(0)) / 2;
      final centerZ = (min(2) + max(2)) / 2;
      final localGround = baseGround + bridgeHeight((centerX, centerZ));
      if (max(1) <= localGround + floor || min(1) >= localGround + height) {
        continue;
      }
      _boxes.add(
        SetObstacle(
          centerX,
          centerZ,
          (max(0) - min(0)) / 2 + radius,
          (max(2) - min(2)) / 2 + radius,
        ),
      );
    }
  }

  bool _blocks(SetObstacle obstacle, FloorPoint from, FloorPoint to) {
    final hit = obstacle.clip(from, to);
    if (hit == null) {
      return false;
    }
    if (obstacle.surface == 'water') {
      // 只有涉水线段全部位于同一桥面的有效宽度，才准许通行。
      for (final bridge in _bridges) {
        final deck = SetObstacle(
          bridge.x,
          bridge.z,
          bridge.w + radius,
          bridge.d - radius,
          bridge.u,
          bridge.v,
        );
        final span = deck.clip(from, to);
        if (span != null &&
            span.$1 <= hit.$1 + 1e-8 &&
            span.$2 >= hit.$2 - 1e-8) {
          return false;
        }
      }
    }
    return true;
  }

  bool clear(FloorPoint a, FloorPoint b) =>
      !_boxes.any((o) => _blocks(o, a, b));

  double bridgeHeight(FloorPoint p) {
    var y = 0.0;
    for (final bridge in _bridges) {
      if (bridge.clip(p, p) != null) {
        final x = (p.$1 - bridge.x) * bridge.u + (p.$2 - bridge.z) * bridge.v;
        y = math.max(y, bridgeElevation(x, bridge.w));
      }
    }
    return y;
  }

  // 手工站位可能低于桥面。保留起点，但不会把桥面高度从岸上再扣除一次。
  double groundLevel(FloorPoint point, double y) =>
      y < 0 ? y : math.max(0.0, y - bridgeHeight(point));

  // 主角路径存为普通三维关键点，与近景桥面采用同一分段。
  List<List<double>> groundPath(List<FloorPoint> path, {double ground = 0}) {
    final points = <List<double>>[
      [path.first.$1, ground, path.first.$2],
    ];
    final base = groundLevel(path.first, ground);
    void add(FloorPoint p) {
      points.add([p.$1, base + bridgeHeight(p), p.$2]);
    }

    for (var i = 1; i < path.length; i++) {
      final a = path[i - 1], b = path[i];
      final dx = b.$1 - a.$1, dz = b.$2 - a.$2;
      final breaks = <double>{};
      for (final bridge in _bridges) {
        final span = bridge.clip(a, b);
        if (span == null) {
          continue;
        }
        final along = dx * bridge.u + dz * bridge.v;
        if (along.abs() < 1e-9) {
          continue;
        }
        final start =
            (a.$1 - bridge.x) * bridge.u + (a.$2 - bridge.z) * bridge.v;
        for (var k = -7; k <= 7; k++) {
          final t = (bridge.w * k / 7 - start) / along;
          if (t > 1e-8 &&
              t < 1 - 1e-8 &&
              t >= span.$1 - 1e-8 &&
              t <= span.$2 + 1e-8) {
            breaks.add(t);
          }
        }
      }
      for (final t in breaks.toList()..sort()) {
        add((a.$1 + dx * t, a.$2 + dz * t));
      }
      add(b);
    }
    return points;
  }

  // 逐次加入阻断当前最短路线的障碍边角。直线可见时无需构建整座城的可见图。
  List<FloorPoint>? route(FloorPoint from, FloorPoint to) {
    if (!clear(from, from) || !clear(to, to)) {
      return null;
    }
    final known = <SetObstacle>{};
    final points = {from, to};
    while (true) {
      final path = _shortestPath(from, to, points, known);
      if (path == null) {
        return null;
      }
      var changed = false;
      for (var i = 1; i < path.length; i++) {
        for (final box in _boxes) {
          if (!known.contains(box) && _blocks(box, path[i - 1], path[i])) {
            known.add(box);
            points.addAll(box.corners);
            if (box.surface == 'water') {
              for (final bridge in _bridges) {
                for (final d in [-1.0, 1.0]) {
                  final offset = d * (bridge.w + radius + .02);
                  points.add((
                    bridge.x + bridge.u * offset,
                    bridge.z + bridge.v * offset,
                  ));
                }
              }
            }
            changed = true;
          }
        }
      }
      if (!changed) {
        return path;
      }
    }
  }

  List<FloorPoint>? _shortestPath(
    FloorPoint from,
    FloorPoint to,
    Set<FloorPoint> points,
    Set<SetObstacle> obstacles,
  ) {
    final open = PriorityQueue<(double, FloorPoint)>(
      (a, b) => a.$1.compareTo(b.$1),
    );
    final distance = {from: 0.0};
    final previous = <FloorPoint, FloorPoint>{};
    final visited = <FloorPoint>{};
    open.add((0, from));
    while (open.isNotEmpty) {
      final p = open.removeFirst().$2;
      if (p == to) {
        final path = [p];
        while (path.last != from) {
          path.add(previous[path.last]!);
        }
        return path.reversed.toList();
      }
      if (!visited.add(p)) {
        continue;
      }
      for (final q in points) {
        if (visited.contains(q)) {
          continue;
        }
        final candidate = distance[p]! + floorDistance(p, q);
        if (candidate >= (distance[q] ?? double.infinity) ||
            obstacles.any((b) => _blocks(b, p, q))) {
          continue;
        }
        previous[q] = p;
        distance[q] = candidate;
        open.add((candidate + floorDistance(q, to), q));
      }
    }
    return null;
  }
}
