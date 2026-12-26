// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'github_releases_source_cases.dart' as t0_github_releases_source;
import 'macos_restart_script_cases.dart' as t1_macos_restart_script;
import 'r2_update_source_cases.dart' as t2_r2_update_source;
import 'release_changelogs_cases.dart' as t3_release_changelogs;
import 'windows_update_cases.dart' as t4_windows_update;

void main() {
  group('github_releases_source', t0_github_releases_source.main);
  group('macos_restart_script', t1_macos_restart_script.main);
  group('r2_update_source', t2_r2_update_source.main);
  group('release_changelogs', t3_release_changelogs.main);
  group('windows_update', t4_windows_update.main);
}
