// 职责: 验证更新检查、提醒历史及下载对当前代理设置的使用。
// 关联文件:
//   lib/shared/providers/update_providers.dart
//   lib/shared/services/update.dart
//   lib/shared/providers/settings_providers.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/network_proxy.dart';
import 'package:reveric/shared/providers/novel_providers.dart'
    show appDatabaseProvider;
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/providers/update_providers.dart';
import 'package:reveric/shared/services/update.dart';

class _Source implements UpdateSource {
  int calls = 0;
  Future<UpdateCheckResult> Function() response = () async =>
      const UpdateAvailable(
        UpdateInfo(
          version: '9.0.0',
          downloadUrl: 'https://example.com/update.zip',
        ),
      );

  @override
  Future<UpdateCheckResult> checkForUpdate(String currentVersion) {
    calls++;
    return response();
  }
}

class _CheckService extends UpdateService {
  _CheckService({required super.source});

  @override
  Future<bool> downloadUpdate(UpdateInfo info) async => false;
}

class _Settings extends AppSettingsNotifier {
  @override
  Future<AppSettings> build() async => AppSettings(
    theme: AppTheme.reveric,
    themeMode: AppThemeMode.light,
    language: 'en',
    aiSettings: AiSettings.defaults(),
  );

  void changeProxy(NetworkProxy proxy) {
    state = AsyncData(state.requireValue.copyWith(networkProxy: proxy));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer create(_Source source, {AppDatabase? database}) =>
      ProviderContainer.test(
        overrides: [
          updateServiceProvider.overrideWithValue(
            _CheckService(source: source),
          ),
          if (database != null) appDatabaseProvider.overrideWithValue(database),
        ],
      );

  test(
    'downloads read changed proxy settings and can return to direct',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final directory = await Directory.systemTemp.createTemp('update_proxy_');
      addTearDown(() => directory.delete(recursive: true));
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final requests = <(int, String?)>[];
      final servers = <HttpServer>[];
      for (var index = 0; index < 3; index++) {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        servers.add(server);
        addTearDown(() => server.close(force: true));
        server.listen((request) async {
          requests.add((
            index,
            request.headers.value(HttpHeaders.proxyAuthorizationHeader),
          ));
          final bytes = utf8.encode('package $index');
          request.response.contentLength = bytes.length;
          request.response.add(bytes);
          await request.response.close();
        });
      }
      final container = ProviderContainer.test(
        overrides: [
          appSettingsProvider.overrideWith(_Settings.new),
          updateSourceProvider.overrideWithValue(_Source()),
        ],
      );
      await container.read(appSettingsProvider.future);
      final settings =
          container.read(appSettingsProvider.notifier) as _Settings;
      final service = container.read(updateServiceProvider);
      for (var index = 0; index < 3; index++) {
        settings.changeProxy(
          index < 2
              ? NetworkProxy(
                  mode: NetworkProxyMode.custom,
                  url: 'http://127.0.0.1:${servers[index].port}',
                  username: 'test',
                  password: 'pass$index',
                )
              : const NetworkProxy(mode: NetworkProxyMode.direct),
        );
        expect(
          await service.downloadUpdate(
            UpdateInfo(
              version: '9.0.$index',
              downloadUrl: 'http://127.0.0.1:${servers[2].port}/update.zip',
            ),
          ),
          isTrue,
        );
        final extension = Platform.isAndroid ? 'apk' : 'zip';
        expect(
          await File(
            '${directory.path}/reveric_update.$extension',
          ).readAsString(),
          'package $index',
        );
        expect(service.progress.state, UpdateDownloadState.downloaded);
      }
      expect(requests, [
        (0, 'Basic ${base64Encode(utf8.encode('test:pass0'))}'),
        (1, 'Basic ${base64Encode(utf8.encode('test:pass1'))}'),
        (2, null),
      ]);
    },
  );

