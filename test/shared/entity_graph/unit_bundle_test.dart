// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'colors_cases.dart' as t0_colors;
import 'data_cases.dart' as t1_data;
import 'layout_cases.dart' as t2_layout;
import 'png_export_cases.dart' as t3_png_export;

void main() {
  group('colors', t0_colors.main);
  group('data', t1_data.main);
  group('layout', t2_layout.main);
  group('png_export', t3_png_export.main);
}
