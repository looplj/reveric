// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'actor_catalog_cases.dart' as w0_actor_catalog;
import 'camera_editing_cases.dart' as w1_camera_editing;
import 'controls_cases.dart' as w2_controls;
import 'gallery_host_cases.dart' as w3_gallery_host;
import 'layout_cases.dart' as w4_layout;
import 'path_editing_cases.dart' as w5_path_editing;
import 'pose_editing_cases.dart' as w6_pose_editing;
import 'props_cases.dart' as w7_props;
import 'timeline_cases.dart' as w8_timeline;
import 'workspace_cases.dart' as w9_workspace;

void main() {
  group('actor_catalog', w0_actor_catalog.main);
  group('camera_editing', w1_camera_editing.main);
  group('controls', w2_controls.main);
  group('gallery_host', w3_gallery_host.main);
  group('layout', w4_layout.main);
  group('path_editing', w5_path_editing.main);
  group('pose_editing', w6_pose_editing.main);
  group('props', w7_props.main);
  group('timeline', w8_timeline.main);
  group('workspace', w9_workspace.main);
}
