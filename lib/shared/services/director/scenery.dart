// 职责: 将同材质布景上传为不可变网格，按相机视野切换近远景细节。
// 关联文件:
//   lib/shared/services/director/scene_builder.dart
//   lib/shared/services/director/sets.dart
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as v;

import 'camera.dart';
import 'sets.dart';
import 'walkers.dart';

/// 多个视口和导出可共用几何，父节点、可见性和选择状态归各场景独有。
class Scenery {
  final _Geometry _geometry;
  final _levels = <bool, Node>{};
  bool? _current;

  Scenery(Map<String, dynamic> world) : _geometry = _Geometry.forWorld(world);

  void apply(Scene scene, DirectorCamera camera) {
    // 依据场景中心在画面内的投影大小选择细节，长焦远拍保留近景装饰。
    final distance = camera.position.length;
    final distant = distance * math.tan(camera.fovRadiansY / 2) > 17;
    if (distant == _current) {
      return;
    }
    final level = _levels.putIfAbsent(distant, () {
      final root = Node(name: distant ? 'set-far' : 'set-near');
      for (final mesh in _geometry.level(distant)) {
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
  // 仅弱引用最近使用的布景，所有视口关闭后不再保留 GPU 缓冲。
  static WeakReference<_Geometry>? _last;
  final String key;
  final Map<String, dynamic> world;
  final _levels = <bool, List<Mesh>>{};

  _Geometry(this.key, this.world);

  static _Geometry forWorld(Map<String, dynamic> world) {
    final key = jsonEncode([
      world['template'],
      world['seed'],
      world['crowd'],
      world['brushes'],
    ]);
    final previous = _last?.target;
    if (previous != null && previous.key == key) {
      return previous;
    }
    final next = _Geometry(key, world);
    _last = WeakReference(next);
    return next;
  }

  List<Mesh> level(bool distant) => _levels.putIfAbsent(
    distant,
    () => [
      for (final batch in buildSet(world, distant: distant)) _upload(batch),
    ],
  );
}

Mesh _upload(SetMesh batch) {
  // 只改本次生成的索引，反向绕序以匹配导演台右手机位，保留向外法线。
  final indices = batch.indices;
  for (var i = 0; i < indices.length; i += 3) {
    final b = indices[i + 1];
    indices[i + 1] = indices[i + 2];
    indices[i + 2] = b;
  }
  final geometry = MeshGeometry.fromArrays(
    positions: batch.positions,
    normals: batch.normals,
    indices: indices,
    retainCpuData: false,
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
    List<Map<String, dynamic>> objects,
  ) {
    final meshes = <(int, bool), List<Mesh>>{};
    for (final walker in buildWalkers(world, objects: objects)) {
      Node create(bool leg) {
        final parts = meshes.putIfAbsent(
          (walker.color, leg),
          () => (leg ? walkerLeg(walker.color) : walkerBody(walker.color))
              .map(_upload)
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
      body.position = v.Vector3(p.x, 0, p.z);
      body.rotation = v.Quaternion.axisAngle(v.Vector3(0, 1, 0), p.yaw);
      left.rotation = v.Quaternion.axisAngle(v.Vector3(1, 0, 0), p.stride);
      right.rotation = v.Quaternion.axisAngle(v.Vector3(1, 0, 0), -p.stride);
    }
  }
}
