// 职责: 验证最近崩溃转储整理、原生摘要解析、扫描与上报标记。
// 关联文件:
//   lib/shared/services/crash_reporting/native_crash_reporting.dart
//   lib/shared/logger/startup_failure_reporter.dart

import 'dart:io';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/services/anonymous_file_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:reveric/shared/logger/startup_failure_reporter.dart';
import 'package:reveric/shared/services/crash_reporting/native_crash_reporting.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('native_crash_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('latest dump', () {
    test('absent crash directory has no dump', () async {
      expect(
        await NativeCrashReporting.prepareLatestDump('${tempDir.path}/missing'),
        isNull,
      );
    });

    test('copies newest nonempty dump and preserves originals', () async {
      final old = File('${tempDir.path}/crash_old.dmp')
        ..writeAsBytesSync([1])
        ..setLastModifiedSync(DateTime(2026, 1));
      final newer = File('${tempDir.path}/crash_new.dmp')
        ..writeAsBytesSync([2, 3])
        ..setLastModifiedSync(DateTime(2026, 2));
      File('${tempDir.path}/crash_empty.dmp').writeAsBytesSync([]);
      File('${tempDir.path}/unrelated.dmp').writeAsBytesSync([4]);
      final latest = await NativeCrashReporting.prepareLatestDump(tempDir.path);
      expect(latest!.path, '${tempDir.path}/latest.dump');
      expect(await latest.readAsBytes(), [2, 3]);
      expect(await latest.lastModified(), await newer.lastModified());
      expect(await old.readAsBytes(), [1]);
      expect(await newer.readAsBytes(), [2, 3]);
      await NativeCrashReporting.prepareLatestDump(tempDir.path);
      expect(await latest.readAsBytes(), [2, 3]);
      newer
        ..writeAsBytesSync([5])
        ..setLastModifiedSync(DateTime(2026, 3));
      await NativeCrashReporting.prepareLatestDump(tempDir.path);
      expect(await latest.readAsBytes(), [5]);
      expect(tempDir.listSync().where((f) => f.path.endsWith('.tmp')), isEmpty);
    });

    test('keeps a newer existing latest.dump', () async {
      File('${tempDir.path}/crash_old.dmp')
        ..writeAsBytesSync([1])
        ..setLastModifiedSync(DateTime(2026, 1));
      final latest = File('${tempDir.path}/latest.dump')
        ..writeAsBytesSync([2])
        ..setLastModifiedSync(DateTime(2026, 2));
      await NativeCrashReporting.prepareLatestDump(tempDir.path);
      expect(await latest.readAsBytes(), [2]);
    });

    test('empty dumps do not become upload attachments', () async {
      File('${tempDir.path}/crash_empty.dmp').writeAsBytesSync([]);
      File('${tempDir.path}/latest.dump').writeAsBytesSync([]);
      expect(
        await NativeCrashReporting.prepareLatestDump(tempDir.path),
        isNull,
      );
    });

    test(
      'failed replacement preserves source and removes staging file',
      () async {
        final source = File('${tempDir.path}/crash_new.dmp')
          ..writeAsBytesSync([1, 2]);
        Directory('${tempDir.path}/latest.dump').createSync();
        await expectLater(
          NativeCrashReporting.prepareLatestDump(tempDir.path),
          throwsA(isA<FileSystemException>()),
        );
        expect(await source.readAsBytes(), [1, 2]);
        expect(
          tempDir.listSync().where((f) => f.path.endsWith('.tmp')),
          isEmpty,
        );
      },
    );

    test(
      'startup prepares dump even when summary was already reported',
      () async {
        File('${tempDir.path}/crash_old.dmp').writeAsBytesSync([1, 2]);
        final reporting = NativeCrashReporting(
          reportSink:
              ({required phase, required error, required stackTrace}) async {
                fail('No pending summary should be uploaded');
              },
        );
        await reporting.reportPendingCrashes(tempDir.path);
        expect(await File('${tempDir.path}/latest.dump').readAsBytes(), [1, 2]);
      },
    );
  });

  File writeSummary(
    String name, {
    String kind = 'unhandled_exception',
    String timestamp = '2026-08-06T12:00:00 (local)',
    String pid = '1234',
    String exceptionCode = '0xC0000005',
    String exceptionAddress = '0x00007FFB12345678',
    String module = r'C:\app\flutter_windows.dll',
    String dumpFile = r'C:\app\crashes\crash.dmp',
  }) {
    final file = File('${tempDir.path}/$name');
    file.writeAsStringSync(
      'kind: $kind\n'
      'timestamp: $timestamp\n'
      'pid: $pid\n'
      'exception_code: $exceptionCode\n'
      'exception_address: $exceptionAddress\n'
      'module: $module\n'
      'dump_file: $dumpFile\n',
    );
    return file;
  }

  test('tryParseSummary parses a native crash summary', () {
    final file = writeSummary('crash_20260806_120000_pid1234.txt');

    final summary = NativeCrashReporting.tryParseSummary(file);

    expect(summary, isNotNull);
    expect(summary!.kind, 'unhandled_exception');
    expect(summary.occurredAt, '2026-08-06T12:00:00 (local)');
    expect(summary.pid, '1234');
    expect(summary.exceptionCode, '0xC0000005');
    expect(summary.exceptionAddress, '0x00007FFB12345678');
    expect(summary.module, r'C:\app\flutter_windows.dll');
    expect(summary.dumpPath, r'C:\app\crashes\crash.dmp');
    expect(summary.diagnostics, isEmpty);
  });

  test(
    'tray crash keeps the original build, fault and shutdown context',
    () async {
      final file = writeSummary(
        'crash_tray.txt',
        module: r'C:\app\cnativeapi.dll',
        exceptionAddress: '0x00007FFB000947DC',
      );
      file.writeAsStringSync(
        'build: 0.12.1+35\r\nrva: 0x000947DC\r\n'
        'access: read\r\ntarget: near_null\r\nthread: main\r\n'
        'uptime_ms: 32100\r\nexit_source: tray\r\nprior_phase: requested\r\n',
        mode: FileMode.append,
      );
      final reports = <String>[];
      await NativeCrashReporting(
        reportSink:
            ({required phase, required error, required stackTrace}) async {
              expect(stackTrace.toString(), isEmpty);
              reports.add('phase=$phase error=$error');
              return StartupFailureReportOutcome.reported;
            },
      ).reportPendingCrashes(tempDir.path);
      expect(reports.single.length, lessThanOrEqualTo(500));
      expect(reports.single, contains('module=cnativeapi.dll'));
      expect(reports.single, isNot(contains(r'C:\app')));
      expect(reports.single, contains('build=0.12.1+35 rva=0x000947DC'));
      expect(
        reports.single,
        contains('access=read target=near_null thread=main'),
      );
      expect(
        reports.single,
        contains('uptime_ms=32100 exit_source=tray prior_phase=requested'),
      );
    },
  );

  test(
    'native crash preserves playback order and elapsed time on replay',
    () async {
      final file = writeSummary('crash_playback.txt');
      file.writeAsStringSync(
        'playback: playing>releasing\nplayback_ms: 125\n'
        'build: 0.13.0+45\nrva: 0x00000000\naccess: execute\ntarget: null\n'
        'thread: other\nuptime_ms: 6570813\nexit_source: none\nprior_phase: running\n',
        mode: FileMode.append,
      );
      final reports = <String>[];
      final reporting = NativeCrashReporting(
        reportSink:
            ({required phase, required error, required stackTrace}) async {
              reports.add('phase=$phase error=$error');
              return StartupFailureReportOutcome.reported;
            },
      );
      await reporting.reportPendingCrashes(tempDir.path);
      await reporting.reportPendingCrashes(tempDir.path);
      expect(
        reports.single,
        contains('playback=playing>releasing playback_ms=125'),
      );
      expect(reports.single, contains('prior_phase=running'));
      expect(reports.single.length, lessThanOrEqualTo(500));
    },
  );

  test('playback channel sends only phase names', () async {
    const channel = MethodChannel('reveric/crash_reporting');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    for (final phase in PlaybackPhase.values) {
      await NativeCrashReporting.recordPlaybackPhase(phase);
    }
    expect(calls.map((c) => c.method), everyElement('recordPlaybackPhase'));
    expect(
      calls.map((c) => c.arguments),
      PlaybackPhase.values.map((p) => p.name),
    );
  });

  test('getCrashDumpDir queries the native crash_reporting channel', () async {
    const channel = MethodChannel('reveric/crash_reporting');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      return r'C:\Users\tester\AppData\Roaming\ai.reveric\Reveric\crashes';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final dir = await NativeCrashReporting.getCrashDumpDir();
    expect(methods, ['getCrashDumpDir']);
    expect(dir, r'C:\Users\tester\AppData\Roaming\ai.reveric\Reveric\crashes');
  });

  test('invalid optional values do not leak or suppress the crash', () {
    final file = writeSummary('crash_invalid_fields.txt');
    file.writeAsStringSync(
      'rva: private\nexit_source: private\nthread: private\n'
      'playback: playing>private\nplayback_ms: private\n'
      'target: 0x123456789\naccess: write\nextra: private\n',
      mode: FileMode.append,
    );
    final summary = NativeCrashReporting.tryParseSummary(file)!;
    expect(summary.diagnostics, {'access': 'write'});
    expect(NativeCrashReport(summary).toString(), isNot(contains('private')));
  });

  test(
    'configure passes the marker session token to the native handler',
    () async {
      const channel = MethodChannel('reveric/crash_reporting');
      final marker = File('${tempDir.path}/session_running.marker')
        ..writeAsStringSync(jsonEncode({'session_token': '123456-42'}));
      MethodCall? received;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            received = call;
            return {'crashDumpDir': tempDir.path};
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      expect(
        await NativeCrashReporting().configure(sessionMarkerPath: marker.path),
        tempDir.path,
      );
      expect(received!.arguments['sessionToken'], '123456-42');
      expect(received!.arguments['sessionMarkerPath'], marker.path);
    },
  );

  test('unreadable summary has an explicit read failure reason', () {
    final failures = <String>[];
    final summary = NativeCrashReporting.tryParseSummary(
      File('${tempDir.path}/missing.txt'),
      onFailure: failures.add,
    );
    expect(summary, isNull);
    expect(failures, ['read_failed']);
  });

  test('tryParseSummary returns null for malformed content', () {
    final file = File('${tempDir.path}/crash_bad.txt')
      ..writeAsStringSync('garbage without expected fields\n');

    expect(NativeCrashReporting.tryParseSummary(file), isNull);
  });

  test(
    'UTF-8 BOM and dump failure remain diagnosable without uploading paths',
    () {
      final file = writeSummary('crash_bom.txt');
      file.writeAsStringSync('\uFEFF${file.readAsStringSync()}dump_error: 5\n');
      final summary = NativeCrashReporting.tryParseSummary(file)!;
      expect(summary.kind, 'unhandled_exception');
      expect(summary.dumpError, '5');
      final report = NativeCrashReport(summary).toString();
      expect(report, contains('classification=confirmed_crash'));
      expect(report, contains('dump_error=5'));
      expect(report, contains('module=flutter_windows.dll'));
      expect(report, isNot(contains(r'C:\app')));
    },
  );

  test(
    'malformed summary is reported as diagnostic failure, not crash proof',
    () async {
      final file = File('${tempDir.path}/crash_bad.txt')
        ..writeAsStringSync('private garbage');
      final reports = <String>[];
      final reporting = NativeCrashReporting(
        reportSink:
            ({required phase, required error, required stackTrace}) async {
              reports.add('$phase|$error');
              return StartupFailureReportOutcome.reported;
            },
      );
      await reporting.reportPendingCrashes(tempDir.path);
      expect(reports.single, startsWith('native_crash_summary_parse_failed|'));
      expect(reports.single, isNot(contains('private garbage')));
      expect(reports.single, isNot(contains('confirmed_crash')));
      expect(file.existsSync(), isFalse);
      expect(
        File('${tempDir.path}/crash_bad.reported.txt').existsSync(),
        isTrue,
      );
      await reporting.reportPendingCrashes(tempDir.path);
      expect(reports, hasLength(1));
    },
  );

  test(
    'scanPending skips reported and non-summary files, sorted by name',
    () async {
      writeSummary('crash_20260806_120200_pid2.txt', pid: '2');
      writeSummary('crash_20260806_120000_pid1.txt', pid: '1');
      writeSummary('crash_20260805_235900_pid0.reported.txt', pid: '0');
      File(
        '${tempDir.path}/crash_20260806_120100_pid9.dmp',
      ).writeAsStringSync('binary');
      File('${tempDir.path}/unrelated.txt').writeAsStringSync('x');

      final reporting = NativeCrashReporting(
        reportSink:
            ({required phase, required error, required stackTrace}) async {
              return StartupFailureReportOutcome.reported;
            },
      );
      final pending = reporting.scanPending(tempDir.path);

      expect(pending, hasLength(2));
      expect(pending[0].pid, '1');
      expect(pending[1].pid, '2');
    },
  );

  test(
    'reportPendingCrashes reports and renames summaries to .reported.txt',
    () async {
      writeSummary('crash_20260806_120000_pid1.txt');
      final reports = <String>[];
      final reporting = NativeCrashReporting(
        reportSink:
            ({required phase, required error, required stackTrace}) async {
              reports.add('$phase|$error');
              return StartupFailureReportOutcome.reported;
            },
      );

      await reporting.reportPendingCrashes(tempDir.path);

      expect(reports, hasLength(1));
      expect(reports.single, startsWith('native_crash|'));
      expect(reports.single, contains('0xC0000005'));
      expect(reports.single, contains('flutter_windows.dll'));

      // 已上报文件被改名，再次扫描为空。
      expect(reporting.scanPending(tempDir.path), isEmpty);
      expect(
        File(
          '${tempDir.path}/crash_20260806_120000_pid1.reported.txt',
        ).existsSync(),
        isTrue,
      );
    },
  );

  test(
    'reportPendingCrashes caps reports per launch and retains unsent summaries',
    () async {
      for (var i = 0; i < NativeCrashReporting.maxReportsPerLaunch + 2; i++) {
        writeSummary(
          'crash_20260806_1200${i.toString().padLeft(2, '0')}_pid$i.txt',
          pid: '$i',
        );
      }
      final reports = <String>[];
      final reporting = NativeCrashReporting(
        reportSink:
            ({required phase, required error, required stackTrace}) async {
              reports.add('$phase|$error');
              return StartupFailureReportOutcome.reported;
            },
      );

      await reporting.reportPendingCrashes(tempDir.path);

      // 只上报最新的 maxReportsPerLaunch 条，未确认的文件保留下次发送。
      expect(reports, hasLength(NativeCrashReporting.maxReportsPerLaunch));
      expect(reports.first, contains('pid=2'));
      expect(reporting.scanPending(tempDir.path), hasLength(2));
    },
  );

  test(
    'automatic upload zips only the dump and removes it after confirmation',
    () async {
      final dump = File(
        '${tempDir.path}/crash_20261224_154201_pid42_v0.15.0+82.dmp',
      );
      final bytes = [...'MDMP'.codeUnits, ...List.filled(48, 0)];
      await dump.writeAsBytes(bytes);
      final copy = File('${tempDir.path}/latest.dump');
      final attachment = await NativeCrashReporting.prepareLatestDump(
        tempDir.path,
      );
      expect(attachment?.path, dump.path);
      expect(copy.existsSync(), isFalse);
      final old = await dump.copy(
        '${tempDir.path}/crash_20261222_154201_pid42.dmp',
      );
      final link = Link(
        '${tempDir.path}/crash_20261224_154201_pid45_v0.15.0.dmp',
      );
      if (!Platform.isWindows) {
        link.createSync(old.path);
      }
      var calls = 0;
      var enabled = false;
      Future<void> run() => NativeCrashReporting.uploadPendingDumps(
        tempDir.path,
        enabled: () async => enabled,
        service: AnonymousFileService(
          baseUrl: 'https://example.invalid',
          createClient: () => MockClient((r) async {
            calls++;
            expect(r.headers['X-App-Version'], '0.15.0+82');
            expect(r.url.path, '/v1/diagnostics');
            expect(r.headers['Content-Type'], 'application/zip');
            final dumpEntry = ZipDecoder()
                .decodeBytes(r.bodyBytes)
                .files
                .single;
            expect(dumpEntry.name, 'minidump.dmp');
            expect(dumpEntry.content, bytes);
            if (calls == 1) {
              return http.Response('', 503);
            }
            if (calls == 2) {
              return http.Response('{}', 201);
            }
            if (calls == 4) {
              await dump.writeAsBytes([...bytes, 1]);
            }
            return http.Response(
              jsonEncode({'upload_id': 'upload-$calls'}),
              201,
            );
          }),
        ),
      );
      await run();
      expect(calls, 0);
      enabled = true;
      await run();
      await run();
      expect(dump.existsSync(), true);
      expect(copy.existsSync(), false);
      await run();
      await run();
      expect(calls, 3);
      expect(dump.existsSync(), false);
      expect(old.existsSync(), true);
      await dump.writeAsBytes(bytes);
      await copy.writeAsBytes([...bytes.reversed]);
      await run();
      expect(calls, 4);
      expect(await dump.readAsBytes(), [...bytes, 1]);
      expect(await copy.readAsBytes(), [...bytes.reversed]);
    },
  );

  test('keeps the summary pending when upload is retryable', () async {
    writeSummary('crash_20260806_120000_pid1.txt');
    final reporting = NativeCrashReporting(
      reportSink:
          ({required phase, required error, required stackTrace}) async {
            return StartupFailureReportOutcome.retryableFailure;
          },
    );

    await reporting.reportPendingCrashes(tempDir.path);

    expect(reporting.scanPending(tempDir.path), hasLength(1));
    expect(
      File('${tempDir.path}/crash_20260806_120000_pid1.txt').existsSync(),
      isTrue,
    );
  });
}
