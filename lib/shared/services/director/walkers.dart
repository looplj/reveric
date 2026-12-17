// 职责: 为街道两侧的轻量行人分配不穿障碍的巡游区间，按时间直接采样步态。
// 关联文件:
//   lib/shared/services/director/sets.dart
//   lib/shared/services/director/navigation.dart
//   lib/shared/services/director/scenery.dart
import 'dart:math' as math;
import 'navigation.dart';

export 'sets.dart' show walkerBody, walkerLeg, walkerHipY, walkerHipOffset;

class Walker {
  final int color;
  final double _x, _start, _length, _speed, _phase;
  const Walker._(
    this.color,
    this._x,
    this._start,
    this._length,
    this._speed,
    this._phase,
  );

  ({double x, double z, double yaw, double stride}) pose(double seconds) {
    final distance = seconds * _speed + _phase;
    final progress = distance % (2 * _length);
    final z = math.min(progress, 2 * _length - progress);
    // 端点转身时收步，任意拖动播放头仍落在同一姿势。
    final stride =
        .38 *
        math.sin(distance * math.pi / .59) *
        math.min(1.0, math.min(z, _length - z) * 4);
    final yaw =
        math.pi *
        (((progress - _length) * 4 + .5).clamp(0, 1) -
            ((progress - 2 * _length) * 4 + .5).clamp(0, 1) +
            (.5 - progress * 4).clamp(0, 1));
    return (x: _x, z: _start + z, yaw: yaw, stride: stride);
  }
}

List<Walker> buildWalkers(
  Map<String, dynamic> world, {
  List<Map<String, dynamic>> objects = const [],
}) {
  if (world['crowd'] != true) {
    return const [];
  }
  final navigation = StageNavigation(world, objects, radius: .28);
  final random = math.Random(world['seed']);
  final temple = world['template'] == 'temple';
  final first = temple ? -15.0 : -31.5;
  final spacing = temple ? 6.0 : 9.0;
  const coats = [0x875862, 0x365d83, 0x488576, 0x905c3b, 0x674882];
  final result = <Walker>[];
  // 两侧各七段，不挤占中心演员走位。只在构建时截取最长可通行区间，
  // 没有足够空间的路段不安排人。每帧无碰撞遍历和寻路。
  for (final x in [-2.06, 2.06]) {
    for (var i = 0; i < 7; i++) {
      final start = first + i * spacing;
      var bestStart = start, bestLength = 0.0;
      void consider(double a, double b) {
        if (b - a <= bestLength || b - a < 1.5) {
          return;
        }
        if (navigation.clear((x, a), (x, b))) {
          bestStart = a;
          bestLength = b - a;
          return;
        }
        final mid = (a + b) / 2;
        consider(a, mid);
        consider(mid, b);
      }

      consider(start + .4, start + spacing - .4);
      if (bestLength > 0) {
        result.add(
          Walker._(
            coats[random.nextInt(coats.length)],
            x,
            bestStart,
            bestLength,
            .93 + random.nextDouble() * .55,
            random.nextDouble() * bestLength * 2,
          ),
        );
      }
    }
  }
  return result;
}
