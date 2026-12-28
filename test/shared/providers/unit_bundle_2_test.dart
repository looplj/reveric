// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'editor_settings_persistence_cases.dart'
    as t0_editor_settings_persistence;
import 'im_bridge_providers_cases.dart' as t1_im_bridge_providers;
import 'map_agent_providers_cases.dart' as t2_map_agent_providers;
import 'map_studio_controller_cases.dart' as t3_map_studio_controller;
import 'mcp_providers_cases.dart' as t4_mcp_providers;
import 'novel_agent_skill_install_flow_cases.dart'
    as t5_novel_agent_skill_install_flow;
import 'novel_agent_skill_revision_flow_cases.dart'
    as t6_novel_agent_skill_revision_flow;
import 'novel_collection_providers_cases.dart' as t7_novel_collection_providers;
import 'novel_workspace_state_provider_cases.dart'
    as t8_novel_workspace_state_provider;
import 'official_skill_sync_providers_cases.dart'
    as t9_official_skill_sync_providers;
import 'production_audio_cases.dart' as t10_production_audio;
import 'production_result_service_cases.dart' as t11_production_result_service;
import 'media_model_catalog_providers_cases.dart'
    as t12_media_model_catalog_providers;
import 'roleplay_family_cases.dart' as t13_roleplay_family;
import 'screenplay_workspace_state_provider_cases.dart'
    as t14_screenplay_workspace_state_provider;
import 'spawn_agent_run_providers_cases.dart' as t15_spawn_agent_run_providers;
import 'subagent_providers_cases.dart' as t16_subagent_providers;
import 'todo_providers_cases.dart' as t17_todo_providers;

void main() {
  group('editor_settings_persistence', t0_editor_settings_persistence.main);
  group('im_bridge_providers', t1_im_bridge_providers.main);
  group('map_agent_providers', t2_map_agent_providers.main);
  group('map_studio_controller', t3_map_studio_controller.main);
  group('mcp_providers', t4_mcp_providers.main);
  group(
    'novel_agent_skill_install_flow',
    t5_novel_agent_skill_install_flow.main,
  );
  group(
    'novel_agent_skill_revision_flow',
    t6_novel_agent_skill_revision_flow.main,
  );
  group('novel_collection_providers', t7_novel_collection_providers.main);
  group(
    'novel_workspace_state_provider',
    t8_novel_workspace_state_provider.main,
  );
  group('official_skill_sync_providers', t9_official_skill_sync_providers.main);
  group('production_audio', t10_production_audio.main);
  group('production_result_service', t11_production_result_service.main);
  group(
    'media_model_catalog_providers',
    t12_media_model_catalog_providers.main,
  );
  group('roleplay_family', t13_roleplay_family.main);
  group(
    'screenplay_workspace_state_provider',
    t14_screenplay_workspace_state_provider.main,
  );
  group('spawn_agent_run_providers', t15_spawn_agent_run_providers.main);
  group('subagent_providers', t16_subagent_providers.main);
  group('todo_providers', t17_todo_providers.main);
}
