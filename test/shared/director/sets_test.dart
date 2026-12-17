// 职责: 检查布景几何、批次、种子、镜头通道及画笔结果。
// 关联文件:
//   lib/shared/services/director/sets.dart
import 'package:flutter_test/flutter_test.dart';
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
  const world = {'template': 'ancient_street', 'seed': 7, 'crowd': true};
  for (final template in ['ancient_street', 'temple', 'canal_town']) {
    test(
      '$template keeps the actor and initial camera lane clear at both LODs',
      () {
        final scene = {...world, 'template': template};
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
    'brushes support isolated marks and connected wall and paving strokes',
    () {
      final base = buildSet(world, distant: true);
      final painted = buildSet({
        ...world,
        'brushes': [
          for (final kind in ['tree', 'lantern', 'cherry', 'wall', 'paving'])
            {
              'kind': kind,
              'points': [
                [0, 1],
              ],
            },
          for (final kind in ['wall', 'paving'])
            {
              'kind': kind,
              'points': [
                [0, 0],
                [1, 1],
                [2.5, 1],
              ],
            },
        ],
      }, distant: true);
      expect(_indices(painted), greaterThan(_indices(base)));
      for (final m in painted) {
        _checkMesh(m);
      }
    },
  );
}
