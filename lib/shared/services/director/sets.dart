// 职责: 按可复现的模板和种子生成布景，将同材质的静态几何合批。
// 关联文件:
//   lib/shared/models/director/document.dart
//   lib/shared/services/director/scene_builder.dart
//   test/shared/director/sets_test.dart
import 'dart:math' as math;
import 'dart:typed_data';

/// 右手米制坐标，三角形从外侧看逆时针，颜色为 0xRRGGBB sRGB。
class SetMesh {
  final int color;
  final bool emissive;
  final Float32List positions;
  final Float32List normals;
  final Uint16List indices;

  SetMesh._(_Batch batch)
    : color = batch.color,
      emissive = batch.color == _paper,
      positions = Float32List.fromList(batch.positions),
      normals = Float32List.fromList(batch.normals),
      indices = Uint16List.fromList(batch.indices);
}

class _Batch {
  final int color;
  final positions = <double>[];
  final normals = <double>[];
  final indices = <int>[];

  _Batch(this.color);
}

List<SetMesh> buildSet(Map<String, dynamic> world, {bool distant = false}) {
  final set = _Set(world['seed'], distant);
  set.landscape();
  _layout(set, world);
  return set.meshes;
}

class SetObstacle {
  final double x, z, halfWidth, halfDepth, u, v;
  const SetObstacle(
    this.x,
    this.z,
    this.halfWidth,
    this.halfDepth, [
    this.u = 1,
    this.v = 0,
  ]);
}

/// 障碍由同一布局遍历产生。只记录离地不足两米的占地，跳过渲染网格生成。
List<SetObstacle> setObstacles(Map<String, dynamic> world) {
  final obstacles = <SetObstacle>[];
  _layout(_Set(world['seed'], true, obstacles), world);
  return obstacles;
}

List<SetMesh> walkerBody(int color) {
  final set = _Set(0, false);
  set.oval(color, 0, .42, 0, .26, 1);
  set.oval(color, 0, 1.34, 0, .2, .41);
  return set.meshes;
}

const walkerHipY = .67, walkerHipOffset = .11;
List<SetMesh> walkerLeg(int color) {
  final set = _Set(0, false);
  set.box(color, 0, -walkerHipY, 0, .15, walkerHipY, .17);
  return set.meshes;
}

void _layout(_Set set, Map<String, dynamic> world) {
  switch (world['template']) {
    case 'ancient_street':
      set.street(world['crowd']);
    case 'canal_town':
      set.canal(world['crowd']);
    case 'temple':
      set.temple(world['crowd']);
    default:
      throw ArgumentError.value(world['template'], 'template');
  }
  for (final stroke in (world['brushes'] as List? ?? const [])) {
    set.stroke(stroke);
  }
}

typedef _Point = (double, double, double);

const _plaster = 0xf3e8d0,
    _timber = 0x754035,
    _paper = 0xffdb96,
    _eave = 0xc8a06b,
    _tile = 0x365769,
    _ridge = 0x567887,
    _dark = 0x37282a,
    _vermilion = 0xb63829,
    _slate = 0x858f94,
    _stone = 0xbfc3bc,
    _jade = 0x367968,
    _gold = 0xe0ad50;
const _sides = [-1.0, 1.0];

class _Set {
  final int seed;
  final bool distant;
  final batches = <_Batch>[];
  final _batches = <int, _Batch>{};
  double _x = 0, _z = 0;
  int _quarter = 0;

  final List<SetObstacle>? obstacles;
  _Set(this.seed, this.distant, [this.obstacles]);
  List<SetMesh> get meshes => [for (final batch in batches) SetMesh._(batch)];

  void block(double x, double z, double width, double depth) {
    final p = point(x, 0, z);
    obstacles!.add(
      SetObstacle(
        p.$1,
        p.$3,
        (_quarter == 0 ? width : depth) / 2,
        (_quarter == 0 ? depth : width) / 2,
      ),
    );
  }

  // 建筑立面朝 +Z。街道两侧使用相反的 90° 旋转，保持绕序。
  void at(double x, double z, int turn, void Function() build) {
    _x = x;
    _z = z;
    _quarter = turn;
    build();
    _x = _z = 0;
    _quarter = 0;
  }

