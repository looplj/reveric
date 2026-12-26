// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'agent_context_manager_cases.dart' as t0_agent_context_manager;
import 'agent_conversation_carry_over_cases.dart'
    as t1_agent_conversation_carry_over;
import 'agent_image_input_cases.dart' as t2_agent_image_input;
import 'agent_max_tokens_cases.dart' as t3_agent_max_tokens;
import 'agent_orchestrator_cases.dart' as t4_agent_orchestrator;
import 'agent_request_dispatcher_cases.dart' as t5_agent_request_dispatcher;
import 'trace_hook_cases.dart' as t6_trace_hook;

void main() {
  group('agent_context_manager', t0_agent_context_manager.main);
  group('agent_conversation_carry_over', t1_agent_conversation_carry_over.main);
  group('agent_image_input', t2_agent_image_input.main);
  group('agent_max_tokens', t3_agent_max_tokens.main);
  group('agent_orchestrator', t4_agent_orchestrator.main);
  group('agent_request_dispatcher', t5_agent_request_dispatcher.main);
  group('trace_hook', t6_trace_hook.main);
}
