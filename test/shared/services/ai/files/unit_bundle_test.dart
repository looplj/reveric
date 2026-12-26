// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'command_paths_cases.dart' as t0_command_paths;
import 'command_results_cases.dart' as t1_command_results;
import 'management_cases.dart' as t2_management;
import 'session_files_cases.dart' as t3_session_files;

void main() {
  group('command_paths', t0_command_paths.main);
  group('command_results', t1_command_results.main);
  group('management', t2_management.main);
  group('session_files', t3_session_files.main);
}