  _Point point(double x, double y, double z) => switch (_quarter) {
    1 => (_x + z, y, _z - x),
    -1 => (_x - z, y, _z + x),
    _ => (_x + x, y, _z + z),
  };

  void face(int color, _Point a, _Point b, _Point c, [_Point? d]) {
    if (obstacles != null) {
      return;
    }
    var mesh = _batches[color];
    // 始终可以用 16 位索引，单个批次最多 64k 顶点。
    if (mesh == null || mesh.positions.length > (64000 - 4) * 3) {
      mesh = _Batch(color);
      batches.add(mesh);
      _batches[color] = mesh;
    }
    final i = mesh.positions.length ~/ 3;
    final ux = b.$1 - a.$1, uy = b.$2 - a.$2, uz = b.$3 - a.$3;
    final vx = c.$1 - a.$1, vy = c.$2 - a.$2, vz = c.$3 - a.$3;
    final nx = uy * vz - uz * vy,
        ny = uz * vx - ux * vz,
        nz = ux * vy - uy * vx;
    final inv = 1 / math.sqrt(nx * nx + ny * ny + nz * nz);
    for (final p in [a, b, c, ?d]) {
      mesh.positions.addAll([p.$1, p.$2, p.$3]);
      mesh.normals.addAll([nx * inv, ny * inv, nz * inv]);
    }
    mesh.indices.addAll([i, i + 1, i + 2]);
    if (d != null) {
      mesh.indices.addAll([i, i + 2, i + 3]);
    }
  }

  /// x、z 为底面中心，y 为底面标高。
  void box(
    int color,
    double x,
    double y,
    double z,
    double width,
    double height,
    double depth,
  ) {
    if (obstacles != null) {
      if (y < 2 && y + height > .28) {
        block(x, z, width, depth);
      }
      return;
    }
    final l = x - width / 2,
        r = x + width / 2,
        f = z + depth / 2,
        b = z - depth / 2;
    final a0 = point(l, y, f),
        b0 = point(r, y, f),
        c0 = point(r, y, b),
        d0 = point(l, y, b);
    final a1 = point(l, y + height, f),
        b1 = point(r, y + height, f),
        c1 = point(r, y + height, b),
        d1 = point(l, y + height, b);
    face(color, a0, b0, b1, a1);
    face(color, b0, c0, c1, b1);
    face(color, c0, d0, d1, c1);
    face(color, d0, a0, a1, d1);
    face(color, a1, b1, c1, d1);
    if (y > 0) {
      face(color, d0, c0, b0, a0);
    }
  }

  void oval(
    int color,
    double x,
    double y,
    double z,
    double radius,
    double height,
  ) {
    final top = point(x, y + height, z), bottom = point(x, y, z);
    final count = distant ? 4 : 7;
    _Point rim(int index, double t) {
      final angle = index * math.pi * 2 / count;
      return point(
        x + radius * math.cos(angle),
        y + height * t,
        z + radius * math.sin(angle),
      );
    }

    for (var i = 0; i < count; i++) {
      final a = rim(i, .32), b = rim(i + 1, .32);
      final c = rim(i + 1, .68), d = rim(i, .68);
      face(color, bottom, a, b);
      face(color, a, d, c, b);
      face(color, top, c, d);
    }
  }

