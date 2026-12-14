// 职责: 系统 UI 服务 — 管理沉浸式全屏、横屏工作台锁和系统栏。
// 关联文件:
//   lib/shared/components/fullscreen_system_ui.dart
//   lib/shared/components/landscape_scope.dart
//   android/app/src/main/kotlin/ai/reveric/MainActivity.kt
//   ios/Runner/AppDelegate.swift

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

final systemUiServiceProvider = Provider<SystemUiService>((ref) {
  return SystemUiService();
});

class SystemUiService {
  static const MethodChannel _channel = MethodChannel('reveric/system_ui');

  int _landscapeLocks = 0;
  Future<void> _landscapeTransition = Future.value();

  Future<void> enterFullscreen() {
    return _setFullscreen(enabled: true);
  }

  Future<void> exitFullscreen() {
    return _setFullscreen(enabled: false);
  }

  Future<void> acquireLandscape() {
    final platform = defaultTargetPlatform;
    if (kIsWeb ||
        (platform != TargetPlatform.android &&
            platform != TargetPlatform.iOS)) {
      return Future.value();
    }
    _landscapeLocks++;
    if (_landscapeLocks == 1) {
      return _setLandscape(enabled: true);
    }
    return _landscapeTransition;
  }

  Future<void> releaseLandscape() {
    if (_landscapeLocks == 0) {
      return Future.value();
    }
    _landscapeLocks--;
    if (_landscapeLocks == 0) {
      return _setLandscape(enabled: false);
    }
    return _landscapeTransition;
  }

  void setOverlayStyle(SystemUiOverlayStyle style) {
    SystemChrome.setSystemUIOverlayStyle(style);
  }

  Future<void> _setLandscape({required bool enabled}) {
    Future<void> apply() async {
      await Future.wait([
        SystemChrome.setPreferredOrientations(
          enabled
              ? const [
                  DeviceOrientation.landscapeLeft,
                  DeviceOrientation.landscapeRight,
                ]
              : const [],
        ),
        if (defaultTargetPlatform == TargetPlatform.android)
          _channel.invokeMethod<void>('setStatusBarHidden', {
            'enabled': enabled,
          })
        else
          SystemChrome.setEnabledSystemUIMode(
            SystemUiMode.manual,
            overlays: enabled
                ? const [SystemUiOverlay.bottom]
                : SystemUiOverlay.values,
          ),
      ]);
      // Flutter #13238：iOS 16+ 用 requestGeometryUpdate 应用新掩码。掩码仍包含
      // 当前横屏时不会转回设备方向，画布页退出后界面会停在横屏。
      // 偏好恢复之后再按设备方向请求一次单一方向的几何更新。
      // .agents/rules/flutter-workarounds.md
      if (!enabled && defaultTargetPlatform == TargetPlatform.iOS) {
        await _channel.invokeMethod<void>('snapToDeviceOrientation');
      }
    }

    // A quick pop must wait for the preceding lock before restoring the UI.
    _landscapeTransition = _landscapeTransition.then(
      (_) => apply(),
      onError: (Object error, StackTrace stackTrace) => apply(),
    );
    return _landscapeTransition;
  }

  Future<void> _setFullscreen({required bool enabled}) {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return _channel.invokeMethod<void>('setFullscreen', {'enabled': enabled});
    }
    return SystemChrome.setEnabledSystemUIMode(
      enabled ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }
}
