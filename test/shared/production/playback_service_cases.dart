// 职责: 验证共享预览播放器的异步创建、切换、释放和失败恢复。
// 关联文件:
//   lib/shared/services/production/playback_service.dart
//   third/video_player/lib/video_player.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/logger/startup_failure_reporter.dart';
import 'package:reveric/shared/services/crash_reporting/native_crash_reporting.dart';
import 'package:reveric/shared/services/production/playback_service.dart';
// 与组件测试一致，仅替换本地插件已经依赖的平台接口。
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Platform platform;
  late PlaybackService service;
  late List<String> phases;
  late List<String> errors;
  const path = 'pubspec.yaml';

  setUp(() {
    final original = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform = _Platform();
    phases = [];
    errors = [];
    service = PlaybackService(
      initializeRuntime: () async {},
      recordPhase: (phase) async => phases.add(phase.name),
      reporter: UnhandledErrorReporter(
        createReporter: () => StartupFailureReporter(
          getEnabled: () async => true,
          getDeviceId: () async => 'test',
          httpClient: MockClient((request) async {
            final event = jsonDecode(request.body)['events'].single;
            errors.add("${event['error_code']}|${event['exception_message']}");
            return http.Response('', 204);
          }),
        ),
      ),
    );
    addTearDown(() => VideoPlayerPlatform.instance = original);
  });

  test('local range proxy is opened as network playback', () async {
    const proxy = 'http://127.0.0.1:9123/media';
    await service.open(owner: 'remote', path: proxy);
    expect(service.player.dataSource, proxy);
    expect(service.player.dataSourceType, DataSourceType.network);
    await service.dispose();
  });

  test('opening B waits for the native release of A', () async {
    await service.open(owner: 'A', path: path);
    final gate = platform.releaseGate = Completer<void>();
    final release = service.release('A');
    await platform.releasing.future;
    final open = service.open(owner: 'B', path: path);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    gate.complete();
    await Future.wait([open, release]);
    expect(platform.events, ['create 1', 'release 1', 'done 1', 'create 2']);
    expect(phases, [
      'opening',
      'ready',
      'releasing',
      'idle',
      'opening',
      'ready',
    ]);
    await service.release('A');
    expect(service.active.value, 'B');
    await service.dispose();
  });

  test(
    'reopening the same owner cannot publish the cancelled player',
    () async {
      final gate = platform.createGate = Completer<void>();
      final first = service.open(owner: 'A', path: path, play: true);
      await platform.creating.future;
      final release = service.release('A');
      final second = service.open(owner: 'A', path: path);
      gate.complete();
      await Future.wait([first, release, second]);
      expect(platform.events, ['create 1', 'release 1', 'done 1', 'create 2']);
      expect(service.active.value, 'A');
      await service.dispose();
    },
  );

  test('dispose drains release and cancels queued opens', () async {
    await service.open(owner: 'A', path: path);
    final gate = platform.releaseGate = Completer<void>();
    final release = service.release('A');
    await platform.releasing.future;
    final open = service.open(owner: 'B', path: path);
    final closing = service.dispose().then(
      (_) => platform.events.add('closed'),
    );
    await Future<void>.delayed(Duration.zero);
    gate.complete();
    await Future.wait([release, open, closing]);
    expect(platform.events, ['create 1', 'release 1', 'done 1', 'closed']);
  });

  test('platform creation failure does not block cleanup or retry', () async {
    platform.failCreate = true;
    await expectLater(
      service.open(owner: 'A', path: path).timeout(const Duration(seconds: 2)),
      throwsStateError,
    );
    platform.failCreate = false;
    await service.open(owner: 'B', path: path);
    expect(platform.events, ['create 1', 'create 2']);
    expect(
      errors.single,
      startsWith('playback_error|phase=playback_error error=reason=opening'),
    );
    expect(errors.single, isNot(contains('secret')));
    expect(errors.single, isNot(contains(path)));
    await service.dispose();
  });
  test(
    'direct controls change diagnostics only on state transitions',
    () async {
      await service.open(owner: 'A', path: path);
      final player = service.player;
      await player.play();
      player.value = player.value.copyWith(
        position: const Duration(seconds: 1),
      );
      await player.pause();
      await service.playOrPause();
      await service.release('A');
      expect(phases, [
        'opening',
        'ready',
        'playing',
        'paused',
        'playing',
        'releasing',
        'idle',
      ]);
      expect(errors, isEmpty);
      await service.dispose();
    },
  );

  for (final (code, reason) in [
    ('media open error', 'media_open'),
    ('video size error', 'size_or_texture'),
    ('media timeout', 'metadata_timeout'),
  ]) {
    test('$code releases the failed player before retry', () async {
      platform.eventError = PlatformException(
        code: code,
        message: 'secret video',
      );
      await expectLater(
        service.open(owner: 'A', path: path),
        throwsA(isA<PlatformException>()),
      );
      platform.eventError = null;
      await service.open(owner: 'B', path: path);
      expect(platform.events, ['create 1', 'release 1', 'done 1', 'create 2']);
      expect(errors.single, contains('reason=$reason'));
      expect(errors.single, isNot(contains('secret')));
      await service.dispose();
    });
  }

  test(
    'Media3 details reach the preview but only the code is reported',
    () async {
      final error = PlatformException(
        code: 'VideoError',
        message: 'secret video',
        details: {
          'errorCode': 2005,
          'errorCodeName': 'ERROR_CODE_IO_FILE_NOT_FOUND',
          'causeTypes': ['java.io.FileNotFoundException'],
        },
      );
      platform.eventError = error;
      await expectLater(
        service.open(owner: 'A', path: path),
        throwsA(same(error)),
      );
      await service.dispose();
      expect(errors.single, contains('reason=media3_2005'));
      expect(errors.single, isNot(contains('secret')));
      expect(errors.single, isNot(contains('FileNotFoundException')));
    },
  );

  test('opening a missing file releases the active player', () async {
    await service.open(owner: 'A', path: path);
    await expectLater(
      service.open(owner: 'B', path: 'missing_media_file_for_test.mp4'),
      throwsA(isA<FileSystemException>()),
    );
    expect(service.active.value, isNull);
    expect(platform.events, ['create 1', 'release 1', 'done 1']);
    await service.release('A');
    await service.open(owner: 'C', path: path);
    expect(service.active.value, 'C');
    expect(platform.events, ['create 1', 'release 1', 'done 1', 'create 2']);
    expect(errors.single, contains('reason=file_unavailable'));
    await service.dispose();
  });

  test('player stream failure is sanitized and reported once', () async {
    await service.open(owner: 'A', path: path);
    final player = service.player;
    player.value = player.value.copyWith(errorDescription: 'private input');
    player.value = player.value.copyWith(errorDescription: 'private input 2');
    await Future<void>.delayed(Duration.zero);
    expect(phases.last, PlaybackPhase.failed.name);
    expect(errors.single, contains('playback_error'));
    expect(errors.single, isNot(contains('private')));
    await service.dispose();
  });
}

class _Platform extends VideoPlayerPlatform {
  final events = <String>[];
  final creating = Completer<void>();
  final releasing = Completer<void>();
  Completer<void>? createGate;
  Completer<void>? releaseGate;
  bool failCreate = false;
  PlatformException? eventError;
  int count = 0;

  @override
  Future<void> init() async {}

  @override
  Future<int> createWithOptions(VideoCreationOptions options) async {
    final id = ++count;
    events.add('create $id');
    if (!creating.isCompleted) {
      creating.complete();
    }
    await createGate?.future;
    if (failCreate) {
      throw StateError('secret file path');
    }
    return id;
  }

  @override
  Future<void> dispose(int playerId) async {
    events.add('release $playerId');
    if (!releasing.isCompleted) {
      releasing.complete();
    }
    await releaseGate?.future;
    events.add('done $playerId');
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    if (eventError != null) {
      return Stream.error(eventError!);
    }
    return Stream.value(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  Future<void> play(int playerId) async => events.add('play $playerId');
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
}
