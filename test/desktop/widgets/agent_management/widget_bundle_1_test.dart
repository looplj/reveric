// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'agent_rule_copy_dialog_cases.dart' as w0_agent_rule_copy_dialog;
import 'agent_rule_create_after_guard_cases.dart'
    as w1_agent_rule_create_after_guard;
import 'agent_rule_edit_panel_back_cases.dart' as w2_agent_rule_edit_panel_back;
import 'agent_rule_edit_panel_dirty_cases.dart'
    as w3_agent_rule_edit_panel_dirty;
import 'agent_rule_edit_panel_focus_cases.dart'
    as w4_agent_rule_edit_panel_focus;
import 'agent_rule_edit_panel_layout_cases.dart'
    as w5_agent_rule_edit_panel_layout;
import 'agent_rule_edit_panel_save_cases.dart' as w6_agent_rule_edit_panel_save;

void main() {
  group('agent_rule_copy_dialog', w0_agent_rule_copy_dialog.main);
  group('agent_rule_create_after_guard', w1_agent_rule_create_after_guard.main);
  group('agent_rule_edit_panel_back', w2_agent_rule_edit_panel_back.main);
  group('agent_rule_edit_panel_dirty', w3_agent_rule_edit_panel_dirty.main);
  group('agent_rule_edit_panel_focus', w4_agent_rule_edit_panel_focus.main);
  group('agent_rule_edit_panel_layout', w5_agent_rule_edit_panel_layout.main);
  group('agent_rule_edit_panel_save', w6_agent_rule_edit_panel_save.main);
}
