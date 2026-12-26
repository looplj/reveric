// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'agent_skill_reference_cases.dart' as t0_agent_skill_reference;
import 'ai_agent_next_action_settings_cases.dart'
    as t1_ai_agent_next_action_settings;
import 'ai_message_block_cases.dart' as t2_ai_message_block;
import 'ai_provider_cases.dart' as t3_ai_provider;
import 'ai_session_context_cases.dart' as t4_ai_session_context;
import 'ask_user_models_cases.dart' as t5_ask_user_models;
import 'canvas_auto_layout_cases.dart' as t6_canvas_auto_layout;
import 'canvas_layout_cases.dart' as t7_canvas_layout;
import 'canvas_tree_layout_cases.dart' as t8_canvas_tree_layout;
import 'catalog_skill_installation_state_cases.dart'
    as t9_catalog_skill_installation_state;
import 'entity_relation_history_cases.dart' as t10_entity_relation_history;
import 'im_bridge_settings_data_cases.dart' as t11_im_bridge_settings_data;
import 'map_place_recognition_cases.dart' as t12_map_place_recognition;
import 'map_studio_models_cases.dart' as t13_map_studio_models;

void main() {
  group('agent_skill_reference', t0_agent_skill_reference.main);
  group('ai_agent_next_action_settings', t1_ai_agent_next_action_settings.main);
  group('ai_message_block', t2_ai_message_block.main);
  group('ai_provider', t3_ai_provider.main);
  group('ai_session_context', t4_ai_session_context.main);
  group('ask_user_models', t5_ask_user_models.main);
  group('canvas_auto_layout', t6_canvas_auto_layout.main);
  group('canvas_layout', t7_canvas_layout.main);
  group('canvas_tree_layout', t8_canvas_tree_layout.main);
  group(
    'catalog_skill_installation_state',
    t9_catalog_skill_installation_state.main,
  );
  group('entity_relation_history', t10_entity_relation_history.main);
  group('im_bridge_settings_data', t11_im_bridge_settings_data.main);
  group('map_place_recognition', t12_map_place_recognition.main);
  group('map_studio_models', t13_map_studio_models.main);
}
