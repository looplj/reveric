// 职责: 验证更新轻提示的关闭、查看操作、自动消失与后台延迟展示。
// 关联文件:
//   lib/shared/widgets/update/reminder.dart
//   lib/shared/providers/update_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
import 'dart:async';

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/app_config.dart' show appVersion;
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/providers/update_providers.dart';
import 'package:reveric/shared/widgets/settings/debug_settings_section.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/providers/novel_providers.dart'
    show appDatabaseProvider;
import 'package:reveric/shared/services/update.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/update/reminder.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';

class _Settings extends AppSettingsNotifier {
  @override
  Future<AppSettings> build() async => AppSettings(
    theme: AppTheme.reveric,
    themeMode: AppThemeMode.light,
    language: 'zh-CN',
    aiSettings: AiSettings.defaults(),
  );
}

class _Source implements UpdateSource {
  _Source([this.pending]);
  final Future<UpdateCheckResult>? pending;
  int calls = 0;

  @override
  Future<UpdateCheckResult> checkForUpdate(String currentVersion) async {
    calls++;
    return pending ??
        const UpdateAvailable(
          UpdateInfo(
            version: '9.0.0',
            downloadUrl: 'https://example.com/update.zip',
          ),
        );
  }
}

class _ReminderService extends UpdateService {
  _ReminderService(UpdateSource source) : super(source: source);

  final download = Completer<bool>();
  final events = <String>[];
  UpdateProgress _progress = const UpdateProgress.idle();
  void Function(UpdateProgress)? _callback;

  @override
  UpdateProgress get progress => _progress;

  @override
  set onProgressChanged(void Function(UpdateProgress)? value) =>
      _callback = value;

  @override
  Future<bool> downloadUpdate(UpdateInfo info) async {
    events.add('download');
    _progress = const UpdateProgress.downloading(0);
    _callback?.call(_progress);
    final success = await download.future;
    _progress = success
        ? const UpdateProgress.downloaded()
        : const UpdateProgress.error('failed');
    _callback?.call(_progress);
    return success;
  }

  @override
  Future<bool> applyUpdate() async {
    events.add('apply');
    return true;
  }

  @override
  Future<void> restartApp() async => events.add('restart');
}

late AppDatabase _database;

