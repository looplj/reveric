// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'landscape_canvas_cases.dart' as w0_landscape_canvas;
import 'remote_preview_cases.dart' as w1_remote_preview;
import 'remote_workspace_cases.dart' as w2_remote_workspace;
import 'workspace_page_cases.dart' as w3_workspace_page;

void main() {
  group('landscape_canvas', w0_landscape_canvas.main);
  group('remote_preview', w1_remote_preview.main);
  group('remote_workspace', w2_remote_workspace.main);
  group('workspace_page', w3_workspace_page.main);
}
