// 职责: 验证日志构造前的级别判断、动态级别过滤、文件输出与归档行为
// 关联文件:
//   lib/shared/logger/log_manager.dart
//   lib/shared/logger/compact_printer.dart
//   lib/shared/logger/app_logger.dart
// 遵循的 Rules:
//   .agents/rules/directory-structure.md
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:reveric/shared/logger/app_logger.dart';
import 'package:reveric/shared/logger/compact_printer.dart';
import 'package:reveric/shared/logger/log_manager.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('guarded logging', () {
    late Directory tempDir;
    final manager = LogManager.instance;
    final module = AppLogger.forModule('GuardTest');
    final events = <LogEvent>[];
    final outputs = <OutputEvent>[];
    void onLog(LogEvent event) => events.add(event);
    void onOutput(OutputEvent event) => outputs.add(event);

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp(
        'reveric_guard_log_test_',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => tempDir.path,
          );
      await manager.initialize(level: Level.info);
      expect(manager.isInitialized, isTrue);
      events.clear();
      outputs.clear();
      Logger.addLogListener(onLog);
      Logger.addOutputListener(onOutput);
    });

    tearDown(() async {
      Logger.removeLogListener(onLog);
      Logger.removeOutputListener(onOutput);
      await manager.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
      await tempDir.delete(recursive: true);
    });

    test('info threshold skips message evaluation and debug/trace events', () {
      String forbidden() => throw StateError('disabled builder executed');
      if (AppLogger.isDebugEnabled) {
        AppLogger.debug(forbidden());
      }
      if (AppLogger.isTraceEnabled) {
        AppLogger.trace(forbidden());
      }
      if (module.isDebugEnabled) {
        module.debug(forbidden());
      }
      if (module.isTraceEnabled) {
        module.trace(forbidden());
      }
      AppLogger.debug('static debug');
      AppLogger.trace('static trace');
      module.debug('module debug');
      module.trace('module trace');
      manager.debug('direct debug');
      manager.trace('direct trace');
      expect(events, isEmpty);
      expect(outputs, isEmpty);
    });

    test('enabled messages evaluate once and preserve module prefixes', () {
      AppLogger.setLogLevel(Level.trace);
      events.clear();
      outputs.clear();
      var calls = 0;
      String message() => 'message ${++calls}';
      if (AppLogger.isDebugEnabled) {
        AppLogger.debug(message());
      }
      if (AppLogger.isTraceEnabled) {
        AppLogger.trace(message());
      }
      if (module.isDebugEnabled) {
        module.debug(message());
      }
      if (module.isTraceEnabled) {
        module.trace(message());
      }
      expect(calls, 4);
      expect(events.map((event) => event.message), [
        'message 1',
        'message 2',
        '[GuardTest] message 3',
        '[GuardTest] message 4',
      ]);
      expect(outputs.map((event) => event.level), [
        Level.debug,
        Level.trace,
        Level.debug,
        Level.trace,
      ]);
    });

    test('runtime thresholds use the same predicate as output filtering', () {
      for (final threshold in [
        Level.trace,
        Level.debug,
        Level.info,
        Level.off,
      ]) {
        AppLogger.setLogLevel(threshold);
        outputs.clear();
        var builds = 0;
        String message() {
          builds++;
          return 'dynamic';
        }

        if (module.isTraceEnabled) {
          module.trace(message());
        }
        if (module.isDebugEnabled) {
          module.debug(message());
        }
        module.info('info');
        module.warning('warning');
        module.error('error');
        final levels = [
          Level.trace,
          Level.debug,
          Level.info,
          Level.warning,
          Level.error,
        ];
        expect(
          outputs.map((event) => event.level),
          levels.where(module.isEnabled),
        );
        expect(
          builds,
          [Level.trace, Level.debug].where(module.isEnabled).length,
        );
      }
    });

    test(
      'switching levels keeps file output alive and flushes on dispose',
      () async {
        AppLogger.setLogLevel(Level.debug);
        if (module.isDebugEnabled) {
          module.debug('first enabled marker');
        }
        AppLogger.setLogLevel(Level.info);
        module.debug('disabled marker');
        AppLogger.setLogLevel(Level.trace);
        if (module.isTraceEnabled) {
          module.trace('second enabled marker');
        }
        final path = manager.logFilePath!;
        await manager.dispose();
        final content = await File(path).readAsString();
        expect(content, contains('[DEBUG] [GuardTest] first enabled marker'));
        expect(content, contains('[TRACE] [GuardTest] second enabled marker'));
        expect(content, isNot(contains('disabled marker')));
        expect('=== Reveric Startup Log ==='.allMatches(content), hasLength(1));
      },
    );
  });

  group('CompactLogPrinter', () {
    test('writes normal events on one line with time, level and module', () {
      final time = DateTime.utc(2026, 9, 24, 12, 34, 56);
      final lines = CompactLogPrinter().log(
        LogEvent(Level.info, '[Agent] request completed', time: time),
      );

      expect(lines, [
        '2026-09-24T12:34:56.000Z [INFO] [Agent] request completed',
      ]);
    });

    test('preserves multiline errors and every supplied stack frame', () {
      const message = '[Agent] request failed\nprovider response detail';
      final error = StateError('upstream failed\nresponse body');
      final stack = List.generate(
        12,
        (index) => '#$index caller$index (package:example/app.dart:$index:1)',
      ).join('\n');
      final lines = CompactLogPrinter().log(
        LogEvent(
          Level.error,
          message,
          error: error,
          stackTrace: StackTrace.fromString(stack),
        ),
      );

      expect(lines.first, endsWith('[ERROR] $message'));
      expect(lines[1], 'Error: $error');
      expect(lines[2], stack);
    });
  });

  group('LogManager file rotation', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('reveric_log_test_');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<void> startLogger() async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(channel, (call) async => tempDir.path);
      addTearDown(() async {
        await LogManager.instance.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      });
      await LogManager.instance.initialize();
      expect(LogManager.instance.isInitialized, isTrue);
    }

    test('keeps a small current log on startup', () async {
      final dir = await Directory(p.join(tempDir.path, 'logs')).create();
      final latest = await File(
        p.join(dir.path, 'latest.log'),
      ).writeAsString('previous');
      await startLogger();
      expect(await latest.readAsString(), startsWith('previous'));
      expect(await _startupLogFiles(dir), isEmpty);
    });

    test(
      'logger rotates a large log and discards old archives first',
      () async {
        final dir = await Directory(p.join(tempDir.path, 'logs')).create();
        final latest = await File(
          p.join(dir.path, 'latest.log'),
        ).open(mode: FileMode.write);
        await latest.truncate(16 * 1024 * 1024 + 1);
        await latest.close();
        final marker = await File(
          p.join(dir.path, 'session_running.marker'),
        ).create();
        final response = await File(
          p.join(dir.path, 'window_response.log'),
        ).create();
        for (var i = 0; i < 9; i++) {
          await File(
            p.join(dir.path, 'startup_2025-01-0${i + 1}T01-00-00.000.log'),
          ).create();
        }
        await startLogger();
        expect(await marker.exists(), isTrue);
        expect(await response.exists(), isTrue);
        final archives = await _startupLogFiles(dir);
        expect(archives, hasLength(6));
        expect(archives.any((f) => f.lengthSync() > 16 * 1024 * 1024), isTrue);
        expect(
          archives.any((f) => f.path.contains('startup_2025-01-01')),
          isFalse,
        );
      },
    );

    test('appendCheckpointSync persists a checkpoint immediately', () {
      final file = File(p.join(tempDir.path, 'latest.log'));

      LogManager.appendCheckpointSync(
        file.path,
        'native call started',
        timestamp: DateTime.utc(2026, 8, 6, 12),
      );

      final content = file.readAsStringSync();
      expect(content, contains('2026-08-06T12:00:00.000Z'));
      expect(content, contains('[Checkpoint] native call started'));
    });
  });
}

Future<List<File>> _startupLogFiles(Directory directory) async {
  return directory
      .listSync()
      .whereType<File>()
      .where((file) => p.basename(file.path).startsWith('startup_'))
      .toList();
}
