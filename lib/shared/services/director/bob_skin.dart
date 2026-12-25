// 职责: 将导演台当前帧的蒙皮演员烘焙为 Bob 静帧使用的世界坐标网格。
// 关联文件:
//   lib/shared/services/director/actor_models.dart
//   lib/shared/services/director/scene_builder.dart
//   lib/shared/services/director/bob_geometry.dart
//   lib/shared/services/director/bob_runner.dart
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as v;

import 'bob_runner.dart';

/// 骨骼的全局矩阵已包含演员根节点，调用方只需再做世界到 Bob 的变换。
MeshData bakeBobSkin(SkinnedGeometry geometry, Skin skin) {
  // scene3d 的 extractMeshData 只复制绑定姿态，关节编号和权重仅保留在
  // SkinnedGeometry 的交错顶点末尾。与 flutter_scene_skin_vertices.comp
  // 一致，每顶点 26 个 float，前 18 个是普通顶点属性。
  const stride = 26, jointsOffset = 18, weightsOffset = 22;
  // ignore: invalid_use_of_internal_member
  final data = geometry.cpuMeshData;
  final bytes = data.vertices;
  if (geometry.morphTargets != null ||
      bytes == null ||
      bytes.lengthInBytes !=
          data.vertexCount * stride * Float32List.bytesPerElement) {
    throw const BobException('unsupported', 'Unsupported actor vertex layout.');
  }
  if (skin.joints.isEmpty ||
      skin.joints.length != skin.inverseBindMatrices.length) {
    throw const BobException('unsupported', 'Invalid actor skin binding.');
  }
  final matrices = <Float32List>[];
  for (var i = 0; i < skin.joints.length; i++) {
    final joint = skin.joints[i];
    if (joint == null) {
      throw BobException('unsupported', 'Missing actor joint $i.');
    }
    matrices.add(
      joint.globalTransform.multiplied(skin.inverseBindMatrices[i]).storage,
    );
  }

  // 只改提取出的副本。多个演员会共用同一个模板几何体，各自有独立的骨架。
  final mesh = geometry.extractMeshData();
  final vertices = Float32List.sublistView(bytes);
  final normals = mesh.normals!, tangents = mesh.tangents;
  final blend = v.Matrix4.zero();
  final normalMatrix = v.Matrix3.zero();
  final vector = v.Vector3.zero();
  for (var i = 0; i < mesh.vertexCount; i++) {
    final base = i * stride;
    final w = base + weightsOffset;
    final sum =
        vertices[w] + vertices[w + 1] + vertices[w + 2] + vertices[w + 3];
    blend.setZero();
    for (var slot = 0; slot < 4; slot++) {
      // GPU 会归一化权重；全零权重按第一个关节计算。
      final raw = vertices[w + slot];
      if (!raw.isFinite || raw < 0) {
        throw BobException('unsupported', 'Invalid weight $slot at vertex $i.');
      }
      final weight = sum == 0 ? (slot == 0 ? 1.0 : 0.0) : raw / sum;
      if (weight == 0) {
        continue;
      }
      final joint = vertices[base + jointsOffset + slot];
      if (joint < 0 ||
          joint >= matrices.length ||
          joint != joint.truncateToDouble()) {
        throw BobException('unsupported', 'Invalid joint $slot at vertex $i.');
      }
      final matrix = matrices[joint.toInt()];
      for (var j = 0; j < 16; j++) {
        blend.storage[j] += weight * matrix[j];
      }
    }
    vector.copyFromArray(mesh.positions, i * 3);
    blend.transform3(vector).copyIntoArray(mesh.positions, i * 3);

    // 法线按混合矩阵的逆转置变换。矩阵退化时沿用着色器的线性变换。
    blend.copyRotation(normalMatrix);
    final determinant = normalMatrix.invert();
    if (determinant != 0) {
      normalMatrix.transpose();
    }
    vector.copyFromArray(normals, i * 3);
    normalMatrix.transform(vector)
      ..normalize()
      ..copyIntoArray(normals, i * 3);
    if (tangents != null) {
      vector.copyFromArray(tangents, i * 4);
      blend.rotate3(vector)
        ..normalize()
        ..copyIntoArray(tangents, i * 4);
      if (determinant < 0) {
        tangents[i * 4 + 3] *= -1;
      }
    }
  }
  return mesh;
}