  // 自正脊向四边展开瓦面。坡度近檐口趋缓，四角在最后两段上挑。
  void roof(
    double y,
    double width,
    double depth,
    double rise, {
    int tile = _tile,
  }) {
    if (obstacles != null) {
      return;
    }
    final w = width / 2, d = depth / 2;
    final spans = distant ? 4 : 10;
    final courses = distant ? 2 : 5;
    _Point roofPoint(int edge, int index, double t, double offset) {
      final u = 2 * index / spans - 1;
      final a = w * (.58 + .42 * t), b = .06 + (d - .06) * t;
      final h =
          y + rise * ((1 - t) * (1 - t) + .33 * t * t * u * u * u * u) + offset;
      return switch (edge) {
        0 => point(-a, h, -b * u),
        1 => point(a * u, h, -b),
        2 => point(a, h, b * u),
        _ => point(-a * u, h, b),
      };
    }

    for (var edge = 0; edge < 4; edge++) {
      for (var i = 0; i < spans; i++) {
        for (var j = 0; j < courses; j++) {
          final t = j / courses, next = (j + 1) / courses;
          final a = roofPoint(edge, i, t, 0),
              b = roofPoint(edge, i + 1, t, 0),
              c = roofPoint(edge, i + 1, next, 0),
              d = roofPoint(edge, i, next, 0);
          final trim = i == 0 || i == spans - 1;
          face(trim ? _ridge : tile, a, b, c, d);
          if (j == courses - 1 || !distant) {
            final ab = roofPoint(edge, i, t, -.15),
                bb = roofPoint(edge, i + 1, t, -.15),
                cb = roofPoint(edge, i + 1, next, -.15),
                db = roofPoint(edge, i, next, -.15);
            face(_timber, db, cb, bb, ab);
            if (j == courses - 1) {
              face(_eave, d, c, cb, db);
            }
          }
        }
      }
    }
    box(_ridge, 0, y + rise - .08, 0, width * .64, .24, .24);
    for (final s in _sides) {
      box(_eave, s * width * .31, y + rise, 0, .16, .34, .22);
    }
  }

  void lamp(double x, double y, double z) {
    if (obstacles != null) {
      return;
    }
    box(_dark, x, y + .45, z, .055, .48, .055);
    oval(_paper, x, y, z, .23, .55);
    if (!distant) {
      box(_vermilion, x, y - .09, z, .18, .1, .18);
      box(_gold, x, y - .31, z, .05, .23, .05);
      box(_vermilion, x, y + .47, z, .21, .1, .21);
    }
  }

  void house({required bool upper, int wall = _plaster, int tile = _tile}) {
    if (obstacles != null) {
      block(0, 0, 7.7, 6.9);
      return;
    }
    final height = upper ? 6.0 : 3.3;
    box(_stone, 0, 0, 0, 7.7, .36, 6.9);
    box(wall, 0, .36, -.48, 7.4, height - .36, 5.2);
    box(_timber, 0, .32, 2.13, 7.5, .21, .15);
    box(_dark, 0, .36, 2.16, 1.75, 2.38, .13);
    for (final s in _sides) {
      box(_dark, s * 2.36, .95, 2.15, 2.12, 1.69, .14);
      box(_eave, s * 2.36, .9, 2.23, 2.23, .14, .21);
      if (!distant) {
        for (var i = -2; i <= 2; i++) {
          box(_timber, s * 2.36 + i * .38, 1, 2.23, .062, 1.6, .09);
        }
        box(_timber, s * 2.36, 2.18, 2.26, 2.07, .08, .1);
        box(_timber, s * .89, .36, 2.27, .16, 2.45, .21);
      }
      for (final x in [1.2, 3.49]) {
        box(_timber, s * x, .35, 3.23, .21, 2.82, .21);
        box(_slate, s * x, .34, 3.23, .37, .32, .37);
        box(_eave, s * x, 2.86, 3.23, .49, .27, .3);
      }
      lamp(s * 2.6, 2.07, 3.38);
    }
    box(_timber, 0, 3.06, 3.22, 7.49, .21, .25);
    box(_vermilion, 0, 2.52, 3.4, 2.09, .63, .14);
    box(_gold, 0, 2.58, 3.48, 1.92, .05, .04);
    if (upper) {
      roof(3.2, 8.03, 8.04, 1.08, tile: tile);
      box(_timber, 0, 4.05, 2.21, 7.44, .11, .22);
      for (final x in [-2.36, 0.0, 2.36]) {
        box(_dark, x, 4.35, 2.14, 1.55, 1.21, .11);
        box(_eave, x, 4.31, 2.21, 1.72, .09, .24);
        if (!distant) {
          box(_timber, x, 4.36, 2.24, .089, 1.19, .12);
          box(_timber, x, 5.23, 2.24, 1.53, .089, .11);
        }
      }
    }
    roof(height, 8.11, 8.37, 1.68, tile: tile);
  }

