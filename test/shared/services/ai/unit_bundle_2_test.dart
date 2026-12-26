// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'run_command_parser_cases.dart' as t0_run_command_parser;
import 'settings_run_command_cases.dart' as t1_settings_run_command;
import 'setup_phase_gate_cases.dart' as t2_setup_phase_gate;
import 'short_entity_id_registry_cases.dart' as t3_short_entity_id_registry;
import 'spawn_agent_message_persistence_cases.dart'
    as t4_spawn_agent_message_persistence;
import 'subagents_run_command_handler_cases.dart'
    as t5_subagents_run_command_handler;
import 'suggest_next_action_context_cases.dart'
    as t6_suggest_next_action_context;
import 'theater_session_codec_cases.dart' as t7_theater_session_codec;
import 'tool_error_normalize_cases.dart' as t8_tool_error_normalize;
import 'tool_operations_cases.dart' as t9_tool_operations;
import 'tool_search_cases.dart' as t10_tool_search;
import 'tools_canvas_cases.dart' as t11_tools_canvas;
import 'tools_canvas_search_cases.dart' as t12_tools_canvas_search;
import 'tools_character_profile_cases.dart' as t13_tools_character_profile;
import 'tools_create_cases.dart' as t14_tools_create;
import 'tools_design_cases.dart' as t15_tools_design;
import 'tools_edit_field_path_cases.dart' as t16_tools_edit_field_path;
import 'tools_enum_validation_cases.dart' as t17_tools_enum_validation;
import 'tools_glob_cases.dart' as t18_tools_glob;
import 'tools_graph_cases.dart' as t19_tools_graph;
import 'tools_grep_cases.dart' as t20_tools_grep;
import 'tools_input_compatibility_cases.dart' as t21_tools_input_compatibility;

void main() {
  group('run_command_parser', t0_run_command_parser.main);
  group('settings_run_command', t1_settings_run_command.main);
  group('setup_phase_gate', t2_setup_phase_gate.main);
  group('short_entity_id_registry', t3_short_entity_id_registry.main);
  group(
    'spawn_agent_message_persistence',
    t4_spawn_agent_message_persistence.main,
  );
  group('subagents_run_command_handler', t5_subagents_run_command_handler.main);
  group('suggest_next_action_context', t6_suggest_next_action_context.main);
  group('theater_session_codec', t7_theater_session_codec.main);
  group('tool_error_normalize', t8_tool_error_normalize.main);
  group('tool_operations', t9_tool_operations.main);
  group('tool_search', t10_tool_search.main);
  group('tools_canvas', t11_tools_canvas.main);
  group('tools_canvas_search', t12_tools_canvas_search.main);
  group('tools_character_profile', t13_tools_character_profile.main);
  group('tools_create', t14_tools_create.main);
  group('tools_design', t15_tools_design.main);
  group('tools_edit_field_path', t16_tools_edit_field_path.main);
  group('tools_enum_validation', t17_tools_enum_validation.main);
  group('tools_glob', t18_tools_glob.main);
  group('tools_graph', t19_tools_graph.main);
  group('tools_grep', t20_tools_grep.main);
  group('tools_input_compatibility', t21_tools_input_compatibility.main);
}
