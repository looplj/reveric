// 职责: 将示例布景展开为可独立编辑的普通地标、折线和行人路线。
// 关联文件:
//   lib/shared/models/director/layout.dart
//   lib/shared/models/director/document.dart
//   lib/shared/services/director/sets.dart
import 'dart:math' as math;
import '../../models/director/document.dart';

const locationPresets = ['ancient_street', 'canal_town', 'temple'];
const locationGroups = ['west', 'east', 'center', 'north', 'south', 'crowd'];

Json buildLocation(String id, {int seed = 7}) {
  final layout = _Location(seed);
  switch (id) {
    case 'ancient_street':
      layout.street();
    case 'canal_town':
      layout.canal();
    case 'temple':
      layout.temple();
    default:
      invalid('location', 'unknown_value');
  }
  return newWorld()
    ..['seed'] = seed
    ..['items'] = layout.items;
}

class _Location {
  final items = <Json>[];
  final math.Random random;

  _Location(int seed) : random = math.Random(seed);
  static const sides = [-1.0, 1.0];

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
