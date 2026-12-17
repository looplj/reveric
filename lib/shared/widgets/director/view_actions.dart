// 职责: 操作导演观察视角，仅在明确新建或对齐机位时写入镜头数据。
// 关联文件:
//   lib/shared/widgets/director/viewport.dart
//   lib/shared/widgets/director/workspace.dart
//   lib/shared/widgets/director/sidebar.dart
//   lib/shared/services/director/session.dart
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:vector_math/vector_math.dart' as v;

import '../../models/director/document.dart';
import '../../models/director/properties.dart';
import '../../services/director/session.dart';
import 'viewport.dart';

class DirectorViewActions {
  const DirectorViewActions(this.session, this.view, this.showStage);

  final DirectorSession session;
  final ViewState view;
  final VoidCallback showStage;

  void explore({required bool aerial}) {
    session.pause();
    showStage();
    view.update(() {
      view.output = false;
      view.eye = aerial ? v.Vector3(24, 33, 42) : v.Vector3(0, 2.2, 5);
      view.target = aerial ? v.Vector3(0, 0, -8) : v.Vector3(0, 2.5, -12);
    });
  }

  void focusWorldItem(Json item) {
    final raw = item['points'];
    if (raw is! List || raw.isEmpty) {
      return;
    }
    var minX = double.infinity, maxX = double.negativeInfinity;
    var minZ = double.infinity, maxZ = double.negativeInfinity;
    for (final p in raw) {
      final x = (p[0] as num).toDouble();
      final z = (p[1] as num).toDouble();
      minX = math.min(minX, x);
      maxX = math.max(maxX, x);
      minZ = math.min(minZ, z);
      maxZ = math.max(maxZ, z);
    }
    final cx = (minX + maxX) / 2;
    final cz = (minZ + maxZ) / 2;
    final span = math.max(maxX - minX, maxZ - minZ);
    final scale = (item['scale'] as num? ?? 1).toDouble();
    final distance = math.max(10.0, math.max(span * 1.35, 10.0 * scale)).clamp(
      10.0,
      90.0,
    );
    final current = view.eye - view.target;
    final horizontal = math.sqrt(current.x * current.x + current.z * current.z);
    final dirX = horizontal > 0.2 ? current.x / horizontal : 0.6;
    final dirZ = horizontal > 0.2 ? current.z / horizontal : 0.8;
    session.pause();
    showStage();
    view.update(() {
      view.output = false;
      view.target = v.Vector3(cx, 1.5, cz);
      view.eye = v.Vector3(
        cx + dirX * distance,
        math.max(5.0, distance * 0.55),
        cz + dirZ * distance,
      );
    });
  }

  List<double> _xyz(v.Vector3 p) => [p.x, p.y, p.z];

  void addCamera(String name) => session.attempt(() {
    final camera = DirectorDocument.newCamera(
      name,
      _xyz(view.eye),
      _xyz(view.target),
      35,
    );
    final worldSize =
        (session.history.document.world?['terrain']?['size'] as num?)
            ?.toDouble();
    final distance = (view.eye - view.target).length;
    camera['far'] = math
        .max(
          worldSize == null ? 200.0 : math.max(400.0, worldSize * 2.0),
          (distance * 2.5).ceilToDouble(),
        )
        .clamp(200.0, cameraOpticsRanges['far']!.$2)
        .toDouble();
    session.history.execute((j) => (j['cameras'] as List).add(camera));
    session.select(camera['id']);
  });

  void alignCamera(String id) => session.attempt(
    () => session.history.placeCamera(
      id,
      _xyz(view.eye),
      _xyz(view.target),
      session.frame.value,
    ),
  );
}
