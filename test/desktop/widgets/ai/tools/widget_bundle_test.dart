// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'ask_user_card_cases.dart' as w0_ask_user_card;
import 'create_tool_card_body_cases.dart' as w1_create_tool_card_body;
import 'plugin_tool_card_body_cases.dart' as w2_plugin_tool_card_body;
import 'run_map_tool_card_cases.dart' as w3_run_map_tool_card;
import 'run_production_tool_card_cases.dart' as w4_run_production_tool_card;
import 'tool_activity_group_cases.dart' as w5_tool_activity_group;
import 'tool_call_card_resource_label_cases.dart'
    as w6_tool_call_card_resource_label;
import 'tool_incomplete_error_cases.dart' as w7_tool_incomplete_error;
import 'write_tool_card_body_cases.dart' as w8_write_tool_card_body;

void main() {
  group('ask_user_card', w0_ask_user_card.main);
  group('create_tool_card_body', w1_create_tool_card_body.main);
  group('plugin_tool_card_body', w2_plugin_tool_card_body.main);
  group('run_map_tool_card', w3_run_map_tool_card.main);
  group('run_production_tool_card', w4_run_production_tool_card.main);
  group('tool_activity_group', w5_tool_activity_group.main);
  group('tool_call_card_resource_label', w6_tool_call_card_resource_label.main);
  group('tool_incomplete_error', w7_tool_incomplete_error.main);
  group('write_tool_card_body', w8_write_tool_card_body.main);
}
