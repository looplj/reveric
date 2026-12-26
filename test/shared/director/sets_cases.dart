// 职责: 检查布景几何、批次、种子、镜头通道及画笔结果。
// 关联文件:
//   lib/shared/services/director/sets.dart
//   lib/shared/services/director/locations.dart
//   lib/shared/models/director/layout.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/services/director/locations.dart';
import 'package:reveric/shared/services/director/sets.dart';

int _indices(List<SetMesh> set) =>
    set.fold(0, (sum, m) => sum + m.indices.length);

void _checkMesh(SetMesh m) {
  expect(m.positions.length, m.normals.length);
  expect(m.positions.length % 3, 0);
  expect(m.positions.length ~/ 3, lessThan(65000));
  expect(m.indices.length % 3, 0);
  expect(m.indices.every((i) => i * 3 < m.positions.length), isTrue);
  expect(m.positions.every((v) => v.isFinite), isTrue);
  final p = m.positions, n = m.normals;
  for (var i = 0; i < m.indices.length; i += 3) {
    final a = m.indices[i] * 3,
        b = m.indices[i + 1] * 3,
        c = m.indices[i + 2] * 3;
    final ux = p[b] - p[a], uy = p[b + 1] - p[a + 1], uz = p[b + 2] - p[a + 2];
    final vx = p[c] - p[a], vy = p[c + 1] - p[a + 1], vz = p[c + 2] - p[a + 2];
    final dot =
        (uy * vz - uz * vy) * n[a] +
        (uz * vx - ux * vz) * n[a + 1] +
        (ux * vy - uy * vx) * n[a + 2];
    final length2 = n[a] * n[a] + n[a + 1] * n[a + 1] + n[a + 2] * n[a + 2];
    if (!(dot > 0 && (length2 - 1).abs() < 1e-5)) {
      fail('invalid face or winding at $i in material ${m.color}');
    }
  }
}

