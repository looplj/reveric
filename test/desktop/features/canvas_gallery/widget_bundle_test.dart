// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'conversation_selection_cases.dart' as w0_conversation_selection;
import 'gallery_frame_cases.dart' as w1_gallery_frame;
import 'local_alignment_cases.dart' as w2_local_alignment;
import 'page_cases.dart' as w3_page;
import 'read_only_preview_cases.dart' as w4_read_only_preview;

void main() {
  group('conversation_selection', w0_conversation_selection.main);
  group('gallery_frame', w1_gallery_frame.main);
  group('local_alignment', w2_local_alignment.main);
  group('page', w3_page.main);
  group('read_only_preview', w4_read_only_preview.main);
}
