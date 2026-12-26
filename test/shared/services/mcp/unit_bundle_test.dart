// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'adapter_cases.dart' as t0_adapter;
import 'catalog_cases.dart' as t1_catalog;
import 'concurrent_cases.dart' as t2_concurrent;
import 'config_cases.dart' as t3_config;
import 'execution_cases.dart' as t4_execution;
import 'history_cases.dart' as t5_history;
import 'http_budget_cases.dart' as t6_http_budget;
import 'oauth_callback_cases.dart' as t7_oauth_callback;
import 'oauth_cases.dart' as t8_oauth;
import 'runtime_cases.dart' as t9_runtime;
import 'sdk_redirect_cases.dart' as t10_sdk_redirect;
import 'settings_cases.dart' as t11_settings;
import 'stdio_limit_cases.dart' as t12_stdio_limit;
import 'subscription_cases.dart' as t13_subscription;

void main() {
  group('adapter', t0_adapter.main);
  group('catalog', t1_catalog.main);
  group('concurrent', t2_concurrent.main);
  group('config', t3_config.main);
  group('execution', t4_execution.main);
  group('history', t5_history.main);
  group('http_budget', t6_http_budget.main);
  group('oauth_callback', t7_oauth_callback.main);
  group('oauth', t8_oauth.main);
  group('runtime', t9_runtime.main);
  group('sdk_redirect', t10_sdk_redirect.main);
  group('settings', t11_settings.main);
  group('stdio_limit', t12_stdio_limit.main);
  group('subscription', t13_subscription.main);
}
