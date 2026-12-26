// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'character_picker_cases.dart' as w0_character_picker;
import 'document_feedback_cases.dart' as w1_document_feedback;
import 'document_heading_cases.dart' as w2_document_heading;
import 'outline_sync_cases.dart' as w3_outline_sync;
import 'scene_properties_cases.dart' as w4_scene_properties;
import 'shortcuts_cases.dart' as w5_shortcuts;
import 'time_field_cases.dart' as w6_time_field;

void main() {
  group('character_picker', w0_character_picker.main);
  group('document_feedback', w1_document_feedback.main);
  group('document_heading', w2_document_heading.main);
  group('outline_sync', w3_outline_sync.main);
  group('scene_properties', w4_scene_properties.main);
  group('shortcuts', w5_shortcuts.main);
  group('time_field', w6_time_field.main);
}