Widget _wrap({
  required VoidCallback onView,
  bool mobile = false,
  bool showDebug = false,
  _Source? source,
  _ReminderService? service,
  Locale locale = const Locale('en'),
}) {
  return ProviderScope(
    overrides: [
      updateServiceProvider.overrideWithValue(
        service ??
            (_ReminderService(source ?? _Source())..download.complete(false)),
      ),
      appDatabaseProvider.overrideWithValue(_database),
      if (showDebug) appSettingsProvider.overrideWith(_Settings.new),
    ],
    child: EasyLocalization(
      supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
      path: 'assets/translations',
      assetLoader: const MergingAssetLoader(),
      fallbackLocale: const Locale('en'),
      startLocale: locale,
      child: Builder(
        builder: (context) => MaterialApp(
          localizationsDelegates: context.revericLocalizationDelegates,
          supportedLocales: context.supportedLocales,
          locale: context.locale,
          theme: RevericThemeData.reveric.toThemeData(),
          builder: (context, child) => RevericTheme(
            data: RevericThemeData.reveric,
            child: Stack(
              children: [
                child!,
                UpdateReminder(onViewUpdate: onView, mobile: mobile),
              ],
            ),
          ),
          home: Scaffold(
            body: showDebug
                ? DebugSettingsSection(onClose: () {})
                : const Text('Editor'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() {
    _database = AppDatabase.forTest(NativeDatabase.memory());
    // AssetBundle 缓存的 Future 不跨 testWidgets 的 FakeAsync zone 复用。
    rootBundle.clear();
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() => _database.close());

  testWidgets(
    'preview works without a new release, repeats and does not mark history',
    (tester) async {
      await tester.pumpWidget(
        _wrap(
          onView: () {},
          source: _Source(Future.value(const UpdateUpToDate())),
        ),
      );
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(UpdateReminder)),
      );
      expect(find.text('View update'), findsNothing);
      for (var i = 0; i < 2; i++) {
        container.read(updateReminderPreviewProvider.notifier).show();
        await tester.pumpAndSettle();
        expect(find.text('Version v$appVersion is available'), findsOneWidget);
        await tester.tap(find.byType(IconButton));
        await tester.pumpAndSettle();
        expect(find.text('View update'), findsNothing);
      }
      expect(
        container.read(latestReleaseProvider).value,
        isA<UpdateUpToDate>(),
      );
      expect(
        await _database.appStateDao.getAllByPrefix(
          LatestRelease.notifiedVersionPrefix,
        ),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  for (final mobile in [false, true]) {
    testWidgets(
      'debug buttons preview both layouts without performing updates (mobile=$mobile)',
      (tester) async {
        tester.view.physicalSize = Size(mobile ? 360 : 1000, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final service = _ReminderService(
          _Source(Future.value(const UpdateUpToDate())),
        );
        await tester.pumpWidget(
          _wrap(
            mobile: mobile,
            showDebug: true,
            service: service,
            locale: const Locale('zh', 'CN'),
            onView: () => fail('a preview must not navigate'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('发现新版本'));
        await tester.tap(find.text('发现新版本'));
        await tester.pumpAndSettle();
        final title = find.text('新版本 v$appVersion 已发布');
        expect(title, findsOneWidget);
        if (!mobile) {
          expect(
            tester.getCenter(title).dy,
            closeTo(tester.getCenter(find.text('查看更新')).dy, 2),
          );
        }
        await tester.tap(find.text('查看更新'));
        await tester.pumpAndSettle();
        expect(title, findsNothing);
        await tester.tap(find.text('已下载'));
        await tester.pumpAndSettle();
        expect(find.text('v$appVersion 安装包已就绪'), findsOneWidget);
        await tester.tap(find.text(mobile ? '安装更新' : '立刻重启'));
        await tester.pumpAndSettle();
        expect(find.text('查看更新'), findsNothing);
        expect(service.events, isEmpty);
        expect(
          await _database.appStateDao.getAllByPrefix(
            LatestRelease.notifiedVersionPrefix,
          ),
          isEmpty,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'slow automatic download offers one explicit install (mobile=$mobile)',
      (tester) async {
        tester.view.physicalSize = Size(mobile ? 320 : 1000, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final service = _ReminderService(_Source());
        await tester.pumpWidget(
          _wrap(
            mobile: mobile,
            service: service,
            locale: const Locale('zh', 'CN'),
            onView: () => fail('installation should not open settings'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 9));
        expect(service.events, ['download']);
        expect(find.text('查看更新'), findsNothing);
        service.download.complete(true);
        await tester.pumpAndSettle();
        expect(find.text('v9.0.0 安装包已就绪'), findsOneWidget);
        expect(find.text('查看更新'), findsOneWidget);
        expect(service.events, ['download']);
        await tester.tap(find.text(mobile ? '安装更新' : '立刻重启'));
        await tester.pumpAndSettle();
        expect(service.events, ['download', 'apply', 'restart']);
        expect(find.text('查看更新'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('view action opens target and dismisses reminder', (
    tester,
  ) async {
    var opened = 0;
    await tester.pumpWidget(_wrap(onView: () => opened++));
    await tester.pumpAndSettle();
    expect(find.text('Version v9.0.0 is available'), findsOneWidget);
    expect(find.text('Restart now'), findsNothing);
    await tester.tap(find.text('View update'));
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(find.text('Version v9.0.0 is available'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'resuming after missed polls checks once and restarts hourly polling',
    (tester) async {
      final source = _Source(Future.value(const UpdateUpToDate()));
      await tester.pumpWidget(_wrap(onView: () {}, source: source));
      await tester.pumpAndSettle();
      expect(source.calls, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(hours: 3));
      expect(source.calls, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(source.calls, 2);
      await tester.pump(const Duration(hours: 1));
      expect(source.calls, 3);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'close preserves editor and reminder stays dismissed after resume',
    (tester) async {
      await tester.pumpWidget(_wrap(onView: () {}));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(IconButton));
      await tester.pumpAndSettle();
      expect(find.text('Editor'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('View update'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'mobile reminder waits for foreground then expires without moving content',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final pending = Completer<UpdateCheckResult>();
      await tester.pumpWidget(
        _wrap(onView: () {}, mobile: true, source: _Source(pending.future)),
      );
      await tester.pumpAndSettle();
      final before = tester.getTopLeft(find.text('Editor'));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      pending.complete(
        const UpdateAvailable(
          UpdateInfo(
            version: '9.0.0',
            downloadUrl: 'https://example.com/update.zip',
          ),
        ),
      );
      await tester.pump();
      expect(find.text('View update'), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('View update'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Editor')), before);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 9));
      await tester.pumpAndSettle();
      expect(find.text('View update'), findsNothing);
      expect(tester.getTopLeft(find.text('Editor')), before);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  for (final mobile in [false, true]) {
    testWidgets(
      'reminder shows localized curated summary when changelog exists (mobile=$mobile)',
      (tester) async {
        tester.view.physicalSize = Size(mobile ? 390 : 1000, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final source = _Source(
          Future.value(
            const UpdateAvailable(
              UpdateInfo(
                version: '9.4.0',
                downloadUrl: 'https://example.com/update.zip',
                changelog: ReleaseChangelog(
                  summary: LocalizedChangelogText(
                    zh: '新增精选更新摘要提示',
                    en: 'Curated release summary',
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.pumpWidget(
          _wrap(
            onView: () {},
            mobile: mobile,
            source: source,
            locale: const Locale('zh', 'CN'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('新版本 v9.4.0 已发布'), findsOneWidget);
        expect(find.text('新增精选更新摘要提示'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }
}
