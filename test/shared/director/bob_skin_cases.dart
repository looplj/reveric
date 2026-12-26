// 职责: 验证离线蒙皮保留当前关节姿势、世界变换和顶点属性。
// 关联文件:
//   lib/shared/services/director/bob_skin.dart
//   lib/shared/services/director/actor_models.dart
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/director/bob_runner.dart';
import 'package:reveric/shared/services/director/bob_skin.dart';
import 'package:vector_math/vector_math.dart' as v;

// 只替代 GPU 缓冲区，骨骼和父子变换使用真实场景节点。
class _Vertex extends SkinnedGeometry {
  _Vertex({this.includeTangents = true});
  final bool includeTangents;
  final bytes = Float32List.fromList([
    2, 0, 0, // position
    0, 1, 0, // normal
    .25, .75, 0, 0, // UV0, UV1
    1, 1, 1, 1, // color
    1, 0, 0, 1, // tangent
    1, 0, 0, 0, // joints
    .375, .125, 0, 0, // weights
  ]);

  @override
  get cpuMeshData => (
    vertices: ByteData.sublistView(bytes),
    positions: null,
    texCoords: null,
    indices: null,
    // ignore: invalid_use_of_internal_member
    indexType: super.cpuMeshData.indexType,
    vertexCount: 1,
    indexCount: 0,
  );

  @override
  MeshData extractMeshData() => MeshData(
    vertexCount: 1,
    positions: bytes.sublist(0, 3),
    normals: bytes.sublist(3, 6),
    texCoords: bytes.sublist(6, 8),
    tangents: includeTangents ? bytes.sublist(14, 18) : null,
  );
}

void main() {
  late Skin skin;
  late Node elbow;

  setUp(() {
    final root = Node(
      localTransform: v.Matrix4.translationValues(5, 6, 7)
        ..scaleByDouble(2, 1, 1, 1),
    );
    elbow = Node(
      localTransform: v.Matrix4.translationValues(1, 0, 0)
        ..rotateZ(math.pi / 2),
    );
    root.add(elbow);
    skin = Skin()
      ..joints.addAll([root, elbow])
      ..inverseBindMatrices.addAll([
        v.Matrix4.identity(),
        v.Matrix4.translationValues(-1, 0, 0),
      ]);
  });

  test(
    'bakes the current weighted pose once without changing the shared mesh',
    () {
      final geometry = _Vertex();
      final posed = bakeBobSkin(geometry, skin);
      // 屈肘后手腕落在 (7, 7, 7)，伸直时在 (9, 6, 7)，按 3:1 混合。
      expect(posed.positions, [7.5, 6.75, 7]);
      expect(posed.texCoords, [.25, .75]);
      expect(posed.normals![0], closeTo(-3 / math.sqrt(13), 1e-6));
      expect(posed.normals![1], closeTo(2 / math.sqrt(13), 1e-6));
      expect(posed.tangents![0], closeTo(2 / math.sqrt(13), 1e-6));
      expect(posed.tangents![1], closeTo(3 / math.sqrt(13), 1e-6));

      elbow.localTransform = v.Matrix4.translationValues(1, 0, 0);
      expect(bakeBobSkin(geometry, skin).positions, [9, 6, 7]);
      expect(posed.positions, [7.5, 6.75, 7]);
      expect(geometry.extractMeshData().positions, [2, 0, 0]);
    },
  );

  test('zero weights use the first joint slot as in the scene shader', () {
    final geometry = _Vertex()..bytes.fillRange(22, 26, 0);
    expect(bakeBobSkin(geometry, skin).positions, [7, 7, 7]);
  });

  test('handles skinned meshes without tangents', () {
    final posed = bakeBobSkin(_Vertex(includeTangents: false), skin);
    expect(posed.positions, [7.5, 6.75, 7]);
    expect(posed.tangents, isNull);
  });

  test(
    'rejects unreadable or unbound skins instead of exporting a bind pose',
    () {
      final unsupported = throwsA(
        isA<BobException>().having((e) => e.code, 'code', 'unsupported'),
      );
      expect(() => bakeBobSkin(SkinnedGeometry(), skin), unsupported);
      final geometry = _Vertex()..bytes[18] = 4;
      expect(() => bakeBobSkin(geometry, skin), unsupported);
      expect(() => bakeBobSkin(_Vertex()..bytes[22] = -1, skin), unsupported);
      skin.joints[1] = null;
      expect(() => bakeBobSkin(_Vertex(), skin), unsupported);
    },
  );
}
