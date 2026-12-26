// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'agent_loop_detection_cases.dart' as t0_agent_loop_detection;
import 'agent_cases.dart' as t1_agent;
import 'loop_detector_cases.dart' as t2_loop_detector;
import 'round_assembler_cases.dart' as t3_round_assembler;
import 'surrogate_carry_cases.dart' as t4_surrogate_carry;

void main() {
  group('agent_loop_detection', t0_agent_loop_detection.main);
  group('agent', t1_agent.main);
  group('loop_detector', t2_loop_detector.main);
  group('round_assembler', t3_round_assembler.main);
  group('surrogate_carry', t4_surrogate_carry.main);
}
