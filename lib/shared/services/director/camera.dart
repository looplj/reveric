// 职责: 在导演台的右手世界坐标与 Flutter 视口逻辑像素之间转换。
// 关联文件:
//   lib/shared/services/director/scene_builder.dart
//   lib/shared/widgets/director/viewport.dart
import 'dart:ui' show Offset, Size;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as v;

class DirectorCamera extends PerspectiveCamera {
  DirectorCamera({
    super.position,
    super.target,
    super.fovRadiansY,
    super.fovNear = 0.05,
    super.fovFar = 200,
  });

  Offset? worldToOffset(v.Vector3 point, Size size) =>
      worldToScreen(point, size.toSize2D())?.toOffset();

  v.Ray offsetToRay(Offset offset, Size size) =>
      screenPointToRay(offset.toVector2(), size.toSize2D());
}
