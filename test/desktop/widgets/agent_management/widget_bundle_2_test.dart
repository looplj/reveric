// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'agent_rule_guard_repro_cases.dart' as w0_agent_rule_guard_repro;
import 'agent_rules_grid_page_delete_cases.dart'
    as w1_agent_rules_grid_page_delete;
import 'ai_shortcut_action_edit_panel_dirty_cases.dart'
    as w2_ai_shortcut_action_edit_panel_dirty;
import 'expert_team_page_cases.dart' as w3_expert_team_page;
import 'subagent_edit_panel_dirty_cases.dart' as w4_subagent_edit_panel_dirty;
import 'subagent_prompt_edit_panel_cases.dart' as w5_subagent_prompt_edit_panel;

void main() {
  group('agent_rule_guard_repro', w0_agent_rule_guard_repro.main);
  group('agent_rules_grid_page_delete', w1_agent_rules_grid_page_delete.main);
  group(
    'ai_shortcut_action_edit_panel_dirty',
    w2_ai_shortcut_action_edit_panel_dirty.main,
  );
  group('expert_team_page', w3_expert_team_page.main);
  group('subagent_edit_panel_dirty', w4_subagent_edit_panel_dirty.main);
  group('subagent_prompt_edit_panel', w5_subagent_prompt_edit_panel.main);
}
