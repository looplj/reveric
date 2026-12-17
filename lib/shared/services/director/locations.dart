// 职责: 将预设展开为可独立编辑的地标、路线和内置道具。
// 关联文件:
//   lib/shared/models/director/layout.dart
//   lib/shared/models/director/document.dart
//   lib/shared/models/director/prop_catalog.dart
//   lib/shared/widgets/director/panels/world.dart
//   lib/shared/services/director/batch_commands.dart
import 'dart:math' as math;
import 'package:uuid/uuid.dart';
import '../../models/director/animation_math.dart';
import '../../models/director/document.dart';
import '../../models/director/locations.dart';
import '../../models/director/prop_catalog.dart';

export '../../models/director/locations.dart';

part 'city_sets.dart';
part 'drama_sets.dart';
part 'period_sets.dart';
part 'outdoor_sets.dart';

const locationGroups = ['west', 'east', 'center', 'north', 'south', 'crowd'];
final _recipes = <String, void Function(_Location)>{
  'ancient_street': (s) => s.street(),
  'canal_town': (s) => s.canal(),
  'temple': (s) => s.temple(),
  ..._periodSets,
  ..._citySets,
  ..._dramaSets,
  ..._outdoorSets,
};

_Location _build(String id, int seed) {
  final recipe = _recipes[id];
  if (recipe == null) {
    invalid('location', 'unknown_value');
  }
  final layout = _Location(seed);
  recipe(layout);
  return layout;
}

/// 仅有程序化地标的外景可以独立建立 world。
Json buildLocation(String id, {int seed = 7}) {
  choice(id, 'location', landscapePresets);
  return newWorld()
    ..['seed'] = seed
    ..['items'] = _build(id, seed).items;
}

/// 切换场景保留已加入动画或被机位引用的道具，避免出现失效的镜头目标。
void clearLocation(Json document) {
  final keep = <String>{
    for (final camera in document['cameras'])
      if (camera['camera_target']?['type'] == 'object')
        camera['camera_target']['object_id'],
    for (final track in document['tracks']) ...[
      track['target_id'],
      if (track['property'] == 'camera_target')
        for (final key in track['keys'])
          if (key['value']['type'] == 'object') key['value']['object_id'],
    ],
  };
  (document['objects'] as List).removeWhere((o) {
    if (o['set_dressing'] != true) {
      return false;
    }
    if (keep.contains(o['id']) ||
        (o['attachments'] as List?)?.isNotEmpty == true) {
      o.remove('set_dressing');
      return false;
    }
    return true;
  });
  document['world']?['items'] = <Json>[];
}

void loadLocation(Json document, String preset, {bool chinese = true}) {
  final Json world = document['world'] ??= newWorld();
  final layout = _build(preset, world['seed']);
  world['items'] = layout.items;
  if (!landscapePresets.contains(preset)) {
    world['hour'] = layout.hour;
    world['weather'] = layout.weather;
  }
  final objects = document['objects'] as List;
  for (final prop in layout.props) {
    final model = propByGeometry(prop['geometry_key'])!;
    prop['name'] = '${chinese ? model.zh : model.en} ${objects.length + 1}';
    objects.add(prop);
  }
}

class _Location {
  final items = <Json>[];
  final props = <Json>[];
  double hour = 15;
  String weather = 'clear';
  final math.Random random;

  _Location(int seed) : random = math.Random(seed);
  static const sides = [-1.0, 1.0];

  void prop(
    String name,
    double x,
    double z, {
    double yaw = 0,
    double scale = 1,
    double y = 0,
    String? color,
  }) {
    final model = propByGeometry('prop.$name.v1')!;
    props.add({
      'id': const Uuid().v4(),
      'kind': 'prop',
      'set_dressing': true,
      'geometry_key': model.geometry,
      'position': [x, y - model.minimum[1] * scale, z],
      'rotation': yawQuaternion(yaw * math.pi / 180),
      'scale': [scale, scale, scale],
      'color': color ?? '#FFFFFF',
      'pose': 'none',
      'visible': true,
    });
  }