  void gate() {
    for (final side in _sides) {
      for (final offset in [3.7, 6.32]) {
        final x = side * offset;
        box(_slate, x, 0, 0, .83, .69, .84);
        box(_vermilion, x, .67, 0, .41, 5.3, .44);
        box(_eave, x, 5.38, 0, .9, .33, .78);
      }
      lamp(side * 2.61, 4.19, 0);
    }
    box(_jade, 0, 5.09, 0, 13.6, .55, .64);
    box(_gold, 0, 5.04, 0, 13.7, .11, .66);
    box(_vermilion, 0, 4.65, 0, 3.7, 1.01, .82);
    roof(5.72, 15, 4, 1.36);
    box(_vermilion, 0, 6.41, 0, 6.39, 1.35, 1.26);
    roof(7.65, 8.6, 3.8, 1.18);
  }

  void stall(int cloth) {
    if (obstacles != null) {
      block(0, 0, 2.5, 1.26);
      return;
    }
    box(_timber, 0, .12, 0, 2.3, .76, 1.1);
    box(_eave, 0, .88, 0, 2.5, .09, 1.26);
    for (final s in _sides) {
      box(_timber, s * 1.06, 0, 0, .1, 2.43, .11);
      box(_gold, s * .57, .98, .06, .86, .23, .7);
    }
    for (var i = -3; i <= 3; i++) {
      box(i.isEven ? cloth : _plaster, i * .4, 2.35, 0, .399, .14, 1.9);
      box(i.isEven ? cloth : _plaster, i * .4, 2.08, .92, .399, .29, .08);
    }
  }

  void pine(double x, double y, double z, double size, int color) {
    if (obstacles != null) {
      block(x, z, .4, .4);
      return;
    }
    final sides = distant ? 4 : 6;
    final h = size * .48;
    if (!distant) {
      box(_timber, x, y - .2, z, .22, h, .22);
    }
    for (var layer = 0; layer < (distant ? 1 : 2); layer++) {
      final tip = point(x, y + size * (1 - layer * .28), z);
      final r = size * (.22 + layer * .06);
      _Point edge(int i) {
        final t = math.pi * 2 * i / sides;
        return point(
          x + math.cos(t) * r,
          y + (distant ? -.25 : size * (.38 - layer * .23)),
          z + math.sin(t) * r,
        );
      }

      for (var i = 0; i < sides; i++) {
        face(color, tip, edge(i + 1), edge(i));
      }
    }
  }

  void cherry(double x, double z) {
    if (obstacles != null) {
      block(x, z, .4, .4);
      return;
    }
    box(_timber, x, 0, z, .33, 3.1, .33);
    oval(0xe298a4, x, 2.14, z, 1.93, 2.46);
    if (!distant) {
      for (final s in _sides) {
        oval(0xf8c1bd, x + 1.27 * s, 2.1, z + s * .69, 1.23, 1.93);
      }
      oval(0xf8c1bd, x + .19, 3.1, z - .41, 1.31, 1.85);
    }
  }

  void landscape() {
    // 山脚以外的树木使用网格顶点作锚点，切换远近景时落点和山脊不动。
    final random = math.Random(seed);
    _Point vertex(double x, double z) {
      final distance = math.sqrt(x * x + z * z);
      final t = ((distance - 53) / 51).clamp(0.0, 1.0);
      final elevation =
          14 +
          5 * math.sin(x * .094 + seed % 23) +
          3 * math.sin(z * .18) +
          2 * math.cos(x * .31 + z * .16);
      return (x, t * t * elevation - .07, z);
    }

    for (var x = -116.0; x < 116; x += 4) {
      for (var z = -116.0; z < 116; z += 4) {
        final a = vertex(x, z),
            b = vertex(x, z + 4),
            c = vertex(x + 4, z + 4),
            d = vertex(x + 4, z);
        final color = a.$2 > 10 ? 0x668b73 : 0x92b080;
        face(color, a, b, c);
        face(color, a, c, d);
        if (x * x + z * z > 54 * 54 && random.nextDouble() < .52) {
          final size = 2.4 + random.nextDouble() * 4.1;
          final leaf = random.nextBool() ? 0x2d624d : 0x497962;
          if (!distant || size > 4) {
            pine(x, a.$2, z, size, leaf);
          }
        }
      }
    }
  }

