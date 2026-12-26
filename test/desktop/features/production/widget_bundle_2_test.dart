// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'grid_cases.dart' as w0_grid;
import 'group_board_cases.dart' as w1_group_board;
import 'history_cases.dart' as w2_history;
import 'image_method_cases.dart' as w3_image_method;
import 'inline_media_cases.dart' as w4_inline_media;
import 'loading_cases.dart' as w5_loading;
import 'node_card_cases.dart' as w6_node_card;
import 'panorama_gesture_cases.dart' as w7_panorama_gesture;
import 'provider_refresh_cases.dart' as w8_provider_refresh;
import 'sample_choice_cases.dart' as w9_sample_choice;

void main() {
  group('grid', w0_grid.main);
  group('group_board', w1_group_board.main);
  group('history', w2_history.main);
  group('image_method', w3_image_method.main);
  group('inline_media', w4_inline_media.main);
  group('loading', w5_loading.main);
  group('node_card', w6_node_card.main);
  group('panorama_gesture', w7_panorama_gesture.main);
  group('provider_refresh', w8_provider_refresh.main);
  group('sample_choice', w9_sample_choice.main);
}
