// 职责: 定义可编辑静态布景、沿折线排布、整体平移和近景几何资源估算。
// 关联文件:
//   lib/shared/models/director/document.dart
//   lib/shared/models/director/schema.dart
//   lib/shared/services/director/sets.dart
//   lib/shared/services/director/batch_commands.dart
import 'dart:math' as math;
import 'package:uuid/uuid.dart';

import 'document.dart';
import 'properties.dart';

const worldPointKinds = [
  'house',
  'shop',
  'stall',
  'gate',
  'hall',
  'pagoda',
  'bridge',
  'tree',
  'cherry',
  'lantern',
  'person',
  'block',
  'hill',
];
const worldPathKinds = ['paving', 'wall', 'road', 'water', 'route'];
const worldKinds = [...worldPointKinds, ...worldPathKinds];
const worldWidths = {'paving': 1.8, 'wall': .34, 'road': 8.0, 'water': 10.0};
const worldRouteCount = 7;

// 按近景最大拓扑核算，含位置、法线与 16 位索引每顶点至多 27 字节。
// 以约 31 MiB 的原始网格为边界，留出合批中间数组和 GPU 上传空间。
const worldVertexBudget = 1200000;
const terrainVertices = 160000;
const worldVertexCosts = {
  'house': 4200,
  'shop': 6100,
  'stall': 540,
  'gate': 4800,
  'hall': 6300,
  'pagoda': 8200,
  'bridge': 1800,
  'tree': 64,
  'cherry': 300,
  'lantern': 220,
  'person': 180,
  'block': 180,
  'hill': 256,
  'paving': 40,
  'wall': 80,
  'road': 80,
  'water': 80,
  'route': 200,
};

int worldItemVertices(Json item) {
  final kind = item['kind'];
  final cost = worldVertexCosts[kind]!;
  if (worldPointKinds.contains(kind)) {
    return cost;
  }
  final segments = math.max(1, (item['points'] as List).length - 1);
  if (kind == 'route') {
    // 同时计入路径采样点，避免极长路线占用无界导航内存。
    return cost * ((item['count'] ?? worldRouteCount) as int) + 8 * segments;
  }
  return cost * segments;
}

int worldLayoutVertices(Json world) => (world['items'] as List).fold<int>(
  terrainVertices,
  (total, item) => total + worldItemVertices(item),
);

Json worldItem(
  String kind,
  List<List<double>> points, {
  double? yaw,
  double? scale,
  double? width,
  String? color,
  String? group,
  int? count,
  bool? visible,
}) => {
  'id': const Uuid().v4(),
  'kind': kind,
  'points': [
    for (final p in points) [...p],
  ],
  'yaw': ?yaw,
  'scale': ?scale,
  'width': ?width,
  'color': ?color,
  'group': ?group,
  'count': ?count,
  'visible': ?visible,
};

List<List<double>> worldPoints(dynamic points, String path) {
  if (points is! List || points.isEmpty) {
    invalid(path, 'points_required');
  }
  final result = <List<double>>[];
  for (final (index, point) in points.indexed) {
    final at = '$path[$index]';
    if (point is! List || point.length != 2) {
      invalid(at, 'expected_vector2');
    }
    final next = [
      for (final (axis, n) in point.indexed)
        number(
          n,
          '$at[$axis]',
          -objectPositionLimit,
          objectPositionLimit,
        ).toDouble(),
    ];
    if (result.isNotEmpty &&
        result.last[0] == next[0] &&
        result.last[1] == next[1]) {
      invalid(at, 'zero_length_segment');
    }
    result.add(next);
  }
  return result;
}

List<Json> layoutRow(
  String kind,
  List<List<double>> points, {
  required double spacing,
  double offset = 0,
  double yaw = 0,
  String? group,
}) {
  choice(kind, 'kind', worldPointKinds);
  number(spacing, 'spacing', .05, objectPositionLimit * 4);
  number(offset, 'offset', -objectPositionLimit, objectPositionLimit);
  number(yaw, 'yaw', -3600, 3600);
  final line = worldPoints(points, 'points');
  if (line.length < 2) {
    invalid('points', 'path_required');
  }
  final result = <Json>[];
  var next = 0.0;
  for (var i = 1; i < line.length; i++) {
    final a = line[i - 1], b = line[i];
    final dx = b[0] - a[0], dz = b[1] - a[1];
    final length = math.sqrt(dx * dx + dz * dz);
    if (length < 1e-6) {
      invalid('points[$i]', 'zero_length_segment');
    }
    final angle = (yaw + math.atan2(dx, dz) * 180 / math.pi + 180) % 360 - 180;
    while (next <= length + 1e-9) {
      if ((result.length + 1) * worldVertexCosts[kind]! + terrainVertices >
          worldVertexBudget) {
        invalid('points', 'geometry_budget_exceeded');
      }
      result.add(
        worldItem(
          kind,
          [
            [
              a[0] + (dx * next + dz * offset) / length,
              a[1] + (dz * next - dx * offset) / length,
            ],
          ],
          yaw: angle,
          group: group,
        ),
      );
      next += spacing;
    }
    next -= length;
  }
  return result;
}

List<Json> moveWorldGroup(
  List<dynamic> items,
  String group,
  double dx,
  double dz,
) {
  label(group, 'group', 80);
  final result = <Json>[];
  var found = false;
  for (final Json item in items) {
    if (item['group'] != group) {
      result.add(item);
      continue;
    }
    found = true;
    result.add({
      ...item,
      'points': [
        for (final p in item['points']) [p[0] + dx, p[1] + dz],
      ],
    });
  }
  if (!found) {
    invalid('group', 'group_not_found');
  }
  return result;
}

void validateWorldItems(dynamic items, void Function(dynamic, String) id) {
  if (items is! List) {
    invalid('world.items', 'expected_array');
  }
  var total = terrainVertices;
  for (final (index, item) in items.indexed) {
    final p = 'world.items[$index]';
    fields(item, p, 'id kind points');
    id(item['id'], '$p.id');
    final kind = item['kind'];
    choice(kind, '$p.kind', worldKinds);
    final point = worldPointKinds.contains(kind);
    final route = kind == 'route';
    exactFields(
      item,
      p,
      'id kind points',
      optional: point
          ? 'visible group color yaw scale'
          : route
          ? 'visible group count'
          : 'visible group color width',
    );
    if (item.containsKey('group')) {
      label(item['group'], '$p.group', 80);
    }
    if (item.containsKey('visible') && item['visible'] is! bool) {
      invalid('$p.visible', 'expected_boolean');
    }
    if (item.containsKey('color') &&
        (item['color'] is! String ||
            !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(item['color']))) {
      invalid('$p.color', 'invalid_color');
    }
    if (item.containsKey('yaw')) {
      number(item['yaw'], '$p.yaw', -3600, 3600);
    }
    if (item.containsKey('scale')) {
      number(item['scale'], '$p.scale', .1, renderScaleLimit);
    }
    if (item.containsKey('width')) {
      number(item['width'], '$p.width', .05, 500);
    }
    if (item.containsKey('count')) {
      number(item['count'], '$p.count', 1, worldVertexBudget, integer: true);
    }
    final points = item['points'];
    if (points is! List ||
        points.isEmpty ||
        (point && points.length != 1) ||
        (!point && kind != 'wall' && kind != 'paving' && points.length < 2)) {
      invalid('$p.points', 'invalid_point_count');
    }
    total += worldItemVertices(item);
    if (total > worldVertexBudget) {
      invalid(p, 'geometry_budget_exceeded');
    }
    worldPoints(points, '$p.points');
  }
}
