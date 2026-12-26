// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'discovery_cases.dart' as t0_discovery;

void main() {
  group('discovery', t0_discovery.main);
}
