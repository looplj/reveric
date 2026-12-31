// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'agent_skills_run_command_handler_cases.dart'
    as t0_agent_skills_run_command_handler;
import 'aiapi_network_cases.dart' as aiapi_network;
import 'apibar_cases.dart' as apibar;
import 'atlascloud_image_cases.dart' as t1_atlascloud_image;
import 'canvas_preview_cases.dart' as t2_canvas_preview;
import 'chat_agent_tool_dispatcher_cases.dart' as t3_chat_agent_tool_dispatcher;
import 'chat_prompt_builder_cases.dart' as t4_chat_prompt_builder;
import 'chat_prompt_cover_fact_cases.dart' as t5_chat_prompt_cover_fact;
import 'chat_session_controller_handoff_cases.dart'
    as t6_chat_session_controller_handoff;
import 'chat_session_controller_rollback_cases.dart'
    as t7_chat_session_controller_rollback;
import 'chat_session_controller_workspace_context_cases.dart'
    as t8_chat_session_controller_workspace_context;
import 'chat_sub_session_client_cases.dart' as t9_chat_sub_session_client;
import 'chat_turn_runner_characterization_cases.dart'
    as t10_chat_turn_runner_characterization;
import 'context_summarizer_cases.dart' as t11_context_summarizer;
import 'council_moderation_cases.dart' as t12_council_moderation;
import 'gemini_base_url_cases.dart' as t13_gemini_base_url;
import 'headless_session_turn_cases.dart' as t14_headless_session_turn;
import 'image_channels_cases.dart' as t15_image_channels;
import 'image_nodes_cases.dart' as t16_image_nodes;
import 'interaction_mode_error_cases.dart' as t17_interaction_mode_error;
import 'interaction_mode_prompt_context_cases.dart'
    as t18_interaction_mode_prompt_context;
import 'midjourney_cases.dart' as t19_midjourney;
import 'tokendance_cases.dart' as tokendance;
import 'modelgo_cases.dart' as t20_modelgo;
import 'new_api_cases.dart' as t21_new_api;

void main() {
  group(
    'agent_skills_run_command_handler',
    t0_agent_skills_run_command_handler.main,
  );
  group('aiapi_network', aiapi_network.main);
  group('apibar', apibar.main);
  group('atlascloud_image', t1_atlascloud_image.main);
  group('canvas_preview', t2_canvas_preview.main);
  group('chat_agent_tool_dispatcher', t3_chat_agent_tool_dispatcher.main);
  group('chat_prompt_builder', t4_chat_prompt_builder.main);
  group('chat_prompt_cover_fact', t5_chat_prompt_cover_fact.main);
  group(
    'chat_session_controller_handoff',
    t6_chat_session_controller_handoff.main,
  );
  group(
    'chat_session_controller_rollback',
    t7_chat_session_controller_rollback.main,
  );
  group(
    'chat_session_controller_workspace_context',
    t8_chat_session_controller_workspace_context.main,
  );
  group('chat_sub_session_client', t9_chat_sub_session_client.main);
  group(
    'chat_turn_runner_characterization',
    t10_chat_turn_runner_characterization.main,
  );
  group('context_summarizer', t11_context_summarizer.main);
  group('council_moderation', t12_council_moderation.main);
  group('gemini_base_url', t13_gemini_base_url.main);
  group('headless_session_turn', t14_headless_session_turn.main);
  group('image_channels', t15_image_channels.main);
  group('image_nodes', t16_image_nodes.main);
  group('interaction_mode_error', t17_interaction_mode_error.main);
  group(
    'interaction_mode_prompt_context',
    t18_interaction_mode_prompt_context.main,
  );
  group('midjourney', t19_midjourney.main);
  group('tokendance', tokendance.main);
  group('modelgo', t20_modelgo.main);
  group('new_api', t21_new_api.main);
}
