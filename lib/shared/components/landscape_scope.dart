// 职责: 在移动工作台路由挂载期间持有横屏与状态栏隐藏请求。
// 关联文件:
//   lib/shared/services/system_ui_service.dart

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../services/system_ui_service.dart';

class LandscapeScope extends ConsumerStatefulWidget {
  const LandscapeScope({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<LandscapeScope> createState() => _LandscapeScopeState();
}

class _LandscapeScopeState extends ConsumerState<LandscapeScope> {
  late final SystemUiService _systemUi;

  @override
  void initState() {
    super.initState();
    _systemUi = ref.read(systemUiServiceProvider);
    unawaited(_systemUi.acquireLandscape());
  }

  @override
  void dispose() {
    unawaited(_systemUi.releaseLandscape());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