void main() {
  final world = buildLocation('ancient_street');
  for (final template in landscapePresets) {
    test(
      '$template keeps the actor and initial camera lane clear at both LODs',
      () {
        final location = buildLocation(template);
        final doc = DirectorDocument.blank(
          template,
        ).mutate((j) => j['world'] = location);
        final scene = DirectorDocument.parse(doc.encode()).world!;
        expect(scene, location);
        expect(scene.keys, isNot(contains('template')));
        final items = (scene['items'] as List).cast<Json>();
        expect(
          items.map((item) => item['id']).toSet(),
          hasLength(items.length),
        );
        expect(
          items.map((item) => item['group']).toSet(),
          containsAll(locationGroups),
        );
        expect(
          worldLayoutVertices(scene),
          lessThanOrEqualTo(worldVertexBudget),
        );
        final full = buildSet(scene), far = buildSet(scene, distant: true);
        expect(
          full.any((mesh) => mesh.color == 0x539cab),
          template == 'canal_town',
        );
        expect(_indices(far), lessThan(_indices(full) ~/ 2));
        for (final set in [full, far]) {
          expect(set.length, lessThan(50));
          expect(set.any((m) => m.emissive), isTrue);
          for (final m in set) {
            _checkMesh(m);
            for (var i = 0; i < m.positions.length; i += 3) {
              final x = m.positions[i],
                  y = m.positions[i + 1],
                  z = m.positions[i + 2];
              if (x.abs() < 1.5 && z.abs() < 6 && y > .05 && y < 2) {
                fail('unexpected obstacle at $x, $y, $z');
              }
            }
          }
        }
      },
    );
  }
  test(
    'material geometry is reproducible and independent of weather and time',
    () {
      final a = buildSet(world, distant: true);
      final b = buildSet({
        ...world,
        'hour': 20,
        'weather': 'rain',
      }, distant: true);
      expect(b.length, a.length);
      for (var i = 0; i < a.length; i++) {
        expect(b[i].color, a[i].color);
        expect(b[i].positions, orderedEquals(a[i].positions));
      }
      final changed = buildSet({...world, 'seed': 42}, distant: true);
      expect(changed.first.positions, isNot(orderedEquals(a.first.positions)));
      final empty = buildSet({...world, 'crowd': false}, distant: true);
      expect(_indices(empty), lessThan(_indices(a)));
    },
  );

  test(
    'item geometry stays inside the import budget at both detail levels',
    () {
      for (final kind in worldKinds) {
        final item = worldItem(kind, [
          [12.0, 5.0],
          if (worldPathKinds.contains(kind)) ...[
            [13.0, 8.0],
            [14.0, 9.0],
            [17.0, 7.0],
          ],
        ]);
        for (final distant in [false, true]) {
          final meshes = kind == 'route'
              ? [...walkerBody(1), ...walkerLeg(1), ...walkerLeg(1)]
              : buildItems([item], distant: distant);
          final count = meshes.fold(
            0,
            (sum, m) => sum + m.positions.length ~/ 3,
          );
          expect(count, greaterThan(0), reason: kind);
          expect(
            count,
            lessThanOrEqualTo(worldItemVertices(item)),
            reason: kind,
          );
          expect(
            _indices(meshes),
            lessThanOrEqualTo(count * 1.5),
            reason: kind,
          );
          for (final m in meshes) {
            _checkMesh(m);
          }
        }
      }
      final terrain = buildTerrain(
        newWorld()
          ..['items'] = [
            worldItem('tree', [
              [0, 0],
            ]),
          ],
      );
      expect(_indices(terrain), lessThanOrEqualTo(terrainVertices * 1.5));
      expect(
        terrain.fold<int>(0, (n, m) => n + m.positions.length ~/ 3),
        lessThanOrEqualTo(terrainVertices),
      );
    },
  );

  test(
    'point tint, rotated footprint, scale, visibility and arbitrary terrain size',
    () {
      final item = worldItem(
        'shop',
        [
          [11, 8],
        ],
        yaw: 45,
        scale: 2,
        color: '#994488',
      );
      final set = newWorld()..['items'] = [item];
      final geometry = buildItems(visibleSetItems(set));
      expect(geometry.any((m) => m.color == 0x994488), isTrue);
      final obstacle = setObstacles(set).single;
      expect(obstacle.x, 11);
      expect(obstacle.z, 8);
      expect(obstacle.u, closeTo(.7071, .0001));
      expect(obstacle.v, closeTo(-.7071, .0001));
      expect(obstacle.halfWidth, 7.7);
      item['visible'] = false;
      expect(buildItems(visibleSetItems(set)), isEmpty);
      expect(setObstacles(set), isEmpty);
      set['terrain'] = {'size': 100.0, 'relief': 0.0};
      final flat = buildTerrain(set).single.positions;
      expect(flat, contains(-50));
      expect(flat, contains(50));
    },
  );

  test(
    'paths share the same user-selected width and orientation for drawing and avoidance',
    () {
      final set = newWorld()
        ..['items'] = [
          worldItem(
            'wall',
            [
              [0, 0],
              [3, 4],
            ],
            width: 2,
            color: '#2468AC',
          ),
          worldItem('water', [
            [2, 8],
            [6, 12],
          ], width: 6),
          worldItem('paving', [
            [3, 1],
          ]),
          worldItem('wall', [
            [8, 7],
          ]),
        ];
      expect(buildSet(set).any((m) => m.color == 0x2468ac), isTrue);
      final obstacles = setObstacles(set);
      expect(obstacles, hasLength(3));
      expect(obstacles.first.u, closeTo(.6, 1e-6));
      expect(obstacles.first.v, closeTo(.8, 1e-6));
      expect(obstacles.first.halfDepth, 1);
      expect(obstacles[1].halfDepth, 3);
    },
  );
  test(
    'an empty site is flat and mounted landmarks keep nearby hills outside their footprint',
    () {
      final world = newWorld();
      expect(buildTerrain(world), hasLength(1));
      world['items'] = [
        worldItem('shop', [
          [91, 0],
        ]),
      ];
      final terrain = buildTerrain(world);
      expect(terrain.length, greaterThan(1));
      for (final mesh in terrain) {
        final p = mesh.positions;
        for (var i = 0; i < p.length; i += 3) {
          if ((p[i] - 91).abs() < 10 &&
              p[i + 2].abs() < 10 &&
              p[i + 1] > .001) {
            fail('elevated vertex inside the building');
          }
        }
      }
    },
  );
}
