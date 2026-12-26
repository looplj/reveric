// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'novel_agent_skill_manage_page_cases.dart'
    as w0_novel_agent_skill_manage_page;
import 'novel_chat_work_loading_cases.dart' as w1_novel_chat_work_loading;
import 'novel_create_quick_start_cases.dart' as w2_novel_create_quick_start;
import 'novel_form_scroll_cases.dart' as w3_novel_form_scroll;
import 'onboarding_page_cases.dart' as w4_onboarding_page;
import 'outline_editor_page_cases.dart' as w5_outline_editor_page;
import 'subagent_manage_page_cases.dart' as w6_subagent_manage_page;

void main() {
  group('novel_agent_skill_manage_page', w0_novel_agent_skill_manage_page.main);
  group('novel_chat_work_loading', w1_novel_chat_work_loading.main);
  group('novel_create_quick_start', w2_novel_create_quick_start.main);
  group('novel_form_scroll', w3_novel_form_scroll.main);
  group('onboarding_page', w4_onboarding_page.main);
  group('outline_editor_page', w5_outline_editor_page.main);
  group('subagent_manage_page', w6_subagent_manage_page.main);
}
