// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'expanded_chat_layout_cases.dart' as w0_expanded_chat_layout;
import 'handoff_activation_cases.dart' as w1_handoff_activation;
import 'session_binding_cases.dart' as w2_session_binding;
import 'session_switcher_cases.dart' as w3_session_switcher;

void main() {
  group('expanded_chat_layout', w0_expanded_chat_layout.main);
  group('handoff_activation', w1_handoff_activation.main);
  group('session_binding', w2_session_binding.main);
  group('session_switcher', w3_session_switcher.main);
}
