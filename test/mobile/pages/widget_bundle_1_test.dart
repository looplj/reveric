// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'chapter_editor_page_cases.dart' as w0_chapter_editor_page;
import 'character_editor_page_cases.dart' as w1_character_editor_page;
import 'entry_editor_page_cases.dart' as w2_entry_editor_page;
import 'library_content_kind_cases.dart' as w3_library_content_kind;
import 'library_page_layout_cases.dart' as w4_library_page_layout;
import 'location_editor_page_cases.dart' as w5_location_editor_page;
import 'novel_agent_rule_manage_page_cases.dart'
    as w6_novel_agent_rule_manage_page;

void main() {
  group('chapter_editor_page', w0_chapter_editor_page.main);
  group('character_editor_page', w1_character_editor_page.main);
  group('entry_editor_page', w2_entry_editor_page.main);
  group('library_content_kind', w3_library_content_kind.main);
  group('library_page_layout', w4_library_page_layout.main);
  group('location_editor_page', w5_location_editor_page.main);
  group('novel_agent_rule_manage_page', w6_novel_agent_rule_manage_page.main);
}
