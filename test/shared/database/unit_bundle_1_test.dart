// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'ai_chat_session_dao_cases.dart' as t0_ai_chat_session_dao;
import 'app_database_schema_cases.dart' as t1_app_database_schema;
import 'app_database_shutdown_cases.dart' as t2_app_database_shutdown;
import 'asset_dao_cases.dart' as t3_asset_dao;
import 'cache_records_cases.dart' as t4_cache_records;
import 'canvas_dao_cases.dart' as t5_canvas_dao;
import 'chapter_dao_cases.dart' as t6_chapter_dao;
import 'chapter_highlight_cases.dart' as t7_chapter_highlight;
import 'collection_content_kind_migration_cases.dart'
    as t8_collection_content_kind_migration;
import 'collection_filter_cases.dart' as t9_collection_filter;
import 'collection_query_cost_cases.dart' as t10_collection_query_cost;
import 'entity_relation_history_converter_cases.dart'
    as t11_entity_relation_history_converter;
import 'episode_editing_migration_cases.dart' as t12_episode_editing_migration;
import 'generation_task_dao_cases.dart' as t13_generation_task_dao;

void main() {
  group('ai_chat_session_dao', t0_ai_chat_session_dao.main);
  group('app_database_schema', t1_app_database_schema.main);
  group('app_database_shutdown', t2_app_database_shutdown.main);
  group('asset_dao', t3_asset_dao.main);
  group('cache_records', t4_cache_records.main);
  group('canvas_dao', t5_canvas_dao.main);
  group('chapter_dao', t6_chapter_dao.main);
  group('chapter_highlight', t7_chapter_highlight.main);
  group(
    'collection_content_kind_migration',
    t8_collection_content_kind_migration.main,
  );
  group('collection_filter', t9_collection_filter.main);
  group('collection_query_cost', t10_collection_query_cost.main);
  group(
    'entity_relation_history_converter',
    t11_entity_relation_history_converter.main,
  );
  group('episode_editing_migration', t12_episode_editing_migration.main);
  group('generation_task_dao', t13_generation_task_dao.main);
}
