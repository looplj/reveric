// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'map_studio_nav_cases.dart' as t0_map_studio_nav;
import 'models_catalog_cases.dart' as t1_models_catalog;
import 'narration_cases.dart' as t2_narration;
import 'novel_list_x_cases.dart' as t3_novel_list_x;
import 'novel_type_cases.dart' as t4_novel_type;
import 'novel_workspace_state_cases.dart' as t5_novel_workspace_state;
import 'novel_workspace_cases.dart' as t6_novel_workspace;
import 'optional_cases.dart' as t7_optional;
import 'queued_chat_message_cases.dart' as t8_queued_chat_message;
import 'screenplay_document_cases.dart' as t9_screenplay_document;
import 'screenplay_editing_cases.dart' as t10_screenplay_editing;
import 'screenplay_element_render_cases.dart' as t11_screenplay_element_render;
import 'webdav_backup_config_cases.dart' as t12_webdav_backup_config;

void main() {
  group('map_studio_nav', t0_map_studio_nav.main);
  group('models_catalog', t1_models_catalog.main);
  group('narration', t2_narration.main);
  group('novel_list_x', t3_novel_list_x.main);
  group('novel_type', t4_novel_type.main);
  group('novel_workspace_state', t5_novel_workspace_state.main);
  group('novel_workspace', t6_novel_workspace.main);
  group('optional', t7_optional.main);
  group('queued_chat_message', t8_queued_chat_message.main);
  group('screenplay_document', t9_screenplay_document.main);
  group('screenplay_editing', t10_screenplay_editing.main);
  group('screenplay_element_render', t11_screenplay_element_render.main);
  group('webdav_backup_config', t12_webdav_backup_config.main);
}
