// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'previews_cases.dart' as t0_previews;
import 'works_cases.dart' as t1_works;

void main() {
  group('previews', t0_previews.main);
  group('works', t1_works.main);
}
