// 职责: 合并相关 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'agent_edit_scaffold_cases.dart' as w0_agent_edit_scaffold;
import 'character_image_actions_cases.dart' as w1_character_image_actions;
import 'chat_composer_cases.dart' as w2_chat_composer;
import 'compendium_panel_cases.dart' as w3_compendium_panel;
import 'cover_picker_cases.dart' as w4_cover_picker;
import 'document_folder_browser_cases.dart' as w5_document_folder_browser;
import 'editor_focus_lines_cases.dart' as w6_editor_focus_lines;
import 'foreshadowings_panel_cases.dart' as w7_foreshadowings_panel;
import 'mobile_ai_session_app_bar_cases.dart' as w8_mobile_ai_session_app_bar;
import 'sheet_cases.dart' as w9_sheet;
import '../features/remote_access/device_rename_sheet_cases.dart'
    as device_rename_sheet;

void main() {
  group('agent_edit_scaffold', w0_agent_edit_scaffold.main);
  group('character_image_actions', w1_character_image_actions.main);
  group('chat_composer', w2_chat_composer.main);
  group('compendium_panel', w3_compendium_panel.main);
  group('cover_picker', w4_cover_picker.main);
  group('document_folder_browser', w5_document_folder_browser.main);
  group('editor_focus_lines', w6_editor_focus_lines.main);
  group('foreshadowings_panel', w7_foreshadowings_panel.main);
  group('mobile_ai_session_app_bar', w8_mobile_ai_session_app_bar.main);
  group('sheet', w9_sheet.main);
  group('device_rename_sheet', device_rename_sheet.main);
}
