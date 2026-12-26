// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'agent_skill_reference_file_tree_cases.dart'
    as w0_agent_skill_reference_file_tree;
import 'install_conflict_dialog_cases.dart' as w1_install_conflict_dialog;
import 'installed_skill_detail_panel_cases.dart'
    as w2_installed_skill_detail_panel;
import 'official_catalog_tab_cases.dart' as w3_official_catalog_tab;
import 'setup_panel_cases.dart' as w4_setup_panel;

void main() {
  group(
    'agent_skill_reference_file_tree',
    w0_agent_skill_reference_file_tree.main,
  );
  group('install_conflict_dialog', w1_install_conflict_dialog.main);
  group('installed_skill_detail_panel', w2_installed_skill_detail_panel.main);
  group('official_catalog_tab', w3_official_catalog_tab.main);
  group('setup_panel', w4_setup_panel.main);
}
