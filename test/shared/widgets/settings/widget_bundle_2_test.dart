// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'plugins_section_cases.dart' as w0_plugins_section;
import 'provider_actions_cases.dart' as w1_provider_actions;
import 'provider_audio_models_cases.dart' as w2_provider_audio_models;
import 'provider_layout_cases.dart' as w3_provider_layout;
import 'provider_proxy_section_cases.dart' as w4_provider_proxy_section;
import 'provider_video_models_cases.dart' as w5_provider_video_models;
import 'proxy_settings_section_cases.dart' as w6_proxy_settings_section;
import 'trash_settings_section_cases.dart' as w7_trash_settings_section;
import 'webdav_restore_page_cases.dart' as w8_webdav_restore_page;

void main() {
  group('plugins_section', w0_plugins_section.main);
  group('provider_actions', w1_provider_actions.main);
  group('provider_audio_models', w2_provider_audio_models.main);
  group('provider_layout', w3_provider_layout.main);
  group('provider_proxy_section', w4_provider_proxy_section.main);
  group('provider_video_models', w5_provider_video_models.main);
  group('proxy_settings_section', w6_proxy_settings_section.main);
  group('trash_settings_section', w7_trash_settings_section.main);
  group('webdav_restore_page', w8_webdav_restore_page.main);
}
