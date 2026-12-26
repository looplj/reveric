// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'center_select_cases.dart' as w0_center_select;
import 'depth_select_cases.dart' as w1_depth_select;
import 'entity_list_section_cases.dart' as w2_entity_list_section;
import 'graph_widget_export_cases.dart' as w3_graph_widget_export;
import 'graph_widget_cases.dart' as w4_graph_widget;

void main() {
  group('center_select', w0_center_select.main);
  group('depth_select', w1_depth_select.main);
  group('entity_list_section', w2_entity_list_section.main);
  group('graph_widget_export', w3_graph_widget_export.main);
  group('graph_widget', w4_graph_widget.main);
}