  test('the default update source reads from R2', () {
    final container = ProviderContainer.test();
    expect(container.read(updateSourceProvider), isA<R2UpdateSource>());
  });

  test('startup and overlapping refreshes share one request', () async {
    final source = _Source();
    final pending = Completer<UpdateCheckResult>();
    source.response = () => pending.future;
    final container = create(source);
    final startup = container.read(latestReleaseProvider.future);
    final refresh = container
        .read(latestReleaseProvider.notifier)
        .refresh(force: true);
    await Future<void>.delayed(Duration.zero);
    expect(source.calls, 1);
    pending.complete(const UpdateUpToDate());
    await startup;
    await refresh;
    expect(container.read(latestReleaseProvider).value, isA<UpdateUpToDate>());
  });

  test('hourly polling retries failures and stops on disposal', () {
    fakeAsync((time) {
      final source = _Source()..response = () async => const UpdateUpToDate();
      final container = ProviderContainer(
        overrides: [
          updateServiceProvider.overrideWithValue(
            _CheckService(source: source),
          ),
        ],
      );
      container.read(latestReleaseProvider);
      time.flushMicrotasks();
      expect(source.calls, 1);
      source.response = () async => const UpdateCheckFailed('offline');
      time.elapse(const Duration(minutes: 59, seconds: 59));
      expect(source.calls, 1);
      time.elapse(const Duration(seconds: 1));
      expect(source.calls, 2);
      expect(
        container.read(latestReleaseProvider).value,
        isA<UpdateUpToDate>(),
      );

      source.response = () async => const UpdateAvailable(
        UpdateInfo(
          version: '9.1.0',
          downloadUrl: 'https://example.com/app.zip',
        ),
      );
      time.elapse(const Duration(hours: 1));
      expect(source.calls, 3);
      expect(container.read(availableUpdateProvider)?.version, '9.1.0');
      container.dispose();
      time.elapse(const Duration(hours: 2));
      expect(source.calls, 3);
    });
  });

  test('manual and foreground checks share a poll and reset the timer', () {
    fakeAsync((time) {
      final source = _Source();
      final container = ProviderContainer(
        overrides: [
          updateServiceProvider.overrideWithValue(
            _CheckService(source: source),
          ),
        ],
      );
      final notifier = container.read(latestReleaseProvider.notifier);
      time.elapse(const Duration(minutes: 30));
      unawaited(notifier.refresh(force: true));
      time.elapse(const Duration(minutes: 30));
      expect(source.calls, 2);

      final pending = Completer<UpdateCheckResult>();
      source.response = () => pending.future;
      time.elapse(const Duration(minutes: 30));
      expect(source.calls, 3);
      unawaited(notifier.refresh());
      unawaited(notifier.refresh(force: true));
      time.elapse(const Duration(hours: 1));
      expect(source.calls, 3);
      pending.complete(const UpdateUpToDate());
      time.flushMicrotasks();
      expect(
        container.read(latestReleaseProvider).value,
        isA<UpdateUpToDate>(),
      );
      container.dispose();
    });
  });

  test(
    'foreground checks are throttled, manual checks bypass interval',
    () async {
      final source = _Source();
      final container = create(source);
      await container.read(latestReleaseProvider.future);
      final notifier = container.read(latestReleaseProvider.notifier);
      await notifier.refresh();
      expect(source.calls, 1);
      await notifier.refresh(now: DateTime.now().add(const Duration(hours: 1)));
      expect(source.calls, 2);
      await notifier.refresh(force: true);
      expect(source.calls, 3);
    },
  );