  void people({double minZ = -32, double maxZ = 32, double lane = 3.16}) {
    final random = math.Random(seed);
    const coats = [_vermilion, _jade, 0x335790, 0x96518a, _gold];
    for (final s in _sides) {
      for (var group = -5; group <= 5; group++) {
        final z = group * 5.8 + random.nextDouble() * 3.4 - 1.7;
        final coat = coats[random.nextInt(coats.length)];
        if (z < minZ || z > maxZ) {
          continue;
        }
        person(s * (lane - .22 + random.nextDouble() * .42), z, coat);
        person(s * (lane + .68), z - .48 - random.nextDouble() * .4, coat);
        if (group.isOdd) {
          person(s * (lane + .39), z + .82, coat);
        }
      }
    }
  }

  void person(double x, double z, int color) {
    if (obstacles != null) {
      block(x, z, .52, .52);
      return;
    }
    if (distant) {
      box(color, x, 0, z, .43, 1.36, .35);
    } else {
      for (final s in _sides) {
        box(color, x + s * .11, 0, z, .15, .72, .17);
      }
      oval(color, x, .42, z, .26, 1.0);
    }
    oval(color, x, 1.34, z, .2, .41);
  }

  void street(bool crowd) {
    box(_slate, 0, -.18, 0, 14, .18, 81);
    if (!distant) {
      for (var i = -39; i <= 39; i++) {
        for (var j = -2; j <= 2; j++) {
          box(
            (i + j) % 3 == 0 ? 0x9ba2a1 : 0x969d9e,
            j * 2.2,
            0,
            i.toDouble(),
            2.18,
            .003,
            .98,
          );
        }
      }
    }
    final random = math.Random(seed);
    for (final s in _sides) {
      box(_stone, s * 6.33, 0, 0, 1.33, .19, 72);
      for (var i = -4; i <= 4; i++) {
        final z = 8.27 * i;
        at(
          s * 10.28,
          z,
          -s.toInt(),
          () => house(
            upper: i.isEven || random.nextBool(),
            wall: random.nextBool() ? _plaster : 0xe1bd91,
          ),
        );
        if (i.isOdd) {
          at(
            s * 5.03,
            z + (s * 1.9),
            -s.toInt(),
            () => stall(i % 4 == 1 ? _vermilion : _jade),
          );
        }
        cherry(s * 16.87, z);
        at(s * 23, z, s.toInt(), () => house(upper: false, tile: _dark));
        cherry(s * 30, z + 1.25);
      }
      at(0, s * 36, 0, gate);
      at(0, s * 45, 0, () => house(upper: true, wall: _vermilion));
      for (var i = -4; i <= 4; i++) {
        pine(i * 5.0, 0, s * 49, 3.5 + random.nextDouble() * 2, 0x497962);
      }
    }
    if (crowd) {
      people();
    }
  }

  void bridge() {
    if (obstacles != null) {
      return;
    }
    // 桥面沿 X 轴跨越河道，拱腹与桥面之间保留石砌厚度。
    final count = distant ? 6 : 14;
    double deck(double x) => 1.18 * (1 - x * x / 25);
    for (var i = 0; i < count; i++) {
      final x = 10 * i / count - 5, next = 10 * (i + 1) / count - 5;
      final a = deck(x), b = deck(next);
      face(
        _stone,
        point(x, a, 1.56),
        point(next, b, 1.56),
        point(next, b, -1.56),
        point(x, a, -1.56),
      );
      face(
        _slate,
        point(x, a - .47, -1.56),
        point(next, b - .47, -1.56),
        point(next, b - .47, 1.56),
        point(x, a - .47, 1.56),
      );
      for (final s in _sides) {
        final h = math.max(a, b);
        final z = 1.56 * s;
        final left = s > 0 ? x : next, right = s > 0 ? next : x;
        face(
          _slate,
          point(left, deck(left) - .47, z),
          point(right, deck(right) - .47, z),
          point(right, deck(right), z),
          point(left, deck(left), z),
        );
        box(_stone, x, a - .12, z, .16, .94, .19);
        box(_stone, (x + next) / 2, h + .55, z, next - x + .08, .12, .19);
        if (i == count - 1) {
          box(_stone, next, b - .12, z, .16, .94, .19);
        }
      }
    }
  }

