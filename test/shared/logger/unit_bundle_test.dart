// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'flutter_error_logger_cases.dart' as t0_flutter_error_logger;
import 'log_manager_cases.dart' as t1_log_manager;
import 'startup_failure_reporter_cases.dart' as t2_startup_failure_reporter;

void main() {
  group('flutter_error_logger', t0_flutter_error_logger.main);
  group('log_manager', t1_log_manager.main);
  group('startup_failure_reporter', t2_startup_failure_reporter.main);
}
