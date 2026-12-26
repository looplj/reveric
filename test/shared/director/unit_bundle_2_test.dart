// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'file_output_cases.dart' as t0_file_output;
import 'gizmo_cases.dart' as t1_gizmo;
import 'history_cases.dart' as t2_history;
import 'lighting_cases.dart' as t3_lighting;
import 'local_prop_cases.dart' as t4_local_prop;
import 'locations_cases.dart' as t5_locations;
import 'model_library_cases.dart' as t6_model_library;
import 'moves_cases.dart' as t7_moves;
import 'path_cases.dart' as t8_path;
import 'performance_cases.dart' as t9_performance;
import 'poses_cases.dart' as t10_poses;
import 'preview_cases.dart' as t11_preview;
import 'prop_catalog_cases.dart' as t12_prop_catalog;
import 'rig_cases.dart' as t13_rig;
import 'sets_cases.dart' as t14_sets;
import 'staging_cases.dart' as t15_staging;
import 'tracks_cases.dart' as t16_tracks;

void main() {
  group('file_output', t0_file_output.main);
  group('gizmo', t1_gizmo.main);
  group('history', t2_history.main);
  group('lighting', t3_lighting.main);
  group('local_prop', t4_local_prop.main);
  group('locations', t5_locations.main);
  group('model_library', t6_model_library.main);
  group('moves', t7_moves.main);
  group('path', t8_path.main);
  group('performance', t9_performance.main);
  group('poses', t10_poses.main);
  group('preview', t11_preview.main);
  group('prop_catalog', t12_prop_catalog.main);
  group('rig', t13_rig.main);
  group('sets', t14_sets.main);
  group('staging', t15_staging.main);
  group('tracks', t16_tracks.main);
}
