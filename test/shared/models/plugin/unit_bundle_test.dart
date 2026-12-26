// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'provider_resolution_cases.dart' as t0_provider_resolution;
import 'provider_cases.dart' as t1_provider;
import 'setting_field_cases.dart' as t2_setting_field;
import 'text_cases.dart' as t3_text;
import 'ui_tree_cases.dart' as t4_ui_tree;

void main() {
  group('provider_resolution', t0_provider_resolution.main);
  group('provider', t1_provider.main);
  group('setting_field', t2_setting_field.main);
  group('text', t3_text.main);
  group('ui_tree', t4_ui_tree.main);
}
