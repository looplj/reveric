// 职责: 沿文档中的折线分配行人往返区间，按弧长和时间采样位置、朝向及步态。
// 关联文件:
//   lib/shared/models/director/sets.dart
//   lib/shared/services/director/navigation.dart
//   lib/shared/services/director/scenery.dart
//   lib/shared/models/director/layout.dart
import 'dart:math' as math;
import 'package:collection/collection.dart';
import '../../models/director/document.dart';
import 'navigation.dart';
import 'sets.dart';

export 'sets.dart' show walkerBody, walkerLeg, walkerHipY, walkerHipOffset;

class _Route {
  final List<FloorPoint> points;
  final distances = <double>[0];
  final StageNavigation navigation;
  _Route(List line, this.navigation)
    : points = [
        for (final p in line)
          ((p[0] as num).toDouble(), (p[1] as num).toDouble()),
      ] {
    for (var i = 1; i < points.length; i++) {
      distances.add(distances.last + floorDistance(points[i - 1], points[i]));
    }
  }

  int _edge(double distance) =>
      lowerBound(distances, distance).clamp(1, points.length - 1);

  ({FloorPoint position, double yaw}) sample(double distance) {
    final i = _edge(distance);
    final a = points[i - 1], b = points[i];
    final dx = b.$1 - a.$1, dz = b.$2 - a.$2;
    final t = (distance - distances[i - 1]) / (distances[i] - distances[i - 1]);
    return (position: (a.$1 + dx * t, a.$2 + dz * t), yaw: math.atan2(dx, dz));
  }

  bool clear(double start, double end) {
    var a = sample(start).position;
    for (var i = _edge(start); i < points.length && distances[i] < end; i++) {
      if (!navigation.clear(a, points[i])) {
        return false;
      }
      a = points[i];
    }
    return navigation.clear(a, sample(end).position);
  }
}

class Walker {
  final int color;
  final _Route _route;
  final double _start, _length, _speed, _phase;
  const Walker._(
    this.color,
    this._route,
    this._start,
    this._length,
    this._speed,
    this._phase,
  );

  ({double x, double y, double z, double yaw, double stride}) pose(
    double seconds,
  ) {
    final distance = seconds * _speed + _phase;
    final progress = distance % (2 * _length);
    final local = math.min(progress, 2 * _length - progress);
    final sample = _route.sample(_start + local);
    // 端点转身时收步，任意拖动播放头仍落在同一姿势。
    final stride =
        .38 *
        math.sin(distance * math.pi / .59) *
        math.min(1.0, math.min(local, _length - local) * 4);
    final turn =
        math.pi *
        (((progress - _length) * 4 + .5).clamp(0, 1) -
            ((progress - 2 * _length) * 4 + .5).clamp(0, 1) +
            (.5 - progress * 4).clamp(0, 1));
    return (
      x: sample.position.$1,
      z: sample.position.$2,
      y: _route.navigation.bridgeHeight(sample.position),
      yaw: sample.yaw + turn,
      stride: stride,
    );
  }
}

List<Walker> buildWalkers(Json world, {List<Json> objects = const []}) {
  final routes = visibleSetItems(
    world,
  ).where((item) => item['kind'] == 'route');
  if (routes.isEmpty) {
    return const [];
  }
  final navigation = StageNavigation(world, objects, radius: .28);
  final random = math.Random(world['seed']);
  const coats = [0x875862, 0x365d83, 0x488576, 0x905c3b, 0x674882];
  final result = <Walker>[];
  for (final route in routes) {
    final path = _Route(route['points'], navigation);
    final count = route['count'] as int? ?? worldRouteCount;
    final spacing = path.distances.last / count;
    final padding = math.min(.32, spacing * .12);
    for (var i = 0; i < count; i++) {
      final start = i * spacing;
      var bestStart = start, bestLength = 0.0;
      // 障碍把行人的区间分开时，只在构建时选择一段可通行的路线。
      void consider(double a, double b, int depth) {
        if (b - a <= bestLength) {
          return;
        }
        if (path.clear(a, b)) {
          bestStart = a;
          bestLength = b - a;
        } else if (depth < 4 && b - a > 2) {
          final mid = (a + b) / 2;
          consider(a, mid, depth + 1);
          consider(mid, b, depth + 1);
        }
      }

      consider(start + padding, start + spacing - padding, 0);
      if (bestLength > 0) {
        result.add(
          Walker._(
            coats[random.nextInt(coats.length)],
            path,
            bestStart,
            bestLength,
            math.min(bestLength, .93 + random.nextDouble() * .55),
            random.nextDouble() * bestLength * 2,
          ),
        );
      }
    }
  }
  return result;
}
