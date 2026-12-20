// 职责: 验证更新包后台下载、跨启动复用、取消重试、完整性校验与镜像切换。
// 关联文件:
//   lib/shared/services/update/update_service.dart
//   lib/shared/services/update/models.dart
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/update.dart';

class _Source implements UpdateSource {
  _Source([this.result]);

  UpdateCheckResult? result;

  @override
  Future<UpdateCheckResult> checkForUpdate(String currentVersion) {
    return Future.value(result!);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;

  setUp(() async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    directory = await Directory.systemTemp.createTemp('update_mirror_');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => directory.path);
  });

  tearDown(() async {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (directory.existsSync()) {
      await directory.delete(recursive: true);
    }
  });

  test(
    'checks return before download and reuse the active or ready package',
    () async {
      final started = Completer<HttpRequest>();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var hits = 0;
      server.listen((request) {
        hits++;
        started.complete(request);
      });
      final info = UpdateInfo(
        version: '2.0.0',
        downloadUrl: 'http://127.0.0.1:${server.port}/app.zip',
        fileSize: 7,
      );
      final source = _Source(UpdateAvailable(info));
      final service = UpdateService(source: source);
      await service.init('1.0.0');
      final finished = Completer<void>();
      service.onProgressChanged = (progress) {
        if (progress.state == UpdateDownloadState.downloaded) {
          finished.complete();
        }
      };

      expect(await service.checkForUpdate(), isA<UpdateAvailable>());
      final request = await started.future;
      expect(service.progress.state, UpdateDownloadState.downloading);
      await service.checkForUpdate();
      request.response.write('package');
      await request.response.close();
      await finished.future;
      await service.checkForUpdate();
      expect(service.progress.state, UpdateDownloadState.downloaded);
      expect(hits, 1);

      source.result = const UpdateUpToDate();
      await service.checkForUpdate();
      expect(service.progress.state, UpdateDownloadState.idle);
      expect(service.pendingUpdate, isNull);
      expect(await service.applyUpdate(), isFalse);
    },
  );

  test(
    'a fresh service restores the verified release without opening a download client',
    () async {
      final hits = <String>[];
      final primary = await _server(hits, 'primary', statusCode: 502);
      final mirror = await _server(hits, 'mirror', body: 'package');
      addTearDown(() => primary.close(force: true));
      addTearDown(() => mirror.close(force: true));
      final info = UpdateInfo(
        version: '2.0.0',
        downloadUrl: 'http://127.0.0.1:${primary.port}/app.zip',
        fallbackDownloadUrl: 'http://127.0.0.1:${mirror.port}/app.zip',
        fileSize: 7,
      );
      expect(
        await UpdateService(source: _Source()).downloadUpdate(info),
        isTrue,
      );
      expect(hits, ['primary', 'mirror']);

      var clients = 0;
      final restarted = UpdateService(
        source: _Source(UpdateAvailable(info)),
        createClient: () {
          clients++;
          return Dio();
        },
      );
      await restarted.init('1.0.0');
      final finished = Completer<void>();
      final states = <UpdateDownloadState>[];
      restarted.onProgressChanged = (progress) {
        states.add(progress.state);
        if (progress.state == UpdateDownloadState.downloaded ||
            progress.error != null) {
          finished.complete();
        }
      };
      await restarted.checkForUpdate();
      await finished.future;
      expect(states, [
        UpdateDownloadState.verifying,
        UpdateDownloadState.downloaded,
      ]);
      expect(restarted.pendingUpdate?.version, info.version);
      expect(clients, 0);
      expect(hits, ['primary', 'mirror']);
      restarted.onProgressChanged = null;
      await restarted.cleanup();
      expect(await directory.list().toList(), isEmpty);
    },
  );

  test(
    'missing, truncated and same-size damaged packages are never reused',
    () async {
      final hits = <String>[];
      final server = await _server(hits, 'primary', body: 'package');
      addTearDown(() => server.close(force: true));
      final info = UpdateInfo(
        version: '2.0.0',
        downloadUrl: 'http://127.0.0.1:${server.port}/app.zip',
        fileSize: 7,
      );
      Future<bool> start() =>
          UpdateService(source: _Source()).downloadUpdate(info);
      expect(await start(), isTrue);
      final extension = Platform.isAndroid ? 'apk' : 'zip';
      final package = File('${directory.path}/reveric_update.$extension');
      await package.writeAsString('corrupt');
      expect(await start(), isTrue);
      expect(await package.readAsString(), 'package');
      await package.writeAsString('part');
      expect(await start(), isTrue);
      await package.delete();
      expect(await start(), isTrue);
      await File('${package.path}.sha256').delete();
      expect(await start(), isTrue);
      expect(hits, hasLength(5));
      expect(await start(), isTrue);
      expect(hits, hasLength(5));
    },
  );

  test(
    'cache identity includes version and primary URL even without a known size',
    () async {
      final hits = <String>[];
      final server = await _server(hits, 'primary', body: 'package');
      addTearDown(() => server.close(force: true));
      Future<bool> start(String version, String name) =>
          UpdateService(source: _Source()).downloadUpdate(
            UpdateInfo(
              version: version,
              downloadUrl: 'http://127.0.0.1:${server.port}/$name.zip',
            ),
          );
      expect(await start('2.0.0', 'app'), isTrue);
      expect(await start('2.0.0', 'app'), isTrue);
      expect(hits, hasLength(1));
      expect(await start('2.0.0', 'replacement'), isTrue);
      expect(await start('3.0.0', 'replacement'), isTrue);
      expect(hits, hasLength(3));
    },
  );

  test('a superseded transfer cannot overwrite the current release', () async {
    final firstStarted = Completer<void>();
    final lateClient = Completer<Dio>();
    final hits = <String>[];
    final server = await _server(hits, 'new', body: 'new package');
    addTearDown(() => server.close(force: true));
    final url = 'http://127.0.0.1:${server.port}/app.zip';
    final source = _Source(
      UpdateAvailable(UpdateInfo(version: '3.0.0', downloadUrl: url)),
    );
    final service = UpdateService(
      source: source,
      createClient: () {
        if (!firstStarted.isCompleted) {
          firstStarted.complete();
          return lateClient.future;
        }
        return Dio();
      },
    );
    await service.init('1.0.0');
    final oldDownload = service.downloadUpdate(
      UpdateInfo(version: '2.0.0', downloadUrl: url),
    );
    await firstStarted.future;
    final ready = Completer<void>();
    service.onProgressChanged = (progress) {
      if (progress.state == UpdateDownloadState.downloaded) {
        ready.complete();
      }
    };
    await service.checkForUpdate();
    await ready.future;
    lateClient.complete(Dio());
    expect(await oldDownload, isFalse);
    expect(service.progress.state, UpdateDownloadState.downloaded);
    expect(service.pendingUpdate?.version, '3.0.0');
    expect(hits, ['new']);
  });

  test(
    'incomplete packages are discarded without losing the retry target',
    () async {
      final hits = <String>[];
      final server = await _server(hits, 'primary', body: 'partial');
      addTearDown(() => server.close(force: true));
      final service = UpdateService(source: _Source());
      final info = UpdateInfo(
        version: '2.0.0',
        downloadUrl: 'http://127.0.0.1:${server.port}/app.zip',
        fileSize: 100,
      );
      expect(await service.downloadUpdate(info), isFalse);
      expect(service.progress.error, isNotNull);
      expect(service.pendingUpdate, same(info));
      expect(await service.applyUpdate(), isFalse);
      expect(await directory.list().toList(), isEmpty);
    },
  );

  test('failed GitHub download retries the R2 mirror', () async {
    final hits = <String>[];
    final primary = await _server(hits, 'primary', statusCode: 502);
    final mirror = await _server(hits, 'mirror', body: 'package');
    addTearDown(() => primary.close(force: true));
    addTearDown(() => mirror.close(force: true));

    final service = UpdateService(source: _Source());
    await service.init('1.0.0');
    final downloaded = await service.downloadUpdate(
      UpdateInfo(
        version: '2.0.0',
        downloadUrl: 'http://127.0.0.1:${primary.port}/app.zip',
        fallbackDownloadUrl: 'http://127.0.0.1:${mirror.port}/app.zip',
      ),
    );

    expect(downloaded, isTrue);
    expect(hits, ['primary', 'mirror']);
    final extension = Platform.isAndroid ? 'apk' : 'zip';
    expect(
      await File('${directory.path}/reveric_update.$extension').readAsString(),
      'package',
    );
    expect(service.progress.state, UpdateDownloadState.downloaded);
  });

  test('cancelling the GitHub download does not request the mirror', () async {
    final hits = <String>[];
    final started = Completer<HttpRequest>();
    final primary = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => primary.close(force: true));
    primary.listen((request) {
      hits.add('primary');
      if (!started.isCompleted) {
        started.complete(request);
      } else {
        request.response.write('retry');
        unawaited(request.response.close());
      }
    });
    final mirror = await _server(hits, 'mirror', body: 'package');
    addTearDown(() => mirror.close(force: true));

    final info = UpdateInfo(
      version: '2.0.0',
      downloadUrl: 'http://127.0.0.1:${primary.port}/app.zip',
      fallbackDownloadUrl: 'http://127.0.0.1:${mirror.port}/app.zip',
    );
    final service = UpdateService(source: _Source(UpdateAvailable(info)));
    await service.init('1.0.0');
    final download = service.downloadUpdate(info);
    final request = await started.future;
    service.cancelDownload();
    await request.response.close();

    expect(await download, isFalse);
    expect(hits, ['primary']);
    expect(service.pendingUpdate, same(info));
    await service.checkForUpdate();
    expect(service.progress.state, UpdateDownloadState.idle);
    expect(await service.downloadUpdate(service.pendingUpdate!), isTrue);
    expect(hits, ['primary', 'primary']);
  });
}

Future<HttpServer> _server(
  List<String> hits,
  String name, {
  int statusCode = 200,
  String body = '',
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    hits.add(name);
    request.response.statusCode = statusCode;
    request.response.write(body);
    await request.response.close();
  });
  return server;
}
