// 职责: 校验并按片段本地帧求值属性及脚本参数动画。
// 关联文件:
//   lib/shared/models/editing/document.dart
//   lib/shared/models/editing/visuals.dart
part of 'document.dart';

void _validateEase(Object easing, {bool transition = false}) {
  if (easing is List) {
    final p = _vector(easing);
    _require(
      p.length == 4 &&
          p.every((v) => v.isFinite) &&
          p[0] >= 0 &&
          p[0] <= 1 &&
          p[2] >= 0 &&
          p[2] <= 1,
      'Invalid cubic Bézier',
    );
    return;
  }
  _require(
    const {
          'linear',
          'smooth',
          'hold',
          'easeInOutExpo',
          'spring',
        }.contains(easing) ||
        (!transition && const {'easeOutCubic', 'pchip'}.contains(easing)),
    'Invalid easing: $easing',
  );
}

class EditingKeyframe {
  const EditingKeyframe({
    required this.frame,
    required this.value,
    this.easing = 'linear',
  });
  final int frame;
  final double value;

  /// 缓动作用在当前点与下一个点之间。
  final Object easing;
  Map<String, dynamic> toJson() => {
    'frame': frame,
    'value': value,
    'easing': easing,
  };
  factory EditingKeyframe.fromJson(Object? raw) {
    final j = _fields(raw, {'frame', 'value', 'easing'});
    return EditingKeyframe(
      frame: j['frame'] as int,
      value: (j['value'] as num).toDouble(),
      easing: j['easing'] ?? 'linear',
    );
  }
  static Map<String, List<EditingKeyframe>> decode(Object? raw) =>
      Map.unmodifiable(
        _fields(raw ?? const {}).map(
          (key, list) => MapEntry(
            key,
            List<EditingKeyframe>.unmodifiable(
              (list as List).map(EditingKeyframe.fromJson),
            ),
          ),
        ),
      );
  static Map<String, dynamic> encode(
    Map<String, List<EditingKeyframe>> curves,
  ) => curves.map((k, v) => MapEntry(k, v.map((e) => e.toJson()).toList()));
  static const limits = {
    'x': (0.0, 1.0),
    'y': (0.0, 1.0),
    'scale': (.2, 4.0),
    'opacity': (0.0, 1.0),
    'gain_db': (-60.0, 12.0),
    'rotation_deg': (-double.infinity, double.infinity),
  };
  static void validate(
    Map<String, List<EditingKeyframe>> curves,
    int duration, {
    bool parameters = false,
  }) {
    for (final entry in curves.entries) {
      final range = limits[entry.key];
      _require(
        entry.key.isNotEmpty && (parameters || range != null),
        'Invalid property: ${entry.key}',
      );
      _require(entry.value.isNotEmpty, 'Empty keyframe curve');
      var last = -1;
      for (final point in entry.value) {
        _require(
          point.frame > last && point.frame < duration,
          'Keyframes must be ordered within [0,$duration)',
        );
        last = point.frame;
        _require(
          point.value.isFinite &&
              (parameters ||
                  (point.value >= range!.$1 && point.value <= range.$2)),
          'Invalid ${entry.key} value',
        );
        _validateEase(point.easing);
      }
    }
  }

  // 与 Compose spring() 的默认欠阻尼响应一致，整个插值区间映射到一秒。
  static const _decay = springDamping / (2 * springMass);
  static final _frequency = math.sqrt(
    springStiffness / springMass - _decay * _decay,
  );

  static double ease(Object easing, double t) {
    if (t <= 0 || t >= 1) {
      return t.clamp(0, 1);
    }
    if (easing is List) {
      final c = _vector(easing);
      double at(double s, double a, double b) =>
          3 * s * (1 - s) * ((1 - s) * a + s * b) + s * s * s;
      var lo = 0.0, hi = 1.0;
      for (var i = 0; i < 24; i++) {
        final m = (lo + hi) / 2;
        if (at(m, c[0], c[2]) < t) {
          lo = m;
        } else {
          hi = m;
        }
      }
      return at((lo + hi) / 2, c[1], c[3]);
    }
    return switch (easing) {
      'linear' => t,
      'smooth' || 'pchip' => t * t * (3 - 2 * t),
      'hold' => 0,
      'spring' =>
        1 -
            math.exp(-_decay * t) *
                (math.cos(_frequency * t) +
                    _decay / _frequency * math.sin(_frequency * t)),
      'easeOutCubic' => 1 - (1 - t) * (1 - t) * (1 - t),
      'easeInOutExpo' =>
        t < .5
            ? .5 * math.pow(2, 20 * t - 10)
            : 1 - .5 * math.pow(2, 10 - 20 * t),
      _ => throw FormatException('Unknown easing: $easing'),
    };
  }

  static double sample(List<EditingKeyframe> points, int frame) {
    if (frame <= points.first.frame) {
      return points.first.value;
    }
    if (frame >= points.last.frame) {
      return points.last.value;
    }
    var lo = 0, hi = points.length - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) ~/ 2;
      if (points[mid].frame <= frame) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final a = points[lo], b = points[hi], width = b.frame - a.frame;
    final t = (frame - a.frame) / width;
    if (a.easing != 'pchip') {
      return a.value + (b.value - a.value) * ease(a.easing, t);
    }
    int h(int i) => points[i + 1].frame - points[i].frame;
    double slope(int i) => (points[i + 1].value - points[i].value) / h(i);
    double tangent(int i) {
      if (i == 0 || i == points.length - 1) {
        final first = i == 0;
        final j = first ? 0 : i - 1, k = first ? 1 : i - 2;
        final m = slope(j);
        if (points.length == 2) {
          return m;
        }
        final n = slope(k);
        final d = ((2 * h(j) + h(k)) * m - h(j) * n) / (h(j) + h(k));
        if (d * m <= 0) {
          return 0;
        }
        return m * n < 0 && d.abs() > 3 * m.abs() ? 3 * m : d;
      }
      final left = slope(i - 1), right = slope(i);
      if (left * right <= 0) {
        return 0;
      }
      final w1 = 2 * h(i) + h(i - 1), w2 = h(i) + 2 * h(i - 1);
      return (w1 + w2) / (w1 / left + w2 / right);
    }

    return a.value +
        (b.value - a.value) * t * t * (3 - 2 * t) +
        width * t * (1 - t) * ((1 - t) * tangent(lo) - t * tangent(hi));
  }
}
