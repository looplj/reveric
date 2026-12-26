// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'location_name_validation_cases.dart' as w0_location_name_validation;
import 'map_cartographer_panel_cases.dart' as w1_map_cartographer_panel;
import 'map_studio_page_cases.dart' as w2_map_studio_page;
import 'map_studio_submap_cases.dart' as w3_map_studio_submap;

void main() {
  group('location_name_validation', w0_location_name_validation.main);
  group('map_cartographer_panel', w1_map_cartographer_panel.main);
  group('map_studio_page', w2_map_studio_page.main);
  group('map_studio_submap', w3_map_studio_submap.main);
}
