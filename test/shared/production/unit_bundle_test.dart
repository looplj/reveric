// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'asset_content_cases.dart' as t0_asset_content;
import 'canvas_history_cases.dart' as t1_canvas_history;
import 'depth_cases.dart' as t2_depth;
import 'director_backup_cases.dart' as t3_director_backup;
import 'director_output_cases.dart' as t4_director_output;
import 'editing_nodes_cases.dart' as t5_editing_nodes;
import 'ffmpeg_runner_cases.dart' as t6_ffmpeg_runner;
import 'ffmpeg_session_native_cases.dart' as t7_ffmpeg_session_native;
import 'gallery_cover_cases.dart' as t8_gallery_cover;
import 'group_service_cases.dart' as t9_group_service;
import 'library_service_cases.dart' as t10_library_service;
import 'media_service_cases.dart' as t11_media_service;
import 'style_service_cases.dart' as t12_style_service;
import 'text_inputs_cases.dart' as t13_text_inputs;
import 'video_thumbnail_cache_cases.dart' as t14_video_thumbnail_cache;
import 'view_presets_cases.dart' as t15_view_presets;

void main() {
  group('asset_content', t0_asset_content.main);
  group('canvas_history', t1_canvas_history.main);
  group('depth', t2_depth.main);
  group('director_backup', t3_director_backup.main);
  group('director_output', t4_director_output.main);
  group('editing_nodes', t5_editing_nodes.main);
  group('ffmpeg_runner', t6_ffmpeg_runner.main);
  group('ffmpeg_session_native', t7_ffmpeg_session_native.main);
  group('gallery_cover', t8_gallery_cover.main);
  group('group_service', t9_group_service.main);
  group('library_service', t10_library_service.main);
  group('media_service', t11_media_service.main);
  group('style_service', t12_style_service.main);
  group('text_inputs', t13_text_inputs.main);
  group('video_thumbnail_cache', t14_video_thumbnail_cache.main);
  group('view_presets', t15_view_presets.main);
}
