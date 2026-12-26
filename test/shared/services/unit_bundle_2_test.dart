// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'cover_prompt_builder_cases.dart' as t0_cover_prompt_builder;
import 'diagnostics_upload_orchestrator_cases.dart'
    as t1_diagnostics_upload_orchestrator;
import 'document_save_coordinator_cases.dart' as t2_document_save_coordinator;
import 'documents_service_cases.dart' as t3_documents_service;
import 'entity_delete_relations_cases.dart' as t4_entity_delete_relations;
import 'entity_relations_service_cases.dart' as t5_entity_relations_service;
import 'locations_service_cases.dart' as t6_locations_service;
import 'map_place_name_reader_cases.dart' as t7_map_place_name_reader;
import 'marketplace_catalog_cases.dart' as t8_marketplace_catalog;
import 'narration_orchestrator_cases.dart' as t9_narration_orchestrator;
import 'narration_service_cases.dart' as t10_narration_service;
import 'novel_commands_cases.dart' as t11_novel_commands;
import 'novel_content_cases.dart' as t12_novel_content;
import 'novel_content_character_profile_cases.dart'
    as t13_novel_content_character_profile;
import 'novel_export_cases.dart' as t14_novel_export;
import 'novel_maintenance_coordinator_cases.dart'
    as t15_novel_maintenance_coordinator;
import 'novel_queries_cases.dart' as t16_novel_queries;
import 'official_skill_sync_cases.dart' as t17_official_skill_sync;

void main() {
  group('cover_prompt_builder', t0_cover_prompt_builder.main);
  group(
    'diagnostics_upload_orchestrator',
    t1_diagnostics_upload_orchestrator.main,
  );
  group('document_save_coordinator', t2_document_save_coordinator.main);
  group('documents_service', t3_documents_service.main);
  group('entity_delete_relations', t4_entity_delete_relations.main);
  group('entity_relations_service', t5_entity_relations_service.main);
  group('locations_service', t6_locations_service.main);
  group('map_place_name_reader', t7_map_place_name_reader.main);
  group('marketplace_catalog', t8_marketplace_catalog.main);
  group('narration_orchestrator', t9_narration_orchestrator.main);
  group('narration_service', t10_narration_service.main);
  group('novel_commands', t11_novel_commands.main);
  group('novel_content', t12_novel_content.main);
  group(
    'novel_content_character_profile',
    t13_novel_content_character_profile.main,
  );
  group('novel_export', t14_novel_export.main);
  group(
    'novel_maintenance_coordinator',
    t15_novel_maintenance_coordinator.main,
  );
  group('novel_queries', t16_novel_queries.main);
  group('official_skill_sync', t17_official_skill_sync.main);
}