  // 遵守工程单轴最大缩放，超长的墙沿自身局部轴拼接。
  void box(
    double x,
    double z,
    double width,
    double height,
    double depth,
    String color, {
    double y = 0,
    double yaw = 0,
  }) {
    final nx = (width / 10).ceil(),
        nz = (depth / 10).ceil(),
        ny = (height / 10).ceil();
    final w = width / nx, d = depth / nz, h = height / ny;
    final angle = yaw * math.pi / 180;
    for (var i = 0; i < nx; i++) {
      for (var j = 0; j < nz; j++) {
        final dx = (i + .5) * w - width / 2, dz = (j + .5) * d - depth / 2;
        for (var k = 0; k < ny; k++) {
          prop(
            'cube',
            x + dx * math.cos(angle) + dz * math.sin(angle),
            z + dz * math.cos(angle) - dx * math.sin(angle),
            y: y + k * h,
            yaw: yaw,
            color: color,
          );
          props.last['scale'] = [w, h, d];
        }
      }
    }
  }

  void floor(
    double width,
    double depth,
    String color, {
    double x = 0,
    double z = 0,
  }) {
    line(
      'paving',
      x,
      z - depth / 2,
      x,
      z + depth / 2,
      'center',
      width: width,
      color: color,
    );
  }

  void room(
    double width,
    double depth, {
    String wall = '#DBCAB1',
    String floor = '#A88A67',
    double height = 3.6,
  }) {
    this.floor(width, depth, floor);
    box(0, -depth / 2 - .1, width + .4, height, .2, wall);
    // 护墙板、踢脚和顶线使平视取景时能读出墙面进深。上方留空给俯拍。
    box(0, -depth / 2, width, .82, .1, floor);
    box(0, -depth / 2, width, .13, .16, '#493A32');
    box(0, -depth / 2, width, .12, .16, '#675040', y: .82);
    box(0, -depth / 2, width, .18, .22, floor, y: height - .2);
    for (final side in sides) {
      final x = side * width / 2;
      box(x + side * .1, 0, .2, height, depth, wall);
      box(x, 0, .1, .82, depth, floor);
      box(x, 0, .16, .13, depth, '#493A32');
      box(x, 0, .16, .12, depth, '#675040', y: .82);
      box(x, 0, .22, .18, depth, floor, y: height - .2);
    }
  }

  void put(
    String kind,
    double x,
    double z,
    String group, {
    double? yaw,
    double? scale,
    String? color,
  }) {
    items.add(
      worldItem(
        kind,
        [
          [x, z],
        ],
        group: group,
        yaw: yaw,
        scale: scale,
        color: color,
      ),
    );
  }

  void line(
    String kind,
    double x,
    double z,
    double endX,
    double endZ,
    String group, {
    double? width,
    String? color,
  }) {
    items.add(
      worldItem(
        kind,
        [
          [x, z],
          [endX, endZ],
        ],
        group: group,
        width: width,
        color: color,
      ),
    );
  }

  void people({double first = -31.5, double last = 31.5, double lane = 3.16}) {
    const coats = ['#B63829', '#367968', '#335790', '#96518A', '#E0AD50'];
    for (final s in sides) {
      line('route', s * 2.06, first, s * 2.06, last, 'crowd');
      for (var i = -5; i <= 5; i++) {
        final z = i * 5.8 + random.nextDouble() * 3.4 - 1.7;
        final coat = coats[random.nextInt(coats.length)];
        if (z < first + 1 || z > last - 1) {
          continue;
        }
        put(
          'person',
          s * (lane - .22 + random.nextDouble() * .42),
          z,
          'crowd',
          color: coat,
        );
        put(
          'person',
          s * (lane + .68),
          z - .48 - random.nextDouble() * .4,
          'crowd',
          color: coat,
        );
        if (i.isOdd) {
          put('person', s * (lane + .39), z + .82, 'crowd', color: coat);
        }
      }
    }
  }

