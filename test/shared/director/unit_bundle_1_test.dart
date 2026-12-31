// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'actor_catalog_cases.dart' as t0_actor_catalog;
import 'animation_cases.dart' as t1_animation;
import 'aspect_ratio_cases.dart' as t2_aspect_ratio;
import 'attachment_cases.dart' as t3_attachment;
import 'background_image_cases.dart' as t4_background_image;
import 'bake_cases.dart' as t5_bake;
import 'batch_commands_cases.dart' as t6_batch_commands;
import 'bob_geometry_cases.dart' as t7_bob_geometry;
import 'bob_renderer_cases.dart' as t8_bob_renderer;
import 'bob_runner_cases.dart' as t9_bob_runner;
import 'bob_scene_runner_cases.dart' as t18_bob_scene_runner;
import 'bob_skin_cases.dart' as t10_bob_skin;
import 'camera_cases.dart' as t11_camera;
import 'commands_cases.dart' as t12_commands;
import 'contact_cases.dart' as t13_contact;
import 'contract_cases.dart' as t14_contract;
import 'control_handover_cases.dart' as t15_control_handover;
import 'document_cases.dart' as t16_document;
import 'export_task_cases.dart' as t17_export_task;

void main() {
  group('actor_catalog', t0_actor_catalog.main);
  group('animation', t1_animation.main);
  group('aspect_ratio', t2_aspect_ratio.main);
  group('attachment', t3_attachment.main);
  group('background_image', t4_background_image.main);
  group('bake', t5_bake.main);
  group('batch_commands', t6_batch_commands.main);
  group('bob_geometry', t7_bob_geometry.main);
  group('bob_renderer', t8_bob_renderer.main);
  group('bob_runner', t9_bob_runner.main);
  group('bob_scene_runner', t18_bob_scene_runner.main);
  group('bob_skin', t10_bob_skin.main);
  group('camera', t11_camera.main);
  group('commands', t12_commands.main);
  group('contact', t13_contact.main);
  group('contract', t14_contract.main);
  group('control_handover', t15_control_handover.main);
  group('document', t16_document.main);
  group('export_task', t17_export_task.main);
}
