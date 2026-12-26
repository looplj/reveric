// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'character_picker_cases.dart' as w0_character_picker;
import 'chrome_cases.dart' as w1_chrome;
import 'context_panel_cases.dart' as w2_context_panel;
import 'document_scale_cases.dart' as w3_document_scale;
import 'overview_cases.dart' as w4_overview;
import 'script_region_cases.dart' as w5_script_region;
import 'script_scroll_desync_cases.dart' as w6_script_scroll_desync;
import 'script_scroll_sync_cases.dart' as w7_script_scroll_sync;

void main() {
  group('character_picker', w0_character_picker.main);
  group('chrome', w1_chrome.main);
  group('context_panel', w2_context_panel.main);
  group('document_scale', w3_document_scale.main);
  group('overview', w4_overview.main);
  group('script_region', w5_script_region.main);
  group('script_scroll_desync', w6_script_scroll_desync.main);
  group('script_scroll_sync', w7_script_scroll_sync.main);
}