  void street() {
    line('road', 0, -40.5, 0, 40.5, 'center', width: 14);
    for (final s in sides) {
      final side = s < 0 ? 'west' : 'east', end = s < 0 ? 'north' : 'south';
      line('paving', s * 6.33, -36, s * 6.33, 36, side, width: 1.33);
      for (var i = -4; i <= 4; i++) {
        final z = 8.27 * i;
        put(
          i.isEven || random.nextBool() ? 'shop' : 'house',
          s * 10.28,
          z,
          side,
          yaw: -s * 90,
          color: random.nextBool() ? '#F3E8D0' : '#E1BD91',
        );
        if (i.isOdd) {
          put(
            'stall',
            s * 5.03,
            z + s * 1.9,
            side,
            yaw: -s * 90,
            color: i % 4 == 1 ? '#B63829' : '#367968',
          );
        }
        put('cherry', s * 16.87, z, side);
        put('house', s * 23, z, side, yaw: s * 90);
        put('cherry', s * 30, z + 1.25, side);
      }
      put('gate', 0, s * 36, end);
      put('shop', 0, s * 45, end, color: '#B63829');
      for (var i = -4; i <= 4; i++) {
        put(
          'tree',
          i * 5.0,
          s * 49,
          end,
          scale: (3.5 + random.nextDouble() * 2) / 4.6,
        );
      }
    }
    people();
  }

  void canal() {
    line('road', 0, -42, 0, 42, 'center', width: 10.2);
    for (final s in sides) {
      final side = s < 0 ? 'west' : 'east', end = s < 0 ? 'north' : 'south';
      final bank = s * 9.93;
      line('water', bank, -42, bank, 42, side, width: 9.78);
      line('paving', s * 15.82, -42, s * 15.82, 42, side, width: 2.18);
      for (var i = -4; i <= 4; i++) {
        final z = i * 8.53;
        put(
          i % 3 == 0 ? 'house' : 'shop',
          s * 20.38,
          z,
          side,
          yaw: -s * 90,
          color: '#FFFAEB',
        );
        put(
          i.isOdd ? 'shop' : 'house',
          s * 30.25,
          z,
          side,
          yaw: s * 90,
          color: '#FFFAEB',
        );
        put('cherry', s * 36.28, z, side);
      }
      for (final z in [-26.0, -9.0, 12.0, 29.0]) {
        put('bridge', bank, z, side);
      }
      for (final z in [-34.0, -19.0, -2.0, 6.0, 20.0, 36.0]) {
        put(z < 0 || s > 0 ? 'cherry' : 'lantern', s * 4.41, z, 'center');
      }
      put('pagoda', 0, s * 42, end);
      put('gate', bank, -44, 'north');
    }
    people(lane: 2.95);
  }

  void temple() {
    line('paving', 0, -44, 0, 44, 'center', width: 61);
    line('road', 0, -24.5, 0, 40.5, 'center', width: 12);
    for (final z in [31.0, -11.0]) {
      final end = z < 0 ? 'north' : 'south';
      put('gate', 0, z, end);
      for (final s in sides) {
        line(
          'wall',
          s * 6.15,
          z,
          s * 29.85,
          z,
          end,
          width: .63,
          color: '#B63829',
        );
      }
    }
    put('hall', 0, -26, 'north');
    put('hall', 0, -43, 'north', scale: 1.28);
    for (final s in sides) {
      final side = s < 0 ? 'west' : 'east';
      line(
        'wall',
        s * 30,
        -44.5,
        s * 30,
        44.5,
        side,
        width: .78,
        color: '#B63829',
      );
      put('hall', s * 19.8, 9, side, yaw: -s * 90, scale: .87);
      put('pagoda', s * 20, -29, side);
      for (final z in [-19.0, -5.0, 6.0, 16.0, 25.0, 36.0]) {
        put('cherry', s * 10, z, side);
        put('lantern', s * 6.7, z, side, yaw: -s * 90);
      }
      items.addAll(
        layoutRow(
          'tree',
          [
            [s * 33, -42],
            [s * 33, 42],
          ],
          spacing: 6,
          group: side,
        ),
      );
    }
    people(first: -15, last: 27);
  }
}
