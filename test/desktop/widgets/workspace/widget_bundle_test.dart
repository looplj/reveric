// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'chapter_comment_cases.dart' as w0_chapter_comment;
import 'chapter_editor_cases.dart' as w1_chapter_editor;
import 'chapter_list_dropdown_cases.dart' as w2_chapter_list_dropdown;
import 'character_profile_editor_region_cases.dart'
    as w3_character_profile_editor_region;
import 'character_profile_editor_cases.dart' as w4_character_profile_editor;
import 'continue_writing_hero_cases.dart' as w5_continue_writing_hero;
import 'novel_workspace_save_button_cases.dart'
    as w6_novel_workspace_save_button;
import 'novel_workspace_status_bar_cases.dart' as w7_novel_workspace_status_bar;
import 'outline_global_view_cases.dart' as w8_outline_global_view;
import 'story_progress_cases.dart' as w9_story_progress;
import 'workspace_compact_layout_cases.dart' as w10_workspace_compact_layout;
import 'workspace_entry_editor_cases.dart' as w11_workspace_entry_editor;

void main() {
  group('chapter_comment', w0_chapter_comment.main);
  group('chapter_editor', w1_chapter_editor.main);
  group('chapter_list_dropdown', w2_chapter_list_dropdown.main);
  group(
    'character_profile_editor_region',
    w3_character_profile_editor_region.main,
  );
  group('character_profile_editor', w4_character_profile_editor.main);
  group('continue_writing_hero', w5_continue_writing_hero.main);
  group('novel_workspace_save_button', w6_novel_workspace_save_button.main);
  group('novel_workspace_status_bar', w7_novel_workspace_status_bar.main);
  group('outline_global_view', w8_outline_global_view.main);
  group('story_progress', w9_story_progress.main);
  group('workspace_compact_layout', w10_workspace_compact_layout.main);
  group('workspace_entry_editor', w11_workspace_entry_editor.main);
}
