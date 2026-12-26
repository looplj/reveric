// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'history_cases.dart' as t0_history;
import 'operation_results_cases.dart' as t1_operation_results;
import 'privacy_cases.dart' as t2_privacy;
import 'run_cases.dart' as t3_run;
import 'scheduler_cases.dart' as t4_scheduler;
import 'source_cases.dart' as t5_source;

void main() {
  group('history', t0_history.main);
  group('operation_results', t1_operation_results.main);
  group('privacy', t2_privacy.main);
  group('run', t3_run.main);
  group('scheduler', t4_scheduler.main);
  group('source', t5_source.main);
}
