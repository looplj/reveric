// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'connection_style_cases.dart' as t0_connection_style;
import 'derived_placement_cases.dart' as t1_derived_placement;
import 'drop_cases.dart' as t2_drop;
import 'interaction_cases.dart' as t3_interaction;
import 'scene_positions_cases.dart' as t4_scene_positions;
import 'tidy_layout_cases.dart' as t5_tidy_layout;

void main() {
  group('connection_style', t0_connection_style.main);
  group('derived_placement', t1_derived_placement.main);
  group('drop', t2_drop.main);
  group('interaction', t3_interaction.main);
  group('scene_positions', t4_scene_positions.main);
  group('tidy_layout', t5_tidy_layout.main);
}
