// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'app_activity_reporter_cases.dart' as t0_app_activity_reporter;
import 'app_initialization_cases.dart' as t1_app_initialization;
import 'ask_user_notification_cases.dart' as t2_ask_user_notification;
import 'backup_service_cases.dart' as t3_backup_service;
import 'bundled_control_skills_cases.dart' as t4_bundled_control_skills;
import 'bundled_official_skills_cases.dart' as t5_bundled_official_skills;
import 'cover_brief_service_cases.dart' as t6_cover_brief_service;
import 'cover_studio_orchestrator_cases.dart' as t7_cover_studio_orchestrator;
import 'demo_novel_short_id_cases.dart' as t8_demo_novel_short_id;
import 'device_id_service_cases.dart' as t9_device_id_service;
import 'file_workspace_orchestrator_cases.dart'
    as t10_file_workspace_orchestrator;
import 'image_library_service_cases.dart' as t11_image_library_service;
import 'novel_import_cases.dart' as t12_novel_import;
import 'novel_write_cases.dart' as t13_novel_write;
import 'storage_cleanup_service_cases.dart' as t14_storage_cleanup_service;
import 'system_tray_service_cases.dart' as t15_system_tray_service;

void main() {
  group('app_activity_reporter', t0_app_activity_reporter.main);
  group('app_initialization', t1_app_initialization.main);
  group('ask_user_notification', t2_ask_user_notification.main);
  group('backup_service', t3_backup_service.main);
  group('bundled_control_skills', t4_bundled_control_skills.main);
  group('bundled_official_skills', t5_bundled_official_skills.main);
  group('cover_brief_service', t6_cover_brief_service.main);
  group('cover_studio_orchestrator', t7_cover_studio_orchestrator.main);
  group('demo_novel_short_id', t8_demo_novel_short_id.main);
  group('device_id_service', t9_device_id_service.main);
  group('file_workspace_orchestrator', t10_file_workspace_orchestrator.main);
  group('image_library_service', t11_image_library_service.main);
  group('novel_import', t12_novel_import.main);
  group('novel_write', t13_novel_write.main);
  group('storage_cleanup_service', t14_storage_cleanup_service.main);
  group('system_tray_service', t15_system_tray_service.main);
}
