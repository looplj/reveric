// 职责: 为触屏布局和移动端文件访问策略统一判断移动平台。
// 关联文件:
//   lib/shared/services/ai/media/production.dart
//   lib/shared/widgets/director/workspace.dart
import 'package:flutter/foundation.dart';

bool isMobilePlatform(TargetPlatform platform) =>
    platform == TargetPlatform.android || platform == TargetPlatform.iOS;
