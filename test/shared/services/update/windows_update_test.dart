// 职责: 验证 Windows 安装器原生启动参数、UAC 取消恢复与异常上报。
// 关联文件:
//   lib/shared/services/update/update_service.dart
//   lib/shared/services/update/models.dart
//   lib/shared/logger/startup_failure_reporter.dart

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:reveric/shared/logger/startup_failure_reporter.dart';
import 'package:reveric/shared/services/update.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const updateChannel = MethodChannel('reveric/update');
  final calls = <MethodCall>[];
  late _FailureReporter reporter;

  UpdateService createService() => UpdateService(
    source: _StubUpdateSource(),
    createFailureReporter: () => reporter,
  );

  setUp(() {
    calls.clear();
    reporter = _FailureReporter();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(updateChannel, null);
  });

  test(
    'launches Windows installer via native channel with silent force-close flags',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(updateChannel, (call) async {
            calls.add(call);
            return 'started';
          });

      final service = createService();
      final ok = await service.applyWindowsInstallerForTesting(
        File(r'C:\Temp\reveric_update_0.12.0.exe'),
      );

      expect(ok, isTrue);
      expect(service.progress.state, UpdateDownloadState.applying);
      expect(service.progress.error, isNull);
      expect(reporter.failures, isEmpty);
      expect(calls, hasLength(1));
      expect(calls.single.method, 'launchWindowsInstaller');
      expect(calls.single.arguments, <String, Object>{
        'path': r'C:\Temp\reveric_update_0.12.0.exe',
        'arguments': UpdateService.windowsInstallerArguments,
      });
      expect(
        UpdateService.windowsInstallerArguments,
        allOf(
          contains('/SILENT'),
          contains('/CLOSEAPPLICATIONS'),
          contains('/FORCECLOSEAPPLICATIONS'),
          contains('/LAUNCHAFTERINSTALL'),
        ),
      );
    },
  );

  test(
    'restores downloaded state without error or report when UAC is cancelled',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(updateChannel, (call) async {
            calls.add(call);
            return 'cancelled';
          });

      final service = createService();
      final ok = await service.applyWindowsInstallerForTesting(
        File(r'C:\Temp\reveric_update_0.12.0.exe'),
      );

      expect(ok, isFalse);
      expect(service.progress.state, UpdateDownloadState.downloaded);
      expect(service.progress.error, isNull);
      expect(reporter.failures, isEmpty);
    },
  );

  test('reports launch failure when native ShellExecuteExW fails', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(updateChannel, (call) async {
          calls.add(call);
          throw PlatformException(
            code: 'launch_failed',
            message: 'Failed to start Windows installer.',
            details: 5,
          );
        });

    final service = createService();
    final ok = await service.applyWindowsInstallerForTesting(
      File(r'C:\Temp\reveric_update_0.12.0.exe'),
    );

    expect(ok, isFalse);
    expect(service.progress.state, UpdateDownloadState.idle);
    expect(
      service.progress.error,
      LocaleKeys.settingsAboutUpdatePrepareFailed,
    );
    expect(reporter.failures, ['update_installer_launch:launch_failed']);
  });

  test('rejects non-exe packages before invoking native channel', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(updateChannel, (call) async {
          calls.add(call);
          return 'started';
        });

    final service = createService();
    final ok = await service.applyWindowsInstallerForTesting(
      File(r'C:\Temp\reveric_update_0.12.0.zip'),
    );

    expect(ok, isFalse);
    expect(calls, isEmpty);
    expect(
      service.progress.error,
      LocaleKeys.settingsAboutUpdateInvalidPackage,
    );
    expect(reporter.failures, isEmpty);
  });
}

class _StubUpdateSource implements UpdateSource {
  @override
  Future<UpdateCheckResult> checkForUpdate(String currentVersion) async {
    return const UpdateUpToDate();
  }
}

class _FailureReporter extends StartupFailureReporter {
  final failures = <String>[];

  @override
  Future<void> reportLifecycleFailure({
    required String phase,
    required String reason,
    required Object error,
    required StackTrace stackTrace,
  }) async {
    failures.add('$phase:$reason');
  }
}
