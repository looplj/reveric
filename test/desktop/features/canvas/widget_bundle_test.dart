// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'canvas_action_toolbar_cases.dart' as w0_canvas_action_toolbar;
import 'canvas_detail_layer_cases.dart' as w1_canvas_detail_layer;
import 'canvas_scene_reference_cases.dart' as w2_canvas_scene_reference;
import 'edit_session_cases.dart' as w3_edit_session;
import 'export_preview_cases.dart' as w4_export_preview;
import 'export_cases.dart' as w5_export;
import 'layout_menu_cases.dart' as w6_layout_menu;

void main() {
  group('canvas_action_toolbar', w0_canvas_action_toolbar.main);
  group('canvas_detail_layer', w1_canvas_detail_layer.main);
  group('canvas_scene_reference', w2_canvas_scene_reference.main);
  group('edit_session', w3_edit_session.main);
  group('export_preview', w4_export_preview.main);
  group('export', w5_export.main);
  group('layout_menu', w6_layout_menu.main);
}
