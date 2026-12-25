// 职责: 在有界帧窗检查指定道具和骨骼代理的接触，报告最短间隙与世界坐标。
// 关联文件:
//   lib/shared/services/ai/stagings_run_command_handler.dart
//   lib/shared/models/director/sampling.dart
//   lib/shared/models/director/prop_catalog.dart
//   lib/shared/models/director/rig.dart
import 'dart:math' as math;
import 'package:vector_math/vector_math_64.dart' show Vector3;
import '../../models/director/document.dart';
import '../../models/director/prop_catalog.dart';
import '../../models/director/properties.dart' show objectPositionLimit;
import '../../models/director/rig.dart';
import '../../models/director/sampling.dart';

const _maxChecks = 12, _maxSide = 12, _maxSamples = 256;
const _defaultSide = 2, _defaultTolerance = .05;
const contactSpec = {
  'checks': {
    'minItems': 1,
    'maxItems': _maxChecks,
    'required': ['from', 'to', 'frame'],
    'endpoint': [
      {
        'object_id': 'prop id',
        'part': 'surface (default) or blade (dagger, sword, saber)',
      },
      {
        'actor_id': 'actor id',
        'bone': humanoidBones,
        'offset': 'optional bone-local xyz meters before actor scale',
      },
    ],
    'frame': 'integer in 0..duration_frames',
    'before': {'default': _defaultSide, 'minimum': 0, 'maximum': _maxSide},
    'after': {'default': _defaultSide, 'minimum': 0, 'maximum': _maxSide},
    'tolerance_m': {
      'default': _defaultTolerance,
      'minimum': 0,
      'maximum': objectPositionLimit,
    },
  },
  'method':
      'Visible proxy samples, including subframes. Oriented bounds for solid props or blade only. Joint anchors are points. No mesh, physics or camera visibility test.',
  'max_samples_per_check': _maxSamples,
  'status': ['on_time', 'early', 'late', 'miss', 'unconfirmed'],
};

Json inspectContacts(DirectorDocument document, dynamic checks) {
  if (checks is! List || checks.isEmpty || checks.length > _maxChecks) {
    invalid('checks', 'expected_1_to_${_maxChecks}_checks');
  }
  final objects = {
    for (final obj in document.objects) obj['id'] as String: obj,
  };
  final plan = animationPlan(document);
  return {
    'method': 'sampled_proxies',
    'checks': [
      for (final (index, check) in checks.indexed)
        _check(plan, objects, check, 'checks[$index]'),
    ],
  };
}

Json _check(
  AnimationPlan plan,
  Map<String, Json> objects,
  dynamic check,
  String path,
) {
  exactFields(
    check,
    path,
    'from to frame',
    optional: 'before after tolerance_m',
  );
  final from = _Probe.parse(objects, check['from'], '$path.from');
  final to = _Probe.parse(objects, check['to'], '$path.to');
  if (from.id == to.id && from.bone == to.bone) {
    invalid('$path.to', 'same_endpoint');
  }
  final end = plan.document.durationFrames;
  final frame = number(
    check['frame'],
    '$path.frame',
    0,
    end,
    integer: true,
  ).toInt();
  int side(String key) => check.containsKey(key)
      ? number(check[key], '$path.$key', 0, _maxSide, integer: true).toInt()
      : _defaultSide;
  final startFrame = math.max(0, frame - side('before'));
  final endFrame = math.min(end, frame + side('after'));
  final tolerance = check.containsKey('tolerance_m')
      ? number(
          check['tolerance_m'],
          '$path.tolerance_m',
          0,
          objectPositionLimit,
        ).toDouble()
      : _defaultTolerance;
  final scan = _Scan(plan, from, to, frame, tolerance);
  return scan.run(startFrame, endFrame);
}

class _Probe {
  final String id;
  final String? bone;
  final String shape;
  final List offset;
  final Vector3? low, high;

  _Probe(
    this.id,
    this.shape, {
    this.bone,
    this.low,
    this.high,
    this.offset = const [0, 0, 0],
  });

