// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'markdown_autoheight_touch_menu_cases.dart'
    as w0_markdown_autoheight_touch_menu;
import 'markdown_block_editor_cases.dart' as w1_markdown_block_editor;
import 'markdown_touch_empty_caret_menu_cases.dart'
    as w2_markdown_touch_empty_caret_menu;
import 'reveric_markdown_editor_copy_cases.dart'
    as w3_reveric_markdown_editor_copy;
import 'reveric_markdown_preview_cases.dart' as w4_reveric_markdown_preview;

void main() {
  group(
    'markdown_autoheight_touch_menu',
    w0_markdown_autoheight_touch_menu.main,
  );
  group('markdown_block_editor', w1_markdown_block_editor.main);
  group(
    'markdown_touch_empty_caret_menu',
    w2_markdown_touch_empty_caret_menu.main,
  );
  group('reveric_markdown_editor_copy', w3_reveric_markdown_editor_copy.main);
  group('reveric_markdown_preview', w4_reveric_markdown_preview.main);
}
