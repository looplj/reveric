// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'canvas_cases.dart' as w0_canvas;
import 'designer_cases.dart' as w1_designer;
import 'records_back_cases.dart' as w2_records_back;
import 'studio_page_cases.dart' as w3_studio_page;

void main() {
  group('canvas', w0_canvas.main);
  group('designer', w1_designer.main);
  group('records_back', w2_records_back.main);
  group('studio_page', w3_studio_page.main);
}
