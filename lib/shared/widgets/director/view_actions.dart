// 职责: 操作导演观察视角，仅在明确新建或对齐机位时写入镜头数据。
// 关联文件:
//   lib/shared/widgets/director/viewport.dart
//   lib/shared/widgets/director/workspace.dart
//   lib/shared/widgets/director/sidebar.dart
//   lib/shared/services/director/session.dart
import 'package:flutter/foundation.dart';
import 'package:vector_math/vector_math.dart' as v;

import '../../models/director/document.dart';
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

  List<double> _xyz(v.Vector3 p) => [p.x, p.y, p.z];

  void addCamera(String name) => session.attempt(() {
    final camera = DirectorDocument.newCamera(
      name,
      _xyz(view.eye),
      _xyz(view.target),
      35,
    );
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
