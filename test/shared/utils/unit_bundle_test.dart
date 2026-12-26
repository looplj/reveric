// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'ai_error_cases.dart' as t0_ai_error;
import 'ai_nickname_cases.dart' as t1_ai_nickname;
import 'avatar_storage_cases.dart' as t2_avatar_storage;
import 'chapter_comment_anchor_cases.dart' as t3_chapter_comment_anchor;
import 'chapter_entity_recognition_cases.dart' as t4_chapter_entity_recognition;
import 'chapter_last_sentence_cases.dart' as t5_chapter_last_sentence;
import 'chapter_text_formatter_cases.dart' as t6_chapter_text_formatter;
import 'chapter_tree_layout_cases.dart' as t7_chapter_tree_layout;
import 'entity_relation_types_cases.dart' as t8_entity_relation_types;
import 'export_save_location_cases.dart' as t9_export_save_location;
import 'image_clipboard_cases.dart' as t10_image_clipboard;
import 'line_accept_cases.dart' as t11_line_accept;
import 'number_format_cases.dart' as t12_number_format;
import 'punctuation_replace_cases.dart' as t13_punctuation_replace;
import 'short_entity_id_allocator_cases.dart' as t14_short_entity_id_allocator;
import 'short_entity_id_cases.dart' as t15_short_entity_id;
import 'simple_diff_cases.dart' as t16_simple_diff;
import 'storage_paths_cases.dart' as t17_storage_paths;
import 'text_input_composing_cases.dart' as t18_text_input_composing;
import 'text_input_formatters_cases.dart' as t19_text_input_formatters;
import 'text_unit_count_cases.dart' as t20_text_unit_count;
import 'utf16_safe_text_cases.dart' as t21_utf16_safe_text;

void main() {
  group('ai_error', t0_ai_error.main);
  group('ai_nickname', t1_ai_nickname.main);
  group('avatar_storage', t2_avatar_storage.main);
  group('chapter_comment_anchor', t3_chapter_comment_anchor.main);
  group('chapter_entity_recognition', t4_chapter_entity_recognition.main);
  group('chapter_last_sentence', t5_chapter_last_sentence.main);
  group('chapter_text_formatter', t6_chapter_text_formatter.main);
  group('chapter_tree_layout', t7_chapter_tree_layout.main);
  group('entity_relation_types', t8_entity_relation_types.main);
  group('export_save_location', t9_export_save_location.main);
  group('image_clipboard', t10_image_clipboard.main);
  group('line_accept', t11_line_accept.main);
  group('number_format', t12_number_format.main);
  group('punctuation_replace', t13_punctuation_replace.main);
  group('short_entity_id_allocator', t14_short_entity_id_allocator.main);
  group('short_entity_id', t15_short_entity_id.main);
  group('simple_diff', t16_simple_diff.main);
  group('storage_paths', t17_storage_paths.main);
  group('text_input_composing', t18_text_input_composing.main);
  group('text_input_formatters', t19_text_input_formatters.main);
  group('text_unit_count', t20_text_unit_count.main);
  group('utf16_safe_text', t21_utf16_safe_text.main);
}
