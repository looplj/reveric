// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'components_cases.dart' as w0_components;
import 'host_ui_cases.dart' as w1_host_ui;
import 'input_cases.dart' as w2_input;
import 'page_cases.dart' as w3_page;

void main() {
  group('components', w0_components.main);
  group('host_ui', w1_host_ui.main);
  group('input', w2_input.main);
  group('page', w3_page.main);
}
