// 职责: 验证更新入口的检查反馈、页面退出后安装与重启的完整性，以及开源署名展示。
// 关联文件:
//   lib/shared/widgets/settings/about_settings_section.dart
//   lib/shared/providers/update_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/shared/app_config.dart';
import '../../../helpers/test_asset_loader.dart';
import 'package:reveric/shared/providers/update_providers.dart';
import 'package:reveric/shared/services/update.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/settings/about_settings_section.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';

class _Source implements UpdateSource {
  int calls = 0;
  Future<UpdateCheckResult> Function() response = () async =>
      const UpdateUpToDate();

  @override
  Future<UpdateCheckResult> checkForUpdate(String currentVersion) {
    calls++;
    return response();
  }
}

class _PendingUpdateService extends UpdateService {
  _PendingUpdateService({UpdateSource? source})
    : super(source: source ?? _Source());

  final applied = Completer<bool>();
  final events = <String>[];
  UpdateProgress _progress = const UpdateProgress.downloaded();
  void Function(UpdateProgress)? callback;

  @override
  UpdateProgress get progress => _progress;

  @override
  set onProgressChanged(void Function(UpdateProgress)? value) {
    callback = value;
    if (value == null) {
      events.add('disposed');
    }
  }

  @override
  Future<bool> downloadUpdate(UpdateInfo info) async =>
      _progress.state == UpdateDownloadState.downloaded;

  @override
  Future<bool> applyUpdate() async {
    events.add('applying');
    _progress = const UpdateProgress.applying();
    callback?.call(_progress);
    final success = await applied.future;
    events.add(success ? 'applied' : 'failed');
    _progress = success
        ? const UpdateProgress.idle()
        : const UpdateProgress.error('apply failed');
    callback?.call(_progress);
    return success;
  }

  @override
  Future<void> restartApp() async {
    events.add('restarted');
  }
}

