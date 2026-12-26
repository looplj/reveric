// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'agent_cases.dart' as t0_agent;
import 'commands_cases.dart' as t1_commands;
import 'lifecycle_cases.dart' as t2_lifecycle;
import 'persistence_cases.dart' as t3_persistence;
import 'source_cases.dart' as t4_source;

void main() {
  group('agent', t0_agent.main);
  group('commands', t1_commands.main);
  group('lifecycle', t2_lifecycle.main);
  group('persistence', t3_persistence.main);
  group('source', t4_source.main);
}
