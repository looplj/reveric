// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'document_editor_cases.dart' as w0_document_editor;
import 'editor_page_cases.dart' as w1_editor_page;
import 'episode_card_cases.dart' as w2_episode_card;
import 'overview_cases.dart' as w3_overview;
import 'season_manager_cases.dart' as w4_season_manager;

void main() {
  group('document_editor', w0_document_editor.main);
  group('editor_page', w1_editor_page.main);
  group('episode_card', w2_episode_card.main);
  group('overview', w3_overview.main);
  group('season_manager', w4_season_manager.main);
}
