// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'chapter_tree_order_cases.dart' as w0_chapter_tree_order;
import 'material_edit_dialog_cases.dart' as w1_material_edit_dialog;
import 'sidebar_collapse_button_cases.dart' as w2_sidebar_collapse_button;
import 'sidebar_virtualized_list_cases.dart' as w3_sidebar_virtualized_list;

void main() {
  group('chapter_tree_order', w0_chapter_tree_order.main);
  group('material_edit_dialog', w1_material_edit_dialog.main);
  group('sidebar_collapse_button', w2_sidebar_collapse_button.main);
  group('sidebar_virtualized_list', w3_sidebar_virtualized_list.main);
}
