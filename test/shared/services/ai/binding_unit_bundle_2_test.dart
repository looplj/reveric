// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'new_api_media_cases.dart' as t0_new_api_media;
import 'openrouter_media_cases.dart' as t1_openrouter_media;
import 'panorama_nodes_cases.dart' as t2_panorama_nodes;
import 'production_nodes_cases.dart' as t3_production_nodes;
import 'prompt_template_cases.dart' as t4_prompt_template;
import 'prompt_tool_guidelines_cases.dart' as t5_prompt_tool_guidelines;
import 'purefox_cases.dart' as t6_purefox;
import 'session_history_queries_cases.dart' as t7_session_history_queries;
import 'session_persistence_cases.dart' as t8_session_persistence;
import 'spawn_agent_handler_cases.dart' as t9_spawn_agent_handler;
import 'spawn_agent_resources_cases.dart' as t10_spawn_agent_resources;
import 'theater_director_cases.dart' as t11_theater_director;
import 'tools_ask_user_cases.dart' as t12_tools_ask_user;
import 'tools_canvas_work_cases.dart' as t13_tools_canvas_work;
import 'tools_cross_work_cases.dart' as t14_tools_cross_work;
import 'tools_location_photos_cases.dart' as t15_tools_location_photos;
import 'tools_production_cases.dart' as t16_tools_production;
import 'tools_write_avatar_cases.dart' as t17_tools_write_avatar;
import 'tools_write_novel_metadata_cases.dart'
    as t18_tools_write_novel_metadata;
import 'trace_reporter_service_cases.dart' as t19_trace_reporter_service;
import 'video_draft_commands_cases.dart' as t20_video_draft_commands;

void main() {
  group('new_api_media', t0_new_api_media.main);
  group('openrouter_media', t1_openrouter_media.main);
  group('panorama_nodes', t2_panorama_nodes.main);
  group('production_nodes', t3_production_nodes.main);
  group('prompt_template', t4_prompt_template.main);
  group('prompt_tool_guidelines', t5_prompt_tool_guidelines.main);
  group('purefox', t6_purefox.main);
  group('session_history_queries', t7_session_history_queries.main);
  group('session_persistence', t8_session_persistence.main);
  group('spawn_agent_handler', t9_spawn_agent_handler.main);
  group('spawn_agent_resources', t10_spawn_agent_resources.main);
  group('theater_director', t11_theater_director.main);
  group('tools_ask_user', t12_tools_ask_user.main);
  group('tools_canvas_work', t13_tools_canvas_work.main);
  group('tools_cross_work', t14_tools_cross_work.main);
  group('tools_location_photos', t15_tools_location_photos.main);
  group('tools_production', t16_tools_production.main);
  group('tools_write_avatar', t17_tools_write_avatar.main);
  group('tools_write_novel_metadata', t18_tools_write_novel_metadata.main);
  group('trace_reporter_service', t19_trace_reporter_service.main);
  group('video_draft_commands', t20_video_draft_commands.main);
}
