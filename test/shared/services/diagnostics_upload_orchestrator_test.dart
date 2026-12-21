// 职责: 验证手动上传保留日志原文、按需打包窗口响应日志和崩溃记录，并报告失败。
// 关联文件:
//   lib/shared/services/diagnostics_upload_orchestrator.dart
//   lib/shared/services/anonymous_file_service.dart
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/services/anonymous_file_service.dart';
import 'package:reveric/shared/services/diagnostics_upload_orchestrator.dart';

void main() {
  late Directory directory;
  late File log;
  setUp(() {
    directory = Directory.systemTemp.createTempSync('diagnostics_upload_');
    Directory('${directory.path}/logs').createSync();
    log = File('${directory.path}/logs/latest.log')..writeAsStringSync('原始日志');
  });
  tearDown(() => directory.deleteSync(recursive: true));
  for (final (withDump, windowLog) in [
    (false, null),
    (true, null),
    (false, ''),
    (false, 'hung=1 active=flutter\r\nhung=0 inputs=2\r\n'),
    (true, 'hung=1 active=flutter\r\n'),
  ]) {
    final size = windowLog?.length;
    test('uploads logs with dump=$withDump windowBytes=$size', () async {
      final window = File('${log.parent.path}/window_response.log');
      if (windowLog != null) {
        window.writeAsStringSync(windowLog);
      }
      File('${window.path}.previous').writeAsStringSync('older data');
      final hasWindowLog = windowLog != null && windowLog.isNotEmpty;
      if (withDump) {
        Directory('${directory.path}/crashes').createSync();
        File(
          '${directory.path}/crashes/crash_test.dmp',
        ).writeAsBytesSync([1, 2, 3]);
      }
      final client = MockClient((request) async {
        if (withDump || hasWindowLog) {
          expect(request.headers['Content-Type'], 'application/zip');
          final archive = ZipDecoder().decodeBytes(request.bodyBytes);
          expect(
            archive.files.map((f) => f.name),
            unorderedEquals([
              'latest.log',
              if (withDump) 'latest.dump',
              if (hasWindowLog) 'window_response.log',
            ]),
          );
          if (withDump) {
            expect(archive.findFile('latest.dump')!.content, [1, 2, 3]);
          }
          if (hasWindowLog) {
            expect(
              archive.findFile('window_response.log')!.content,
              window.readAsBytesSync(),
            );
          }
          expect(
            archive.findFile('latest.log')!.content,
            log.readAsBytesSync(),
          );
        } else {
          expect(request.headers['Content-Type'], 'text/plain');
          expect(request.bodyBytes, log.readAsBytesSync());
        }
        return http.Response('{"upload_id":"test-report"}', 201);
      });
      addTearDown(client.close);
      final result = await DiagnosticsUploadOrchestrator().upload(
        logPath: log.path,
        uploadService: AnonymousFileService(
          createClient: () => client,
          baseUrl: 'https://example.com',
        ),
      );
      expect(result.success, true);
      expect(log.existsSync(), true);
    });
  }
  test(
    'uploads dump from explicit crashDumpDir outside the log parent',
    () async {
      final externalCrashes = Directory('${directory.path}/native_crashes')
        ..createSync();
      File(
        '${externalCrashes.path}/crash_20261219_183411.dmp',
      ).writeAsBytesSync([9, 8, 7]);
      final client = MockClient((request) async {
        expect(request.headers['Content-Type'], 'application/zip');
        final archive = ZipDecoder().decodeBytes(request.bodyBytes);
        expect(archive.files.map((f) => f.name), ['latest.log', 'latest.dump']);
        expect(archive.findFile('latest.dump')!.content, [9, 8, 7]);
        return http.Response('{"upload_id":"test-external-dump"}', 201);
      });
      addTearDown(client.close);
      final result = await DiagnosticsUploadOrchestrator().upload(
        logPath: log.path,
        crashDumpDir: externalCrashes.path,
        uploadService: AnonymousFileService(
          createClient: () => client,
          baseUrl: 'https://example.com',
        ),
      );
      expect(result.success, true);
    },
  );
  test('rate limit failure is reported and preserves local log', () async {
    final window = File('${log.parent.path}/window_response.log')
      ..writeAsStringSync('hung=1');
    final client = MockClient(
      (_) async => http.Response('{"error":"rate_limited"}', 429),
    );
    addTearDown(client.close);
    final result = await DiagnosticsUploadOrchestrator().upload(
      logPath: log.path,
      uploadService: AnonymousFileService(
        createClient: () => client,
        baseUrl: 'https://example.com',
      ),
    );
    expect(result.success, false);
    expect(log.existsSync(), true);
    expect(window.readAsStringSync(), 'hung=1');
  });
}