  void pagoda() {
    if (obstacles != null) {
      block(0, 0, 8.2, 7.81);
      return;
    }
    box(_stone, 0, 0, 0, 8.2, .58, 7.81);
    for (var i = 0; i < 4; i++) {
      final y = .58 + i * 3.0, w = 6.8 - i * .94;
      box(_vermilion, 0, y, 0, w, 2.68, w);
      for (final s in _sides) {
        box(_dark, s * w * .26, y + .4, w / 2, .91, 1.53, .12);
        box(_eave, s * w * .47, y, w / 2, .21, 2.48, .28);
      }
      roof(y + 2.34, w + 2.2, w + 2.14, 1.2);
    }
    box(_gold, 0, 12.9, 0, .28, 2.8, .28);
    oval(_gold, 0, 14.41, 0, .43, .79);
  }

  void canal(bool crowd) {
    box(_stone, 0, -.22, 0, 10.2, .22, 84);
    box(_slate, 0, -.2, 0, 8.95, .21, 83);
    for (final s in _sides) {
      final bank = s * 9.93;
      if (obstacles != null) {
        // 地面动作不跨水面，拱桥需单独绘制带高度的三维路径。
        block(bank, 0, 9.78, 84);
      }
      box(0x539cab, bank, -.08, 0, 9.78, .058, 84);
      box(_slate, s * 15.82, -.25, 0, 2.18, .44, 84);
      box(_stone, s * 14.94, .19, 0, .48, .12, 84);
      for (var i = -4; i <= 4; i++) {
        final z = i * 8.53;
        at(
          s * 20.38,
          z,
          -s.toInt(),
          () => house(upper: i % 3 != 0, wall: 0xfffaeb, tile: _dark),
        );
        at(
          s * 30.25,
          z,
          s.toInt(),
          () => house(upper: i.isOdd, wall: 0xfffaeb, tile: _dark),
        );
        cherry(s * 36.28, z);
      }
      for (final z in [-26.0, -9.0, 12.0, 29.0]) {
        at(bank, z, 0, bridge);
      }
      for (final z in [-34.0, -19.0, -2.0, 6.0, 20.0, 36.0]) {
        if (z < 0 || s > 0) {
          cherry(s * 4.41, z);
        } else {
          at(s * 4.66, z, 0, () => lampPost(0, 0));
        }
      }
      // 水纹在固定高度，避免动画干扰走位和分镜采样。
      final rng = math.Random(seed);
      for (var i = 0; i < (distant ? 20 : 93); i++) {
        final x = bank + rng.nextDouble() * 8 - 4,
            z = rng.nextDouble() * 82 - 41;
        final w = .25 + rng.nextDouble() * .73;
        face(
          0x8cc8c7,
          point(x, -.015, z),
          point(x + w, -.015, z),
          point(x + w, -.015, z - .11),
          point(x, -.015, z - .11),
        );
      }
      at(0, s * 42, 0, pagoda);
      at(s * 9.93, -44, 0, gate);
    }
    if (crowd) {
      people(lane: 2.95);
    }
  }

  void hall(double width) {
    if (obstacles != null) {
      block(0, 1, width + 2.4, 9.9);
      return;
    }
    final w = width * .5;
    for (var i = 0; i < 4; i++) {
      box(
        _stone,
        0,
        i * .21,
        1 - i * .28,
        width + 2.4 - i * .58,
        .21,
        9.9 - i * .29,
      );
    }
    box(_vermilion, 0, .84, -1, width - .38, 5.34, 6.3);
    for (var i = -3; i <= 3; i++) {
      final x = i * w / 3.65;
      box(_dark, x, .85, 2.16, w * .204, 3.86, .16);
      if (!distant) {
        for (final s in _sides) {
          box(_gold, x + s * w * .053, 1.7, 2.28, .05, 2.77, .07);
        }
      }
    }
    for (var i = 0; i < 8; i++) {
      final x = (i - 3.5) * w / 3.65;
      box(_stone, x, .83, 3.88, .72, .59, .72);
      box(_vermilion, x, 1.39, 3.88, .43, 4.27, .43);
      box(_gold, x, 5.27, 3.88, .79, .31, .73);
      box(_jade, x, 5.58, 3.88, 1.21, .4, .93);
    }
    box(_vermilion, 0, 5.94, 3.88, width, .52, .71);
    box(_jade, 0, 4.89, 4.11, 4.0, 1.45, .54);
    for (final side in _sides) {
      lamp(side * w * .52, 4.64, 4.39);
      lamp(side * w * .8, 4.64, 4.39);
    }
    roof(6.32, width + 3, 12.1, 2.47, tile: _dark);
    box(_vermilion, 0, 7.36, 0, width * .71, 2.21, 5.74);
    roof(9, width * .87, 8.9, 2.19, tile: _dark);
  }

