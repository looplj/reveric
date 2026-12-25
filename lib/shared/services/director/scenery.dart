// 职责: 将同材质布景上传为不可变网格，按相机视野切换近远景细节。
// 关联文件:
//   lib/shared/services/director/scene_builder.dart
//   lib/shared/services/director/sets.dart
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as v;

import '../../models/director/document.dart';
import 'camera.dart';
import 'sets.dart';
import 'walkers.dart';

/// 地形单独缓存。将静态物体按空间分块，编辑时只让变化的区块重新上传。
/// 每个场景有自己的节点，多个视口和导出共享不可变的几何与材质。
class Scenery {
  static final _recent = <(String, bool), WeakReference<_Geometry>>{};
  final _parts = <_Part>[];

  Scenery(Json world, {bool retainCpuData = false}) {
    _recent.removeWhere((_, value) => value.target == null);
    void add(String key, _Geometry Function() create) {
      // 实时视口释放 CPU 顶点，离线导出保留它们。两种上传结果不能共用。
      final slot = (key, retainCpuData);
      final geometry = _recent[slot]?.target ?? create();
      _recent[slot] = WeakReference(geometry);
      _parts.add(_Part(geometry));
    }

    if (world['ground'] == 'terrain') {
      final terrain = {'seed': world['seed'], 'terrain': world['terrain']};
      final flatCells = terrainFlatCells(world);
      add(
        jsonEncode([terrain, flatCells]),
        () => _Geometry.terrain(terrain, flatCells, retainCpuData),
      );
    }
    final cells = <(int, int), List<Json>>{};
    for (final item in visibleSetItems(world)) {
      if (item['kind'] == 'route') {
        continue;
      }
      final p = item['points'][0];
      final key = ((p[0] / 64).floor() as int, (p[1] / 64).floor() as int);
      (cells[key] ??= []).add(item);
    }
    for (final items in cells.values) {
      add(jsonEncode(items), () => _Geometry.items(items, retainCpuData));
    }
  }

  void apply(Scene scene, DirectorCamera camera) {
    final tangent = math.tan(camera.fovRadiansY / 2);
    for (final part in _parts) {
      part.apply(scene, camera.position, tangent);
    }
  }
}

class _Part {
  final _Geometry geometry;
  final _levels = <bool, Node>{};
  bool? _current;
  _Part(this.geometry);

  void apply(Scene scene, v.Vector3 eye, double tangent) {
    final distant = geometry.distance(eye) * tangent > 17;
    if (distant == _current) {
      return;
    }
    final level = _levels.putIfAbsent(distant, () {
      final root = Node(name: distant ? 'set-far' : 'set-near');
      for (final mesh in geometry.level(distant)) {
        root.add(
          Node(mesh: mesh)
            ..raycastable = false
            ..shadowStatic = true,
        );
      }
      return root;
    });
    if (_current != null) {
      scene.remove(_levels[_current]!);
    }
    scene.add(level);
    _current = distant;
  }
}

class _Geometry {
  final Json? terrain;
  final List<Json> items;
  final _levels = <bool, List<Mesh>>{};
  double _left = double.infinity, _right = double.negativeInfinity;
  double _near = double.infinity, _far = double.negativeInfinity;

  final int? flatCells;
  final bool retainCpuData;
  _Geometry.terrain(this.terrain, this.flatCells, this.retainCpuData)
    : items = const [];
  _Geometry.items(this.items, this.retainCpuData)
    : terrain = null,
      flatCells = null {
    for (final item in items) {
      for (final p in item['points']) {
        final x = (p[0] as num).toDouble(), z = (p[1] as num).toDouble();
        _left = math.min(_left, x);
        _right = math.max(_right, x);
        _near = math.min(_near, z);
        _far = math.max(_far, z);
      }
    }
  }

  double distance(v.Vector3 eye) {
    if (terrain != null) {
      final half = (terrain!['terrain']['size'] as num).toDouble() / 2;
      final dx = eye.x - eye.x.clamp(-half, half);
      final dz = eye.z - eye.z.clamp(-half, half);
      return math.sqrt(dx * dx + eye.y * eye.y + dz * dz);
    }
    final dx = eye.x - eye.x.clamp(_left, _right);
    final dz = eye.z - eye.z.clamp(_near, _far);
    return math.sqrt(dx * dx + eye.y * eye.y + dz * dz);
  }

  List<Mesh> level(bool distant) => _levels.putIfAbsent(distant, () {
    final batches = terrain == null
        ? buildItems(items, distant: distant)
        : buildTerrain(terrain!, distant: distant, flatCells: flatCells);
    return batches.map((batch) => _upload(batch, retainCpuData)).toList();
  });
}

Mesh _upload(SetMesh batch, bool retainCpuData) {
  final geometry = MeshGeometry.fromArrays(
    positions: batch.positions,
    normals: batch.normals,
    indices: batch.indices,
    retainCpuData: retainCpuData,
  );
  double linear(int shift) {
    final c = ((batch.color >> shift) & 255) / 255;
    return c <= .04045
        ? c / 12.92
        : math.pow((c + .055) / 1.055, 2.4).toDouble();
  }

  final color = v.Vector4(linear(16), linear(8), linear(0), 1);
  final material = PhysicallyBasedMaterial()
    ..baseColorFactor = color
    ..metallicFactor = 0
    ..roughnessFactor = .84;
  if (batch.emissive) {
    material.emissiveFactor = color;
  }
  return Mesh(geometry, material);
}

/// 角色运动与静态几何分开求值，同色行人仅上传一套身体、腿部网格。
class PassersBy {
  final _walkers = <(Walker, Node, Node, Node)>[];
  PassersBy(
    Scene scene,
    Map<String, dynamic> world,
    List<Map<String, dynamic>> objects, {
    bool retainCpuData = false,
  }) {
    final meshes = <(int, bool), List<Mesh>>{};
    for (final walker in buildWalkers(world, objects: objects)) {
      Node create(bool leg) {
        final parts = meshes.putIfAbsent(
          (walker.color, leg),
          () => (leg ? walkerLeg(walker.color) : walkerBody(walker.color))
              .map((batch) => _upload(batch, retainCpuData))
              .toList(),
        );
        final root = Node();
        for (final mesh in parts) {
          root.add(Node(mesh: mesh)..raycastable = false);
        }
        return root;
      }

      final body = create(false);
      final left = create(true)
        ..position = v.Vector3(-walkerHipOffset, walkerHipY, 0);
      final right = create(true)
        ..position = v.Vector3(walkerHipOffset, walkerHipY, 0);
      body.add(left);
      body.add(right);
      scene.add(body);
      _walkers.add((walker, body, left, right));
    }
  }

  void apply(double seconds) {
    for (final (walker, body, left, right) in _walkers) {
      final p = walker.pose(seconds);
      body.position = v.Vector3(p.x, p.y, p.z);
      body.rotation = v.Quaternion.axisAngle(v.Vector3(0, 1, 0), p.yaw);
      left.rotation = v.Quaternion.axisAngle(v.Vector3(1, 0, 0), p.stride);
      right.rotation = v.Quaternion.axisAngle(v.Vector3(1, 0, 0), -p.stride);
    }
  }

  void dispose(Scene scene) {
    for (final (_, body, _, _) in _walkers) {
      scene.remove(body);
    }
    _walkers.clear();
  }
}
