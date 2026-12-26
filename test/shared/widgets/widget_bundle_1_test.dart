// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'agent_skill_export_dialog_cases.dart' as w0_agent_skill_export_dialog;
import 'agent_skill_import_source_form_cases.dart'
    as w1_agent_skill_import_source_form;
import 'ai_feedback_dialog_cases.dart' as w2_ai_feedback_dialog;
import 'app_background_cases.dart' as w3_app_background;
import 'app_startup_gate_cases.dart' as w4_app_startup_gate;
import 'community_group_dialog_cases.dart' as w5_community_group_dialog;
import 'confirm_dialog_cases.dart' as w6_confirm_dialog;
import 'frame_safe_text_editing_value_builder_cases.dart'
    as w7_frame_safe_text_editing_value_builder;
import 'name_assistant_button_cases.dart' as w8_name_assistant_button;

void main() {
  group('agent_skill_export_dialog', w0_agent_skill_export_dialog.main);
  group(
    'agent_skill_import_source_form',
    w1_agent_skill_import_source_form.main,
  );
  group('ai_feedback_dialog', w2_ai_feedback_dialog.main);
  group('app_background', w3_app_background.main);
  group('app_startup_gate', w4_app_startup_gate.main);
  group('community_group_dialog', w5_community_group_dialog.main);
  group('confirm_dialog', w6_confirm_dialog.main);
  group(
    'frame_safe_text_editing_value_builder',
    w7_frame_safe_text_editing_value_builder.main,
  );
  group('name_assistant_button', w8_name_assistant_button.main);
}
