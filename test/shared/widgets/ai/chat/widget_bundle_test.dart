// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'auto_scroll_hook_cases.dart' as w0_auto_scroll_hook;
import 'chat_message_view_cases.dart' as w1_chat_message_view;
import 'chat_send_completion_guard_cases.dart' as w2_chat_send_completion_guard;
import 'collapsible_text_block_cases.dart' as w3_collapsible_text_block;
import 'compacting_context_indicator_cases.dart'
    as w4_compacting_context_indicator;
import 'compaction_card_cases.dart' as w5_compaction_card;
import 'generated_image_paths_cases.dart' as w6_generated_image_paths;
import 'message_action_confirm_dialog_cases.dart'
    as w7_message_action_confirm_dialog;
import 'next_action_bar_cases.dart' as w8_next_action_bar;
import 'todo_panel_cases.dart' as w9_todo_panel;
import 'tool_operation_strip_cases.dart' as w10_tool_operation_strip;
import 'typing_indicator_cases.dart' as w11_typing_indicator;
import 'attachment_preview_sheet_cases.dart' as attachment_preview_sheet;

void main() {
  group('auto_scroll_hook', w0_auto_scroll_hook.main);
  group('chat_message_view', w1_chat_message_view.main);
  group('chat_send_completion_guard', w2_chat_send_completion_guard.main);
  group('collapsible_text_block', w3_collapsible_text_block.main);
  group('compacting_context_indicator', w4_compacting_context_indicator.main);
  group('compaction_card', w5_compaction_card.main);
  group('generated_image_paths', w6_generated_image_paths.main);
  group('message_action_confirm_dialog', w7_message_action_confirm_dialog.main);
  group('next_action_bar', w8_next_action_bar.main);
  group('todo_panel', w9_todo_panel.main);
  group('tool_operation_strip', w10_tool_operation_strip.main);
  group('typing_indicator', w11_typing_indicator.main);
  group('attachment_preview_sheet', attachment_preview_sheet.main);
}
