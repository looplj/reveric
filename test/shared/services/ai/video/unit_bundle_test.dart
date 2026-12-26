// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'ark_draft_cases.dart' as t0_ark_draft;
import 'atlascloud_cases.dart' as t1_atlascloud;
import 'bach_integration_cases.dart' as t2_bach_integration;
import 'bach_cases.dart' as t3_bach;
import 'client_cases.dart' as t4_client;
import 'compshare_cases.dart' as t5_compshare;
import 'draft_cases.dart' as t6_draft;
import 'metaso_cases.dart' as t7_metaso;
import 'new_api_video_cases.dart' as t8_new_api_video;
import 'plugin_cases.dart' as t9_plugin;
import 'reference_storage_service_cases.dart' as t10_reference_storage_service;
import 'sand_ai_cases.dart' as t11_sand_ai;

void main() {
  group('ark_draft', t0_ark_draft.main);
  group('atlascloud', t1_atlascloud.main);
  group('bach_integration', t2_bach_integration.main);
  group('bach', t3_bach.main);
  group('client', t4_client.main);
  group('compshare', t5_compshare.main);
  group('draft', t6_draft.main);
  group('metaso', t7_metaso.main);
  group('new_api_video', t8_new_api_video.main);
  group('plugin', t9_plugin.main);
  group('reference_storage_service', t10_reference_storage_service.main);
  group('sand_ai', t11_sand_ai.main);
}
