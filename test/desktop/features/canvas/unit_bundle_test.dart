// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'canvas_ai_director_cases.dart' as t0_canvas_ai_director;
import 'canvas_board_signature_cases.dart' as t1_canvas_board_signature;
import 'canvas_camera_policy_cases.dart' as t2_canvas_camera_policy;
import 'canvas_edge_flow_highlight_cases.dart' as t3_canvas_edge_flow_highlight;
import 'canvas_flow_adapter_cases.dart' as t4_canvas_flow_adapter;
import 'canvas_palette_cases.dart' as t5_canvas_palette;

void main() {
  group('canvas_ai_director', t0_canvas_ai_director.main);
  group('canvas_board_signature', t1_canvas_board_signature.main);
  group('canvas_camera_policy', t2_canvas_camera_policy.main);
  group('canvas_edge_flow_highlight', t3_canvas_edge_flow_highlight.main);
  group('canvas_flow_adapter', t4_canvas_flow_adapter.main);
  group('canvas_palette', t5_canvas_palette.main);
}
