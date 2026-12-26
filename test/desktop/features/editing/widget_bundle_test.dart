// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'export_dialog_cases.dart' as w0_export_dialog;
import 'gallery_host_cases.dart' as w1_gallery_host;
import 'import_cases.dart' as w2_import;
import 'inspector_cases.dart' as w3_inspector;
import 'region_cases.dart' as w4_region;
import 'shell_cases.dart' as w5_shell;

void main() {
  group('export_dialog', w0_export_dialog.main);
  group('gallery_host', w1_gallery_host.main);
  group('import', w2_import.main);
  group('inspector', w3_inspector.main);
  group('region', w4_region.main);
  group('shell', w5_shell.main);
}
