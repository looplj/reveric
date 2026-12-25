// 职责: 在本地 Flutter 测试和原生 Patrol 运行器中执行同一组界面交互用例。
// 关联文件:
//   patrol_test/test_bundle.dart
//   patrol_test/mobile_maps_test.dart
//   patrol_test/storage_paths_desktop_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meta/meta.dart';
import 'package:patrol/patrol.dart' as patrol;
import 'package:patrol_finders/patrol_finders.dart';

export 'package:patrol_finders/patrol_finders.dart' show PatrolTester;

final isPatrolWidgetRun =
    const bool.fromEnvironment('PATROL_HOT_RESTART') &&
    Platform.environment.containsKey('FLUTTER_TEST');

@isTest
void patrolTest(String description, PatrolWidgetTestCallback callback) {
  if (!isPatrolWidgetRun) {
    patrol.patrolTest(description, callback);
    return;
  }
  // macOS 的 patrolTest 需要原生自动化服务。flutter test 只使用查找器，
  // 保留实时帧和时钟，让数据库、文件操作及防抖计时器按真实时间完成。
  LiveTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  patrolWidgetTest(description, callback);
}
