// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'agent_seeds_cases.dart' as t0_agent_seeds;
import 'collection_seeds_cases.dart' as t1_collection_seeds;
import 'demo_screenplay_cases.dart' as t2_demo_screenplay;
import 'provider_seeds_cases.dart' as t3_provider_seeds;

void main() {
  group('agent_seeds', t0_agent_seeds.main);
  group('collection_seeds', t1_collection_seeds.main);
  group('demo_screenplay', t2_demo_screenplay.main);
  group('provider_seeds', t3_provider_seeds.main);
}
