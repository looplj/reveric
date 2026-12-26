// 职责: 验证横屏工作台的引用计数和系统 UI 恢复顺序。
// 关联文件:
//   lib/shared/components/landscape_scope.dart
//   lib/shared/services/system_ui_service.dart

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/shared/components/landscape_scope.dart';

const _systemUi = MethodChannel('reveric/system_ui');
const _landscape = [
  'DeviceOrientation.landscapeLeft',
  'DeviceOrientation.landscapeRight',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final orientationCalls = <List<Object?>>[];
  final overlayCalls = <List<Object?>>[];
  final statusBarCalls = <bool>[];
  final snapAfterOrientationCount = <int>[];
  Completer<void>? pendingLock;

  setUp(() {
    orientationCalls.clear();
    overlayCalls.clear();
    statusBarCalls.clear();
    snapAfterOrientationCount.clear();
    pendingLock = null;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setPreferredOrientations') {
        orientationCalls.add(call.arguments as List<Object?>);
        if (orientationCalls.last.isNotEmpty) {
          await pendingLock?.future;
        }
      }
      if (call.method == 'SystemChrome.setEnabledSystemUIOverlays') {
        overlayCalls.add(call.arguments as List<Object?>);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(_systemUi, (call) async {
      if (call.method == 'snapToDeviceOrientation') {
        snapAfterOrientationCount.add(orientationCalls.length);
        return null;
      }
      expect(call.method, 'setStatusBarHidden');
      final arguments = call.arguments as Map<Object?, Object?>;
      statusBarCalls.add(arguments['enabled']! as bool);
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(_systemUi, null);
  });

  testWidgets('nested workspaces restore the UI after the outer scope exits', (
    tester,
  ) async {
    const empty = SizedBox.shrink();
    const inner = LandscapeScope(child: empty);
    await tester.pumpWidget(
      const ProviderScope(child: LandscapeScope(child: inner)),
    );
    expect(orientationCalls, [_landscape]);
    expect(statusBarCalls, [true]);

    await tester.pumpWidget(
      const ProviderScope(child: LandscapeScope(child: empty)),
    );
    expect(orientationCalls, [_landscape]);
    expect(statusBarCalls, [true]);

    await tester.pumpWidget(const ProviderScope(child: empty));
    expect(orientationCalls, [_landscape, <Object?>[]]);
    expect(statusBarCalls, [true, false]);
    expect(snapAfterOrientationCount, isEmpty);
  });

  testWidgets('an immediate exit waits for the platform to finish locking', (
    tester,
  ) async {
    pendingLock = Completer<void>();
    await tester.pumpWidget(
      const ProviderScope(child: LandscapeScope(child: SizedBox.shrink())),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    expect(orientationCalls, [_landscape]);
    expect(statusBarCalls, [true]);

    pendingLock!.complete();
    await tester.pump();
    expect(orientationCalls, [_landscape, <Object?>[]]);
    expect(statusBarCalls, [true, false]);
  });

  testWidgets(
    'desktop mounting and disposal leave system UI untouched',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(child: LandscapeScope(child: SizedBox.shrink())),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      expect(orientationCalls, isEmpty);
      expect(statusBarCalls, isEmpty);
      expect(overlayCalls, isEmpty);
      expect(snapAfterOrientationCount, isEmpty);
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'iOS keeps the home indicator and restores its status bar',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(child: LandscapeScope(child: SizedBox.shrink())),
      );
      expect(orientationCalls, [_landscape]);
      expect(overlayCalls, [
        ['SystemUiOverlay.bottom'],
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(orientationCalls, [_landscape, <Object?>[]]);
      expect(overlayCalls.last, [
        'SystemUiOverlay.top',
        'SystemUiOverlay.bottom',
      ]);
      expect(statusBarCalls, isEmpty);
      expect(snapAfterOrientationCount, [2]);
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}
