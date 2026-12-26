// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'bridge_service_cases.dart' as t0_bridge_service;
import 'wechat_adapter_cases.dart' as t1_wechat_adapter;
import 'wechat_api_cases.dart' as t2_wechat_api;

void main() {
  group('bridge_service', t0_bridge_service.main);
  group('wechat_adapter', t1_wechat_adapter.main);
  group('wechat_api', t2_wechat_api.main);
}
