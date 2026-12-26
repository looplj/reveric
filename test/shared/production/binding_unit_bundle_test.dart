// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'audio_generation_cases.dart' as t0_audio_generation;
import 'builtin_voices_cases.dart' as t1_builtin_voices;
import 'canvas_package_cases.dart' as t2_canvas_package;
import 'canvas_package_conversations_cases.dart'
    as t3_canvas_package_conversations;
import 'canvas_work_cases.dart' as t4_canvas_work;
import 'depth_native_cases.dart' as t5_depth_native;
import 'depth_task_cases.dart' as t6_depth_task;
import 'ffmpeg_processing_native_cases.dart' as t7_ffmpeg_processing_native;
import 'frames_native_cases.dart' as t8_frames_native;
import 'grid_split_cases.dart' as t9_grid_split;
import 'grid_stitch_cases.dart' as t10_grid_stitch;
import 'panorama_capture_cases.dart' as t11_panorama_capture;
import 'playback_service_cases.dart' as t12_playback_service;

void main() {
  group('audio_generation', t0_audio_generation.main);
  group('builtin_voices', t1_builtin_voices.main);
  group('canvas_package', t2_canvas_package.main);
  group('canvas_package_conversations', t3_canvas_package_conversations.main);
  group('canvas_work', t4_canvas_work.main);
  group('depth_native', t5_depth_native.main);
  group('depth_task', t6_depth_task.main);
  group('ffmpeg_processing_native', t7_ffmpeg_processing_native.main);
  group('frames_native', t8_frames_native.main);
  group('grid_split', t9_grid_split.main);
  group('grid_stitch', t10_grid_stitch.main);
  group('panorama_capture', t11_panorama_capture.main);
  group('playback_service', t12_playback_service.main);
}