Widget _wrap(
  _Source source,
  bool compact, {
  Locale locale = const Locale('en'),
  UpdateService? service,
  Widget? child,
}) => ProviderScope(
  overrides: [
    updateServiceProvider.overrideWithValue(
      service ??
          (_PendingUpdateService(source: source)
            .._progress = const UpdateProgress.idle()),
    ),
  ],
  child: EasyLocalization(
    supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
    path: 'assets/translations',
    assetLoader: const TestMergingAssetLoader(),
    fallbackLocale: const Locale('en'),
    startLocale: locale,
    child: Builder(
      builder: (context) => MaterialApp(
        localizationsDelegates: context.revericLocalizationDelegates,
        supportedLocales: context.supportedLocales,
        locale: context.locale,
        theme: RevericThemeData.reveric.toThemeData().copyWith(
          platform: compact ? TargetPlatform.android : TargetPlatform.macOS,
        ),
        home: RevericTheme(
          data: RevericThemeData.reveric,
          child: Scaffold(
            body: child ?? AboutSettingsSection(compact: compact),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() {
    rootBundle.clear();
    SharedPreferences.setMockInitialValues({});
  });

  for (final success in [true, false]) {
    test(
      'update command without a listener completes success=$success',
      () async {
        final service = _PendingUpdateService();
        final container = ProviderContainer.test(
          overrides: [updateServiceProvider.overrideWithValue(service)],
        );
        final update = container
            .read(updateDownloadProvider.notifier)
            .applyUpdateAndRestart();
        await container.pump();
        expect(container.read(updateDownloadProvider.exists), isFalse);
        expect(service.events, ['applying', 'disposed']);
        service.applied.complete(success);
        expect(await update, success);
        expect(service.events, [
          'applying',
          'disposed',
          success ? 'applied' : 'failed',
          if (success) 'restarted',
        ]);
      },
    );
  }

  for (final entry in ['desktop about', 'mobile about']) {
    testWidgets('update restarts after $entry is removed', (tester) async {
      tester.view.physicalSize = const Size(1000, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = _PendingUpdateService();
      final visible = ValueNotifier(true);
      addTearDown(visible.dispose);
      await tester.pumpWidget(
        _wrap(
          _Source(),
          entry == 'mobile about',
          service: service,
          child: ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (_, show, _) => !show
                ? const SizedBox.shrink()
                : AboutSettingsSection(compact: entry == 'mobile about'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restart to Update'));
      await tester.pump();
      expect(service.events, ['applying']);
      visible.value = false;
      await tester.pumpAndSettle();
      expect(service.events, ['applying', 'disposed']);
      service.applied.complete(true);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(service.events, ['applying', 'disposed', 'applied', 'restarted']);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  for (final compact in [false, true]) {
    testWidgets('manual check and retry work with compact=$compact', (
      tester,
    ) async {
      tester.view.physicalSize = Size(compact ? 390 : 1000, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final source = _Source();
      await tester.pumpWidget(_wrap(source, compact));
      await tester.pumpAndSettle();
      final check = find.text('Check for Updates');
      expect(find.text("You're up to date"), findsOneWidget);
      expect(check, findsOneWidget);
      final before = tester.getRect(check);
      final pending = Completer<UpdateCheckResult>();
      source.response = () => pending.future;
      await tester.tap(check);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.getRect(check), before);
      await tester.tap(check);
      await tester.pump();
      expect(source.calls, 2);
      pending.complete(const UpdateCheckFailed('offline'));
      await tester.pumpAndSettle();
      expect(find.text('Failed to check for updates'), findsOneWidget);
      expect(find.text("You're up to date"), findsNothing);
      source.response = () async => const UpdateAvailable(
        UpdateInfo(
          version: '9.1.0',
          downloadUrl: 'https://example.com/update.zip',
        ),
      );
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(find.text('v9.1.0'), findsOneWidget);
      expect(check, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  for (final compact in [false, true]) {
    testWidgets('opens sponsor QR modal from about section (compact=$compact)', (
      tester,
    ) async {
      tester.view.physicalSize = Size(compact ? 390 : 1000, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(_wrap(_Source(), compact));
      await tester.pumpAndSettle();

      final trigger = find.text('Support Project');
      expect(trigger, findsOneWidget);
      await tester.tap(trigger);
      await tester.pumpAndSettle();

      expect(find.bySemanticsLabel('WeChat appreciation QR code'), findsOneWidget);
      expect(find.text('Star on GitHub'), findsOneWidget);
      expect(find.text('Star'), findsOneWidget);
      if (compact) {
        expect(find.text('Share QR code'), findsOneWidget);
      } else {
        expect(find.text('Close'), findsOneWidget);
        expect(find.text('Share QR code'), findsNothing);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  for (final compact in [false, true]) {
    testWidgets('shows attribution and project link with compact=$compact', (
      tester,
    ) async {
      tester.view.physicalSize = Size(compact ? 390 : 1000, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(_wrap(_Source(), compact));
      await tester.pumpAndSettle();
      expect(find.text('Open Source License'), findsOneWidget);
      expect(find.text(revericAttribution), findsOneWidget);
      expect(find.text(revericGitHubRepoUrl), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  for (final compact in [false, true]) {
    testWidgets(
      'renders structured bilingual changelog with expand/collapse and ignores raw releaseNotes (compact=$compact)',
      (tester) async {
        tester.view.physicalSize = Size(compact ? 390 : 1000, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const changelog = ReleaseChangelog(
          added: [
            LocalizedChangelogText(zh: '新增项 1', en: 'Added item 1'),
            LocalizedChangelogText(zh: '新增项 2', en: 'Added item 2'),
          ],
          improved: [
            LocalizedChangelogText(zh: '优化项 1', en: 'Improved item 1'),
            LocalizedChangelogText(zh: '优化项 2', en: 'Improved item 2'),
          ],
          fixed: [LocalizedChangelogText(zh: '修复项 1', en: 'Fixed item 1')],
        );

        final source = _Source()
          ..response = () async => const UpdateAvailable(
            UpdateInfo(
              version: '9.2.0',
              downloadUrl: 'https://example.com/update.zip',
              fileSize: 10 * 1024 * 1024,
              releaseNotes: '- feat(telemetry): internal raw commit (deadbeef)',
              changelog: changelog,
            ),
          );

        await tester.pumpWidget(
          _wrap(source, compact, locale: const Locale('zh', 'CN')),
        );
        await tester.pumpAndSettle();

        expect(find.text('v9.2.0'), findsOneWidget);
        expect(find.text('新版本'), findsOneWidget);
        expect(find.text('新增'), findsOneWidget);
        expect(find.text('新增项 1'), findsOneWidget);
        // Raw commit releaseNotes must never be rendered.
        expect(find.textContaining('telemetry'), findsNothing);
        // Collapsed initially: 5 items total -> desktop shows 4, mobile shows 3.
        expect(find.text('修复项 1'), findsNothing);
        final remaining = compact ? 2 : 1;
        final expandFinder = find.text('展开其余 $remaining 项更新');
        expect(expandFinder, findsOneWidget);

        await tester.tap(expandFinder);
        await tester.pumpAndSettle();
        expect(find.text('修复'), findsOneWidget);
        expect(find.text('修复项 1'), findsOneWidget);
        expect(find.text('收起更新明细'), findsOneWidget);

        await tester.tap(find.text('收起更新明细'));
        await tester.pumpAndSettle();
        expect(find.text('修复项 1'), findsNothing);

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('keeps changelog expandable during active download', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final source = _Source()
      ..response = () async => const UpdateAvailable(
        UpdateInfo(
          version: '9.3.0',
          downloadUrl: 'https://example.com/update.zip',
          changelog: ReleaseChangelog(
            added: [
              LocalizedChangelogText(
                zh: '下载中可查看的新增功能',
                en: 'Feature visible while downloading',
              ),
            ],
          ),
        ),
      );
    final service = _PendingUpdateService(source: source);
    service._progress = const UpdateProgress.downloading(0.5);

    await tester.pumpWidget(_wrap(source, false, service: service));
    await tester.pumpAndSettle();

    expect(find.text('50%'), findsOneWidget);
    expect(find.text('View release notes (1 changes)'), findsOneWidget);
    expect(find.text('Feature visible while downloading'), findsNothing);

    await tester.tap(find.text('View release notes (1 changes)'));
    await tester.pumpAndSettle();
    expect(find.text('Feature visible while downloading'), findsOneWidget);

    service.callback!(const UpdateProgress.verifying());
    await tester.pump();
    expect(find.text('Verifying update...'), findsOneWidget);
    expect(find.text('Downloading...'), findsNothing);
    expect(find.text('Restart to Update'), findsNothing);
    service.callback!(const UpdateProgress.downloaded());
    await tester.pumpAndSettle();
    expect(find.text('Restart to Update'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
