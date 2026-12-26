// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'ai_cases.dart' as t0_ai;
import 'image_staging_cases.dart' as t1_image_staging;
import 'installer_cases.dart' as t2_installer;

void main() {
  group('ai', t0_ai.main);
  group('image_staging', t1_image_staging.main);
  group('installer', t2_installer.main);
}
