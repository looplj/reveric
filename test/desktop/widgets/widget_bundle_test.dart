// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'activation_failure_app_cases.dart' as w0_activation_failure_app;
import 'desktop_save_shortcut_cases.dart' as w1_desktop_save_shortcut;
import 'desktop_window_frame_cases.dart' as w2_desktop_window_frame;
import 'entity_graph_panel_toolbar_cases.dart' as w3_entity_graph_panel_toolbar;
import 'novel_form_dialog_ime_cases.dart' as w4_novel_form_dialog_ime;
import 'novel_form_quick_start_cases.dart' as w5_novel_form_quick_start;
import 'novel_import_dialog_cases.dart' as w6_novel_import_dialog;
import 'page_header_layout_cases.dart' as w7_page_header_layout;

void main() {
  group('activation_failure_app', w0_activation_failure_app.main);
  group('desktop_save_shortcut', w1_desktop_save_shortcut.main);
  group('desktop_window_frame', w2_desktop_window_frame.main);
  group('entity_graph_panel_toolbar', w3_entity_graph_panel_toolbar.main);
  group('novel_form_dialog_ime', w4_novel_form_dialog_ime.main);
  group('novel_form_quick_start', w5_novel_form_quick_start.main);
  group('novel_import_dialog', w6_novel_import_dialog.main);
  group('page_header_layout', w7_page_header_layout.main);
}