  test(
    'background refresh keeps existing version while pending and after failure',
    () async {
      final source = _Source();
      final container = create(source);
      final initial = await container.read(latestReleaseProvider.future);
      final pending = Completer<UpdateCheckResult>();
      source.response = () => pending.future;
      final notifier = container.read(latestReleaseProvider.notifier);
      final refresh = notifier.refresh(
        now: DateTime.now().add(const Duration(hours: 1)),
      );
      expect(container.read(latestReleaseProvider).value, same(initial));
      expect(container.read(latestReleaseProvider).isLoading, false);
      pending.complete(const UpdateCheckFailed('offline'));
      await refresh;
      expect(container.read(latestReleaseProvider).value, same(initial));
      source.response = () async => const UpdateUpToDate();
      await notifier.refresh(force: true);
      expect(container.read(availableUpdateProvider), isNull);
    },
  );

  for (final initial in <UpdateCheckResult>[
    const UpdateUpToDate(),
    const UpdateAvailable(
      UpdateInfo(
        version: '9.0.0',
        downloadUrl: 'https://example.com/update.zip',
      ),
    ),
  ]) {
    test(
      'manual check exposes failure and can recover from $initial',
      () async {
        final source = _Source()..response = () async => initial;
        final container = create(source);
        await container.read(latestReleaseProvider.future);
        final pending = Completer<UpdateCheckResult>();
        source.response = () => pending.future;
        final notifier = container.read(latestReleaseProvider.notifier);
        final refresh = notifier.refresh(force: true);
        expect(container.read(latestReleaseProvider).value, same(initial));
        expect(container.read(latestReleaseProvider).isLoading, false);
        final duplicate = notifier.refresh(force: true);
        pending.complete(const UpdateCheckFailed('offline'));
        await Future.wait([refresh, duplicate]);
        expect(source.calls, 2);
        expect(
          container.read(latestReleaseProvider).value,
          isA<UpdateCheckFailed>(),
        );
        source.response = () async => const UpdateAvailable(
          UpdateInfo(
            version: '9.1.0',
            downloadUrl: 'https://example.com/update.zip',
          ),
        );
        await notifier.refresh(force: true);
        expect(container.read(availableUpdateProvider)?.version, '9.1.0');
      },
    );
  }

  test(
    'manual check joining a background request still exposes failure',
    () async {
      final source = _Source()..response = () async => const UpdateUpToDate();
      final container = create(source);
      await container.read(latestReleaseProvider.future);
      final pending = Completer<UpdateCheckResult>();
      source.response = () => pending.future;
      final notifier = container.read(latestReleaseProvider.notifier);
      final background = notifier.refresh(
        now: DateTime.now().add(const Duration(hours: 1)),
      );
      final manual = notifier.refresh(force: true);
      pending.complete(const UpdateCheckFailed('offline'));
      await Future.wait([background, manual]);
      expect(source.calls, 2);
      expect(
        container.read(latestReleaseProvider).value,
        isA<UpdateCheckFailed>(),
      );
    },
  );

  test('initial failure can recover through a manual check', () async {
    final source = _Source()
      ..response = () async => const UpdateCheckFailed('offline');
    final container = create(source);
    expect(
      await container.read(latestReleaseProvider.future),
      isA<UpdateCheckFailed>(),
    );
    source.response = () async => const UpdateUpToDate();
    await container.read(latestReleaseProvider.notifier).refresh(force: true);
    expect(container.read(latestReleaseProvider).value, isA<UpdateUpToDate>());
  });

  test(
    'shown versions stay suppressed across containers; a new version can notify',
    () async {
      final database = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(database.close);
      final first = create(_Source(), database: database);
      await first.read(latestReleaseProvider.future);
      final notifier = first.read(latestReleaseProvider.notifier);
      expect(await notifier.shouldNotify('9.0.0'), true);
      await notifier.markNotified('9.0.0');
      expect(await notifier.shouldNotify('9.0.0'), false);
      final second = create(_Source(), database: database);
      await second.read(latestReleaseProvider.future);
      final restored = second.read(latestReleaseProvider.notifier);
      expect(await restored.shouldNotify('9.0.0'), false);
      expect(await restored.shouldNotify('9.1.0'), true);
    },
  );
}
