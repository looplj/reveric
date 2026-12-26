// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'anthropic_client_cases.dart' as t0_anthropic_client;
import 'codex_client_cases.dart' as t1_codex_client;
import 'gemini_client_cases.dart' as t2_gemini_client;
import 'openai_client_cases.dart' as t3_openai_client;
import 'openai_responses_client_cases.dart' as t4_openai_responses_client;
import 'openai_stream_abort_leak_cases.dart' as t5_openai_stream_abort_leak;
import 'openrouter_client_cases.dart' as t6_openrouter_client;
import 'partial_json_cases.dart' as t7_partial_json;
import 'provider_history_preflight_cases.dart' as t8_provider_history_preflight;
import 'retry_decorator_cases.dart' as t9_retry_decorator;
import 'sanitize_cases.dart' as t10_sanitize;

void main() {
  group('anthropic_client', t0_anthropic_client.main);
  group('codex_client', t1_codex_client.main);
  group('gemini_client', t2_gemini_client.main);
  group('openai_client', t3_openai_client.main);
  group('openai_responses_client', t4_openai_responses_client.main);
  group('openai_stream_abort_leak', t5_openai_stream_abort_leak.main);
  group('openrouter_client', t6_openrouter_client.main);
  group('partial_json', t7_partial_json.main);
  group('provider_history_preflight', t8_provider_history_preflight.main);
  group('retry_decorator', t9_retry_decorator.main);
  group('sanitize', t10_sanitize.main);
}
