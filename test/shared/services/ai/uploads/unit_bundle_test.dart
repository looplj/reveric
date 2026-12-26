// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'api88_cases.dart' as t0_api88;
import 'atlascloud_cases.dart' as t1_atlascloud;
import 'minimax_cases.dart' as t2_minimax;
import 'purefox_cases.dart' as t3_purefox;
import 'storage_cases.dart' as t4_storage;

void main() {
  group('api88', t0_api88.main);
  group('atlascloud', t1_atlascloud.main);
  group('minimax', t2_minimax.main);
  group('purefox', t3_purefox.main);
  group('storage', t4_storage.main);
}