  void temple(bool crowd) {
    box(_stone, 0, -.24, 0, 61, .24, 88);
    box(_slate, 0, 0, 8, 12, .012, 65);
    for (final z in [31.0, -11.0]) {
      at(0, z, 0, gate);
      for (final s in _sides) {
        box(_vermilion, s * 18, 0, z, 23.7, 4.12, .63);
        box(_tile, s * 18, 4.12, z, 23.94, .35, 1.1);
      }
    }
    at(0, -26, 0, () => hall(22));
    at(0, -43, 0, () => hall(29));
    for (final s in _sides) {
      box(_vermilion, s * 30, 0, 0, .78, 4.32, 89);
      box(_tile, s * 30, 4.32, 0, 1.21, .31, 89);
      at(s * 19.8, 9, -s.toInt(), () => hall(19));
      at(s * 20, -29, 0, pagoda);
      for (final z in [-19.0, -5.0, 6.0, 16.0, 25.0, 36.0]) {
        cherry(s * 10, z);
        at(s * 6.7, z, -s.toInt(), () => lampPost(0, 0));
      }
      for (var i = -7; i <= 7; i++) {
        pine(s * 33, 0, i * 6.0, i.isOdd ? 7 : 5.5, 0x2d624d);
      }
    }
    if (crowd) {
      people(minZ: -8, maxZ: 27);
    }
  }

  void lampPost(double x, double z) {
    box(_timber, x, 0, z, .16, 3.43, .16);
    box(_timber, x + .32, 3.3, z, .94, .13, .16);
    lamp(x + .62, 2.46, z);
  }

  void stroke(Map<String, dynamic> brush) {
    final points = brush['points'] as List;
    final kind = brush['kind'];
    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      final x = (p[0] as num).toDouble(), z = (p[1] as num).toDouble();
      switch (kind) {
        case 'tree':
          pine(x, 0, z, 4.6, 0x2d624d);
        case 'cherry':
          cherry(x, z);
        case 'lantern':
          lampPost(x, z);
        case 'wall':
        case 'paving':
          if (i == 0 && points.length > 1) {
            continue;
          }
          final previous = points[i == 0 ? 0 : i - 1];
          final dx = x - (previous[0] as num), dz = z - (previous[1] as num);
          final length = math.sqrt(dx * dx + dz * dz);
          final wall = kind == 'wall';
          final width = wall ? .34 : 1.8;
          final u = length == 0 ? 1.0 : dx / length,
              v = length == 0 ? 0.0 : dz / length;
          final a = length == 0 ? width / 2 : 0.0;
          if (obstacles != null && wall) {
            obstacles!.add(
              SetObstacle(x - dx / 2, z - dz / 2, length / 2 + a, .17, u, v),
            );
          }
          _Point corner(double along, double y, double across) =>
              (x + u * along - v * across, y, z + v * along + u * across);
          void slab(int color, double y, double top, double r) {
            final low = [
              corner(a, y, r),
              corner(a, y, -r),
              corner(-length - a, y, -r),
              corner(-length - a, y, r),
            ];
            final high = [for (final v in low) (v.$1, top, v.$3)];
            face(color, high[0], high[1], high[2], high[3]);
            for (var j = 0; j < 4; j++) {
              final next = (j + 1) % 4;
              face(color, low[j], low[next], high[next], high[j]);
            }
          }
          if (wall) {
            slab(_plaster, -.1, 2.1, .17);
            slab(_tile, 2.1, 2.25, .23);
          } else {
            slab(_stone, -.1, .028, .9);
          }
        default:
          throw ArgumentError.value(kind, 'kind');
      }
    }
  }
}
