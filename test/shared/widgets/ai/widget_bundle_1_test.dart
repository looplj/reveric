// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'ai_mode_error_notice_cases.dart' as w0_ai_mode_error_notice;
import 'attachment_input_cases.dart' as w1_attachment_input;
import 'background_agents_cases.dart' as w2_background_agents;
import 'codemode_tool_cases.dart' as w3_codemode_tool;
import 'floating_chat_cases.dart' as w4_floating_chat;
import 'markdown_text_cases.dart' as w5_markdown_text;
import 'spawn_agent_activity_line_cases.dart' as w6_spawn_agent_activity_line;

void main() {
  group('ai_mode_error_notice', w0_ai_mode_error_notice.main);
  group('attachment_input', w1_attachment_input.main);
  group('background_agents', w2_background_agents.main);
  group('codemode_tool', w3_codemode_tool.main);
  group('floating_chat', w4_floating_chat.main);
  group('markdown_text', w5_markdown_text.main);
  group('spawn_agent_activity_line', w6_spawn_agent_activity_line.main);
}
