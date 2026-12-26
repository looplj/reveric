// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'agent_council_orchestrator_cases.dart' as t0_agent_council_orchestrator;
import 'agent_message_mapping_cases.dart' as t1_agent_message_mapping;
import 'ai_http_client_lease_cases.dart' as t2_ai_http_client_lease;
import 'builtin_agent_tools_cases.dart' as t3_builtin_agent_tools;
import 'chat_attachments_cases.dart' as t4_chat_attachments;
import 'chat_blocked_failure_code_cases.dart' as t5_chat_blocked_failure_code;
import 'chronicler_character_contract_cases.dart'
    as t6_chronicler_character_contract;
import 'compshare_media_cases.dart' as t7_compshare_media;
import 'context_message_matcher_cases.dart' as t8_context_message_matcher;
import 'council_session_codec_cases.dart' as t9_council_session_codec;
import 'handoff_service_cases.dart' as t10_handoff_service;
import 'image_output_cases.dart' as t11_image_output;
import 'image_reference_compression_cases.dart'
    as t12_image_reference_compression;
import 'mode_output_parser_cases.dart' as t13_mode_output_parser;
import 'mode_run_resources_cases.dart' as t14_mode_run_resources;
import 'monologue_session_codec_cases.dart' as t15_monologue_session_codec;
import 'pending_ask_user_cases.dart' as t16_pending_ask_user;
import 'prompt_registry_cases.dart' as t17_prompt_registry;
import 'provider_initializer_cases.dart' as t18_provider_initializer;
import 'providers_run_command_handler_cases.dart'
    as t19_providers_run_command_handler;
import 'roleplay_prompt_cases.dart' as t20_roleplay_prompt;
import 'roleplay_session_codec_cases.dart' as t21_roleplay_session_codec;

void main() {
  group('agent_council_orchestrator', t0_agent_council_orchestrator.main);
  group('agent_message_mapping', t1_agent_message_mapping.main);
  group('ai_http_client_lease', t2_ai_http_client_lease.main);
  group('builtin_agent_tools', t3_builtin_agent_tools.main);
  group('chat_attachments', t4_chat_attachments.main);
  group('chat_blocked_failure_code', t5_chat_blocked_failure_code.main);
  group('chronicler_character_contract', t6_chronicler_character_contract.main);
  group('compshare_media', t7_compshare_media.main);
  group('context_message_matcher', t8_context_message_matcher.main);
  group('council_session_codec', t9_council_session_codec.main);
  group('handoff_service', t10_handoff_service.main);
  group('image_output', t11_image_output.main);
  group('image_reference_compression', t12_image_reference_compression.main);
  group('mode_output_parser', t13_mode_output_parser.main);
  group('mode_run_resources', t14_mode_run_resources.main);
  group('monologue_session_codec', t15_monologue_session_codec.main);
  group('pending_ask_user', t16_pending_ask_user.main);
  group('prompt_registry', t17_prompt_registry.main);
  group('provider_initializer', t18_provider_initializer.main);
  group(
    'providers_run_command_handler',
    t19_providers_run_command_handler.main,
  );
  group('roleplay_prompt', t20_roleplay_prompt.main);
  group('roleplay_session_codec', t21_roleplay_session_codec.main);
}