  factory _Probe.parse(Map<String, Json> objects, dynamic value, String path) {
    if (value is! Json) {
      invalid(path, 'expected_object');
    }
    if (value.containsKey('actor_id')) {
      exactFields(value, path, 'actor_id bone', optional: 'offset');
      final id = value['actor_id'];
      if (objects[id]?['kind'] != 'actor') {
        invalid('$path.actor_id', 'actor_required');
      }
      choice(value['bone'], '$path.bone', humanoidBones);
      final offset = value.containsKey('offset')
          ? value['offset']
          : const [0, 0, 0];
      vector(offset, '$path.offset', objectPositionLimit);
      return _Probe(id, 'bone_point', bone: value['bone'], offset: offset);
    }
    exactFields(value, path, 'object_id', optional: 'part');
    final id = value['object_id'];
    final object = objects[id];
    if (object == null || object['kind'] != 'prop') {
      invalid('$path.object_id', 'prop_required');
    }
    if (value.containsKey('part')) {
      choice(value['part'], '$path.part', ['surface', 'blade']);
    }
    final model = propByGeometry(object['geometry_key']);
    if (value['part'] == 'blade') {
      // 取内置 GLB 护手上方刃身的局部边界，弯刀使用覆盖曲线的单个包围盒。
      final (min, max) = switch (model?.name) {
        'dagger' => (Vector3(-.0275, .085, -.006), Vector3(.0275, .365, .006)),
        'sword' => (Vector3(-.0325, .125, -.009), Vector3(.0325, .905, .009)),
        'saber' => (Vector3(-.035, .1225, -.009), Vector3(.22, .97, .009)),
        _ => invalid('$path.part', 'blade_unavailable'),
      };
      return _Probe(id, 'blade_obb', low: min, high: max);
    }
    final size = rigVector(model?.size ?? object['local_size_m']);
    final min = model == null
        ? Vector3(-size.x / 2, 0, -size.z / 2)
        : rigVector(model.minimum);
    return _Probe(id, 'obb', low: min, high: min + size);
  }

  _Box? sample(AnimationPlan plan, double at) {
    final object = plan.object(id, at);
    if (!object['visible']) {
      return null;
    }
    if (bone != null) {
      return _Box(rigVector(boneWorldPoint(object, bone!, offset)), const []);
    }
    final half = (high! - low!) * .5;
    final center = low! + half;
    final rotation = rigQuaternion(object['rotation']).asRotationMatrix();
    final scale = rigVector(object['scale']);
    final position = rigVector(objectWorldOrigin(object));
    return _Box(position + rotation.transformed(center..multiply(scale)), [
      for (var i = 0; i < 3; i++) rotation.getColumn(i) * (half[i] * scale[i]),
    ]);
  }
}

class _Scan {
  final AnimationPlan plan;
  final _Probe from, to;
  final int frame;
  final double tolerance;

  _Scan(this.plan, this.from, this.to, this.frame, this.tolerance);

  int count = 0;
  bool incomplete = false;
  _Sample? closest;
  double? first, nearest;

  _Sample? _sample(double at) {
    count++;
    final a = from.sample(plan, at), b = to.sample(plan, at);
    if (a == null || b == null) {
      return null;
    }
    final sample = _Sample(at, a, b);
    final gap = sample.gap;
    if (closest == null ||
        gap < closest!.gap ||
        (gap == closest!.gap &&
            (at - frame).abs() < (closest!.at - frame).abs())) {
      closest = sample;
    }
    if (gap <= tolerance) {
      first = math.min(first ?? at, at);
      if (nearest == null || (at - frame).abs() < (nearest! - frame).abs()) {
        nearest = at;
      }
    }
    return sample;
  }

  // 观察区间内相对平移与三个半轴变化，在可能高速扫过的区间额外细分。
  // 只将实际采到的姿态视为接触，不在瞬移、显隐或挂载切换之间连线。
  void _refine(_Sample left, _Sample right, int depth) {
    if (left.gap <= tolerance || right.gap <= tolerance) {
      return;
    }
    final movement =
        (left.a.center - left.b.center).distanceTo(
          right.a.center - right.b.center,
        ) +
        left.a.axisChange(right.a) +
        left.b.axisChange(right.b);
    if (math.max(left.gap, right.gap) > movement + tolerance + 1e-9) {
      return;
    }
    if (count >= _maxSamples || depth >= 16) {
      incomplete = true;
      return;
    }
    final middle = _sample((left.at + right.at) / 2);
    if (middle != null) {
      _refine(left, middle, depth + 1);
      _refine(middle, right, depth + 1);
    }
  }

