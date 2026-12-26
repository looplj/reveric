// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'outline_service_cases.dart' as t0_outline_service;
import 'proxy_client_cases.dart' as t1_proxy_client;
import 'screenplay_edit_orchestrator_cases.dart'
    as t2_screenplay_edit_orchestrator;
import 'screenplay_import_cases.dart' as t3_screenplay_import;
import 'screenplay_outline_save_cases.dart' as t4_screenplay_outline_save;
import 'screenplay_service_cases.dart' as t5_screenplay_service;
import 'screenplay_short_ids_cases.dart' as t6_screenplay_short_ids;
import 'short_entity_id_services_cases.dart' as t7_short_entity_id_services;
import 'single_instance_service_cases.dart' as t8_single_instance_service;
import 'skill_proxy_cases.dart' as t9_skill_proxy;
import 'themes_orchestrator_cases.dart' as t10_themes_orchestrator;
import 'tool_permissions_cases.dart' as t11_tool_permissions;
import 'webdav_backup_service_cases.dart' as t12_webdav_backup_service;
import 'webdav_transport_cases.dart' as t13_webdav_transport;
import 'working_changes_cases.dart' as t14_working_changes;
import 'working_overlay_cases.dart' as t15_working_overlay;
import 'working_overlay_screenplay_cases.dart'
    as t16_working_overlay_screenplay;
import 'video_task_recovery_cases.dart' as t99_video_task_recovery;

void main() {
  group('outline_service', t0_outline_service.main);
  group('proxy_client', t1_proxy_client.main);
  group('screenplay_edit_orchestrator', t2_screenplay_edit_orchestrator.main);
  group('screenplay_import', t3_screenplay_import.main);
  group('screenplay_outline_save', t4_screenplay_outline_save.main);
  group('screenplay_service', t5_screenplay_service.main);
  group('screenplay_short_ids', t6_screenplay_short_ids.main);
  group('short_entity_id_services', t7_short_entity_id_services.main);
  group('single_instance_service', t8_single_instance_service.main);
  group('skill_proxy', t9_skill_proxy.main);
  group('themes_orchestrator', t10_themes_orchestrator.main);
  group('tool_permissions', t11_tool_permissions.main);
  group('webdav_backup_service', t12_webdav_backup_service.main);
  group('webdav_transport', t13_webdav_transport.main);
  group('working_changes', t14_working_changes.main);
  group('working_overlay', t15_working_overlay.main);
  group('working_overlay_screenplay', t16_working_overlay_screenplay.main);
  group('video_task_recovery', t99_video_task_recovery.main);
}
