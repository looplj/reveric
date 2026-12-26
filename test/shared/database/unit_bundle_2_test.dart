// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'image_outputs_migration_cases.dart' as t0_image_outputs_migration;
import 'json_map_converter_cases.dart' as t1_json_map_converter;
import 'novel_agent_skill_revision_dao_cases.dart'
    as t2_novel_agent_skill_revision_dao;
import 'novel_collection_cases.dart' as t3_novel_collection;
import 'novel_content_database_shutdown_cases.dart'
    as t4_novel_content_database_shutdown;
import 'novel_content_database_cases.dart' as t5_novel_content_database;
import 'plugin_dao_cases.dart' as t6_plugin_dao;
import 'plugin_task_dao_cases.dart' as t7_plugin_task_dao;
import 'provider_asset_migration_cases.dart' as t8_provider_asset_migration;
import 'provider_config_migration_cases.dart' as t9_provider_config_migration;
import 'provider_state_migration_cases.dart' as t10_provider_state_migration;
import 'reading_progress_dao_cases.dart' as t11_reading_progress_dao;
import 'session_subscriptions_dao_cases.dart' as t12_session_subscriptions_dao;
import 'subject_photo_cases.dart' as t13_subject_photo;

void main() {
  group('image_outputs_migration', t0_image_outputs_migration.main);
  group('json_map_converter', t1_json_map_converter.main);
  group(
    'novel_agent_skill_revision_dao',
    t2_novel_agent_skill_revision_dao.main,
  );
  group('novel_collection', t3_novel_collection.main);
  group(
    'novel_content_database_shutdown',
    t4_novel_content_database_shutdown.main,
  );
  group('novel_content_database', t5_novel_content_database.main);
  group('plugin_dao', t6_plugin_dao.main);
  group('plugin_task_dao', t7_plugin_task_dao.main);
  group('provider_asset_migration', t8_provider_asset_migration.main);
  group('provider_config_migration', t9_provider_config_migration.main);
  group('provider_state_migration', t10_provider_state_migration.main);
  group('reading_progress_dao', t11_reading_progress_dao.main);
  group('session_subscriptions_dao', t12_session_subscriptions_dao.main);
  group('subject_photo', t13_subject_photo.main);
}
