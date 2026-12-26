// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'scene_recognition_cases.dart' as w0_scene_recognition;
import 'selection_layer_cases.dart' as w1_selection_layer;
import 'speech_options_cases.dart' as w2_speech_options;
import 'style_editor_cases.dart' as w3_style_editor;
import 'style_picker_cases.dart' as w4_style_picker;
import 'task_status_cases.dart' as w5_task_status;
import 'text_node_selection_cases.dart' as w6_text_node_selection;
import 'text_view_cases.dart' as w7_text_view;
import 'view_panel_cases.dart' as w8_view_panel;

void main() {
  group('scene_recognition', w0_scene_recognition.main);
  group('selection_layer', w1_selection_layer.main);
  group('speech_options', w2_speech_options.main);
  group('style_editor', w3_style_editor.main);
  group('style_picker', w4_style_picker.main);
  group('task_status', w5_task_status.main);
  group('text_node_selection', w6_text_node_selection.main);
  group('text_view', w7_text_view.main);
  group('view_panel', w8_view_panel.main);
}
