// 职责: 校验 Compose 脚本公开参数并按时间线局部帧求值。
// 关联文件:
//   lib/shared/services/compose/draw_list.dart
//   lib/shared/services/editing/compose_bridge.dart

import 'draw_list.dart';

class ComposeParameters {
  const ComposeParameters([this.schema = const {}]);
  final Map<String, dynamic> schema;

  factory ComposeParameters.parse(Object? raw) {
    if (raw == null) {
      return const ComposeParameters();
    }
    if (raw is! Map<String, dynamic> || raw.length > 64) {
      throw const ComposeException(
        'invalid_script',
        'Expected up to 64 named params.',
      );
    }
    for (final MapEntry(:key, :value) in raw.entries) {
      if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]{0,63}$').hasMatch(key) ||
          value is! Map<String, dynamic> ||
          value.keys.any(
            (k) =>
                !const {'type', 'label', 'default', 'min', 'max'}.contains(k),
          ) ||
          (value.containsKey('label') && value['label'] is! String)) {
        throw ComposeException(
          'invalid_script',
          'Invalid declaration of params.$key.',
        );
      }
      final min = value['min'], max = value['max'];
      if (value['type'] == 'number' &&
          (min is! num ||
              max is! num ||
              !min.isFinite ||
              !max.isFinite ||
              min >= max)) {
        throw ComposeException(
          'invalid_script',
          'params.$key requires finite min < max.',
        );
      }
      _check(key, value, value['default']);
    }
    return ComposeParameters(raw);
  }

  static void _check(String key, Map spec, dynamic v) {
    final valid = switch (spec['type']) {
      'number' =>
        v is num && v.isFinite && v >= spec['min'] && v <= spec['max'],
      'boolean' => v is bool,
      'color' =>
        v is String &&
            RegExp(r'^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').hasMatch(v),
      'string' => v is String && v.length <= 4096,
      _ => false,
    };
    if (!valid) {
      throw ComposeException(
        'invalid_argument',
        'Invalid value or type for params.$key.',
      );
    }
  }

  num clampNumber(String key, num value) {
    final spec = schema[key];
    if (spec == null || spec['type'] != 'number') {
      throw ComposeException(
        'invalid_argument',
        'Only numeric params can be animated: $key',
      );
    }
    return value.clamp(spec['min'] as num, spec['max'] as num);
  }

  Map<String, dynamic> resolve(Map<String, dynamic> overrides) {
    for (final MapEntry(:key, :value) in overrides.entries) {
      if (!schema.containsKey(key)) {
        throw ComposeException(
          'invalid_argument',
          'Unknown parameter params.$key.',
        );
      }
      _check(key, schema[key] as Map, value);
    }
    return {
      for (final entry in schema.entries) entry.key: entry.value['default'],
      ...overrides,
    };
  }
}
