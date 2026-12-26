// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'asset_picker_cases.dart' as w0_asset_picker;
import 'board_cases.dart' as w1_board;
import 'builtin_voices_cases.dart' as w2_builtin_voices;
import 'camera_picker_cases.dart' as w3_camera_picker;
import 'canvas_work_cases.dart' as w4_canvas_work;
import 'connection_flow_cases.dart' as w5_connection_flow;
import 'depth_dialog_cases.dart' as w6_depth_dialog;
import 'error_cases.dart' as w7_error;
import 'grid_entry_cases.dart' as w8_grid_entry;
import 'grid_split_cases.dart' as w9_grid_split;

void main() {
  group('asset_picker', w0_asset_picker.main);
  group('board', w1_board.main);
  group('builtin_voices', w2_builtin_voices.main);
  group('camera_picker', w3_camera_picker.main);
  group('canvas_work', w4_canvas_work.main);
  group('connection_flow', w5_connection_flow.main);
  group('depth_dialog', w6_depth_dialog.main);
  group('error', w7_error.main);
  group('grid_entry', w8_grid_entry.main);
  group('grid_split', w9_grid_split.main);
}
