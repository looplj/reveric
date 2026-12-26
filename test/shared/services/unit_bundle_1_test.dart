// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'agent_skill_catalog_service_cases.dart'
    as t0_agent_skill_catalog_service;
import 'agent_skill_import_orchestrator_cases.dart'
    as t1_agent_skill_import_orchestrator;
import 'agent_skill_import_parser_cases.dart' as t2_agent_skill_import_parser;
import 'agent_skill_import_source_cases.dart' as t3_agent_skill_import_source;
import 'agent_skill_transfer_cases.dart' as t4_agent_skill_transfer;
import 'ai_image_error_classify_cases.dart' as t5_ai_image_error_classify;
import 'anonymous_file_service_cases.dart' as t6_anonymous_file_service;
import 'anonymous_outbox_service_cases.dart' as t7_anonymous_outbox_service;
import 'auto_backup_scheduler_cases.dart' as t8_auto_backup_scheduler;
import 'backup_orchestrator_cases.dart' as t9_backup_orchestrator;
import 'backup_zip_cases.dart' as t10_backup_zip;
import 'canvas_export_cases.dart' as t11_canvas_export;
import 'canvas_export_save_cases.dart' as t12_canvas_export_save;
import 'canvas_service_cases.dart' as t13_canvas_service;
import 'change_history_cases.dart' as t14_change_history;
import 'chapter_content_update_cases.dart' as t15_chapter_content_update;
import 'chapter_format_all_cases.dart' as t16_chapter_format_all;
import 'chapter_save_cases.dart' as t17_chapter_save;

void main() {
  group('agent_skill_catalog_service', t0_agent_skill_catalog_service.main);
  group(
    'agent_skill_import_orchestrator',
    t1_agent_skill_import_orchestrator.main,
  );
  group('agent_skill_import_parser', t2_agent_skill_import_parser.main);
  group('agent_skill_import_source', t3_agent_skill_import_source.main);
  group('agent_skill_transfer', t4_agent_skill_transfer.main);
  group('ai_image_error_classify', t5_ai_image_error_classify.main);
  group('anonymous_file_service', t6_anonymous_file_service.main);
  group('anonymous_outbox_service', t7_anonymous_outbox_service.main);
  group('auto_backup_scheduler', t8_auto_backup_scheduler.main);
  group('backup_orchestrator', t9_backup_orchestrator.main);
  group('backup_zip', t10_backup_zip.main);
  group('canvas_export', t11_canvas_export.main);
  group('canvas_export_save', t12_canvas_export_save.main);
  group('canvas_service', t13_canvas_service.main);
  group('change_history', t14_change_history.main);
  group('chapter_content_update', t15_chapter_content_update.main);
  group('chapter_format_all', t16_chapter_format_all.main);
  group('chapter_save', t17_chapter_save.main);
}
