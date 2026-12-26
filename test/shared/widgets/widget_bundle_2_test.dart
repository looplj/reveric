// 职责: 合并相关 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'novel_category_field_cases.dart' as w0_novel_category_field;
import 'novel_export_dialog_cases.dart' as w1_novel_export_dialog;
import 'novel_open_boundary_cases.dart' as w2_novel_open_boundary;
import 'quick_start_idea_cases.dart' as w3_quick_start_idea;
import 'stable_selection_area_cases.dart' as w4_stable_selection_area;
import 'subject_photo_name_cases.dart' as w5_subject_photo_name;
import 'text_find_replace_scope_cases.dart' as w6_text_find_replace_scope;
import 'user_avatar_cases.dart' as w7_user_avatar;
import 'user_profile_edit_dialog_cases.dart' as w8_user_profile_edit_dialog;
import 'chapter/volume_name_dialog_cases.dart' as volume_name_dialog;
import 'subject_picker_cases.dart' as subject_picker;

void main() {
  group('novel_category_field', w0_novel_category_field.main);
  group('novel_export_dialog', w1_novel_export_dialog.main);
  group('novel_open_boundary', w2_novel_open_boundary.main);
  group('quick_start_idea', w3_quick_start_idea.main);
  group('stable_selection_area', w4_stable_selection_area.main);
  group('subject_photo_name', w5_subject_photo_name.main);
  group('text_find_replace_scope', w6_text_find_replace_scope.main);
  group('user_avatar', w7_user_avatar.main);
  group('user_profile_edit_dialog', w8_user_profile_edit_dialog.main);
  group('volume_name_dialog', volume_name_dialog.main);
  group('subject_picker', subject_picker.main);
}