  Json run(int start, int end) {
    final all = <_Sample?>[];
    for (var i = start; i <= end; i++) {
      all.add(_sample(i.toDouble()));
      if (i < end) {
        for (final t in [.25, .5, .75, .9999999]) {
          all.add(_sample(i + t));
        }
      }
    }
    final target = all[(frame - start) * 5];
    for (var i = 0; i < all.length - 1; i++) {
      final left = all[i], right = all[i + 1];
      if (left != null && right != null && right.at - left.at > 1e-6) {
        _refine(left, right, 0);
      }
    }
    final best = closest;
    final status = nearest != null
        ? nearest == frame
              ? 'on_time'
              : nearest! < frame
              ? 'early'
              : 'late'
        : target == null || incomplete
        ? 'unconfirmed'
        : 'miss';
    List<double> point(Vector3 p) => [p.x, p.y, p.z];
    return {
      'frame': frame,
      'status': status,
      'tolerance_m': tolerance,
      'from_shape': from.shape,
      'to_shape': to.shape,
      'from_visible': plan.object(from.id, frame)['visible'],
      'to_visible': plan.object(to.id, frame)['visible'],
      'target_gap_m': target?.gap,
      'first_contact_frame': first,
      'closest_frame': best?.at,
      'gap_m': best?.gap,
      'from_point': best == null ? null : point(best.p),
      'to_point': best == null ? null : point(best.q),
      'delta_m': best == null ? null : point(best.q - best.p),
      'samples': count,
      'incomplete': incomplete,
    };
  }
}

class _Sample {
  final double at;
  final _Box a, b;
  late final Vector3 p, q;
  late final double gap;
  _Sample(this.at, this.a, this.b) {
    var best = double.infinity;
    var from = a.center, to = b.center;
    void consider(Vector3 x, Vector3 y) {
      final d = x.distanceToSquared(y);
      if (d < best) {
        from = x;
        to = y;
        best = d;
      }
    }

    if (a.axes.isEmpty || b.axes.isEmpty) {
      consider(a.project(b.center), b.project(a.center));
    } else {
      a.edgesTo(b, consider);
      if (best > 1e-18) {
        b.edgesTo(a, (y, x) => consider(x, y));
      }
    }
    p = from;
    q = best <= 1e-18 ? from : to;
    gap = p.distanceTo(q);
  }
}

class _Box {
  final Vector3 center;
  final List<Vector3> axes;
  _Box(this.center, this.axes);

  double axisChange(_Box other) {
    var change = 0.0;
    for (var i = 0; i < axes.length; i++) {
      change += axes[i].distanceTo(other.axes[i]);
    }
    return change;
  }

  Vector3 project(Vector3 p) {
    final delta = p - center;
    final result = center.clone();
    for (final axis in axes) {
      if (axis.length2 > 0) {
        result.addScaled(
          axis,
          (delta.dot(axis) / axis.length2).clamp(-1.0, 1.0),
        );
      }
    }
    return result;
  }

  // 两凸盒最近点落在顶点与面或一对边。每条边按对方六个面切段，
  // 每段到盒的平方距离为二次函数，投影其顶点即可得到最小值。
  void edgesTo(_Box other, void Function(Vector3, Vector3) visit) {
    for (var i = 0; i < 3; i++) {
      final dir = axes[i];
      if (dir.length2 == 0) {
        continue;
      }
      for (final sign in [-1.0, 1.0]) {
        for (final second in [-1.0, 1.0]) {
          final start =
              center + axes[(i + 1) % 3] * sign + axes[(i + 2) % 3] * second;
          final delta = start - other.center;
          final cuts = [-1.0, 1.0];
          for (final axis in other.axes) {
            final slope = dir.dot(axis);
            if (slope == 0) {
              continue;
            }
            final base = delta.dot(axis);
            for (final boundary in [-axis.length2, axis.length2]) {
              final t = (boundary - base) / slope;
              if (t > -1 && t < 1) {
                cuts.add(t);
              }
            }
          }
          cuts.sort();
          var x = start - dir;
          var y = other.project(x);
          for (final t in cuts.skip(1)) {
            final u = start + dir * t;
            final v = other.project(u);
            final difference = x - y;
            final change = (u - v) - difference;
            final alpha = change.length2 == 0
                ? 0.0
                : (-difference.dot(change) / change.length2).clamp(0.0, 1.0);
            final p = x + (u - x) * alpha, q = y + (v - y) * alpha;
            visit(p, q);
            if (p.distanceToSquared(q) <= 1e-18) {
              return;
            }
            x = u;
            y = v;
          }
        }
      }
    }
  }
}
