// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'access_cases.dart' as t0_access;
import 'backup_cases.dart' as t1_backup;
import 'persistence_cases.dart' as t2_persistence;
import 'settings_state_cases.dart' as t3_settings_state;

void main() {
  group('access', t0_access.main);
  group('backup', t1_backup.main);
  group('persistence', t2_persistence.main);
  group('settings_state', t3_settings_state.main);
}
