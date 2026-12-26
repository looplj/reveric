// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'reveric_search_field_cases.dart' as w0_reveric_search_field;
import 'reveric_select_cases.dart' as w1_reveric_select;
import 'reveric_slidable_delete_cases.dart' as w2_reveric_slidable_delete;
import 'reveric_spinner_cases.dart' as w3_reveric_spinner;
import 'reveric_tags_editor_cases.dart' as w4_reveric_tags_editor;
import 'standard_controls_cases.dart' as w5_standard_controls;
import 'status_animation_clock_cases.dart' as w6_status_animation_clock;

void main() {
  group('reveric_search_field', w0_reveric_search_field.main);
  group('reveric_select', w1_reveric_select.main);
  group('reveric_slidable_delete', w2_reveric_slidable_delete.main);
  group('reveric_spinner', w3_reveric_spinner.main);
  group('reveric_tags_editor', w4_reveric_tags_editor.main);
  group('standard_controls', w5_standard_controls.main);
  group('status_animation_clock', w6_status_animation_clock.main);
}
