// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'dialog_feedback_cases.dart' as w0_dialog_feedback;
import 'horizontal_wheel_scroll_cases.dart' as w1_horizontal_wheel_scroll;
import 'landscape_scope_cases.dart' as w2_landscape_scope;
import 'presentation_components_cases.dart' as w3_presentation_components;
import 'resizable_pane_divider_cases.dart' as w4_resizable_pane_divider;
import 'reveric_button_cases.dart' as w5_reveric_button;
import 'reveric_checkbox_cases.dart' as w6_reveric_checkbox;

void main() {
  group('dialog_feedback', w0_dialog_feedback.main);
  group('horizontal_wheel_scroll', w1_horizontal_wheel_scroll.main);
  group('landscape_scope', w2_landscape_scope.main);
  group('presentation_components', w3_presentation_components.main);
  group('resizable_pane_divider', w4_resizable_pane_divider.main);
  group('reveric_button', w5_reveric_button.main);
  group('reveric_checkbox', w6_reveric_checkbox.main);
}
