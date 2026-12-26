// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'spawn_agent_row_identity_cases.dart' as w0_spawn_agent_row_identity;
import 'studio_image_custom_parameters_cases.dart'
    as w1_studio_image_custom_parameters;
import 'studio_image_model_selector_cases.dart'
    as w2_studio_image_model_selector;
import 'tool_approval_card_cases.dart' as w3_tool_approval_card;
import 'tool_permission_ui_cases.dart' as w4_tool_permission_ui;
import 'user_respecting_auto_scroll_controller_cases.dart'
    as w5_user_respecting_auto_scroll_controller;

void main() {
  group('spawn_agent_row_identity', w0_spawn_agent_row_identity.main);
  group(
    'studio_image_custom_parameters',
    w1_studio_image_custom_parameters.main,
  );
  group('studio_image_model_selector', w2_studio_image_model_selector.main);
  group('tool_approval_card', w3_tool_approval_card.main);
  group('tool_permission_ui', w4_tool_permission_ui.main);
  group(
    'user_respecting_auto_scroll_controller',
    w5_user_respecting_auto_scroll_controller.main,
  );
}
