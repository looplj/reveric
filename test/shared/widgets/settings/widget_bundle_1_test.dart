// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'appearance_settings_section_cases.dart'
    as w0_appearance_settings_section;
import 'backup_restore_page_cases.dart' as w1_backup_restore_page;
import 'backup_settings_section_cases.dart' as w2_backup_settings_section;
import 'codex_connection_cases.dart' as w3_codex_connection;
import 'custom_themes_section_cases.dart' as w4_custom_themes_section;
import 'default_models_bar_cases.dart' as w5_default_models_bar;
import 'general_settings_section_cases.dart' as w6_general_settings_section;
import 'object_storage_form_cases.dart' as w7_object_storage_form;
import 'plugin_provider_fields_cases.dart' as w8_plugin_provider_fields;
import 'plugins_marketplace_cases.dart' as w9_plugins_marketplace;

void main() {
  group('appearance_settings_section', w0_appearance_settings_section.main);
  group('backup_restore_page', w1_backup_restore_page.main);
  group('backup_settings_section', w2_backup_settings_section.main);
  group('codex_connection', w3_codex_connection.main);
  group('custom_themes_section', w4_custom_themes_section.main);
  group('default_models_bar', w5_default_models_bar.main);
  group('general_settings_section', w6_general_settings_section.main);
  group('object_storage_form', w7_object_storage_form.main);
  group('plugin_provider_fields', w8_plugin_provider_fields.main);
  group('plugins_marketplace', w9_plugins_marketplace.main);
}
