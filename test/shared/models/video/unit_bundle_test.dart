// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'capabilities_cases.dart' as t0_capabilities;
import 'catalog_cases.dart' as t1_catalog;
import 'channels_cases.dart' as t2_channels;

void main() {
  group('capabilities', t0_capabilities.main);
  group('catalog', t1_catalog.main);
  group('channels', t2_channels.main);
}
