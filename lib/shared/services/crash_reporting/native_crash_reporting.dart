// 职责: 桥接 Windows 崩溃诊断，整理最近转储并扫描、上报原生摘要。
// 关联文件:
//   lib/main.dart
//   lib/shared/logger/startup_failure_reporter.dart
//   lib/shared/services/crash_reporting/crash_sentinel.dart
//   lib/shared/services/diagnostics_export_orchestrator.dart
//   lib/shared/services/diagnostics_upload_orchestrator.dart
// 遵循的 Rules:
//   .agents/rules/error-handling.md
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../app_config.dart';
import '../../logger/app_logger.dart';
import '../../logger/startup_failure_reporter.dart';
import '../anonymous_file_service.dart';
import '../anonymous_reporting_consent_service.dart';
import 'crash_sentinel.dart';

final _log = AppLogger.forModule('NativeCrashReporting');

/// 与 Windows runner 的 kPlaybackPhases 共享名称，禁止包含用户输入。
enum PlaybackPhase {
  idle,
  opening,
  ready,
  playing,
  paused,
  capture,
  releasing,
  failed,
}

/// 一次原生崩溃的摘要，由 Windows runner 写入的 `crash_*.txt` 解析而来。
class NativeCrashSummary {
  const NativeCrashSummary({
    required this.txtPath,
    required this.kind,
    required this.occurredAt,
    required this.pid,
    required this.exceptionCode,
    required this.exceptionAddress,
    required this.module,
    required this.dumpPath,
    this.dumpError = 'unknown',
    this.diagnostics = const {},
  });

  /// 摘要 txt 文件路径（上报成功后会被改名标记）。
  final String txtPath;

  /// 崩溃类别：unhandled_exception / abort。
  final String kind;

  /// 崩溃发生时间（原生侧本地时间字符串，原样保留）。
  final String occurredAt;

  final String pid;
  final String exceptionCode;
  final String exceptionAddress;

  /// 崩溃地址所在模块（通常是 flutter_windows.dll 或某个驱动 DLL），可为空。
  final String module;

  /// minidump 文件路径；dump 写入失败时为空字符串。
  final String dumpPath;
  final String dumpError;
  final Map<String, String> diagnostics;

  @override
  String toString() =>
      'NativeCrashSummary(kind=$kind, code=$exceptionCode, '
      'module=$module, at=$occurredAt)';
}

/// 原生崩溃诊断异常，仅用作上报载荷。
class NativeCrashReport implements Exception {
  const NativeCrashReport(this.summary);

  final NativeCrashSummary summary;

  @override
  String toString() =>
      'NativeCrashReport: classification=confirmed_crash kind=${summary.kind} dump_error=${summary.dumpError} '
      'code=${summary.exceptionCode} addr=${summary.exceptionAddress} '
      'module=${p.windows.basename(summary.module)} pid=${summary.pid} at=${summary.occurredAt} '
      'dump_written=${summary.dumpPath.isNotEmpty}'
      '${summary.diagnostics.entries.map((e) => ' ${e.key}=${e.value}').join()}';
}

/// Windows 原生崩溃转储的 Dart 侧桥接。
///
/// 原生侧（windows/runner/crash_handler.cpp）在进程崩溃时把 minidump 与摘要
/// 写入 `%APPDATA%\<CompanyName>\<ProductName>\crashes`；这里在下次启动时扫描该目录，
/// 上报未处理过的摘要并把 txt 改名为 `.reported.txt` 防止重复上报。
/// 新版转储由匿名上报开关控制，收到服务端上传回执后清理原文件。
class NativeCrashReporting {
  NativeCrashReporting({CrashReportSink? reportSink})
    : _reportSink = reportSink ?? _defaultReportSink;

  final CrashReportSink _reportSink;

  static Future<StartupFailureReportOutcome> _defaultReportSink({
    required String phase,
    required Object error,
    required StackTrace stackTrace,
  }) {
    return StartupFailureReporter().reportWithOutcome(
      phase: phase,
      error: error,
      stackTrace: stackTrace,
    );
  }

  static const MethodChannel _channel = MethodChannel(
    'reveric/crash_reporting',
  );

  static Future<String?> getCrashDumpDir() async {
    try {
      final dir = await _channel
          .invokeMethod<String>('getCrashDumpDir')
          .timeout(const Duration(seconds: 1));
      if (dir != null && dir.isNotEmpty) {
        return dir;
      }
      _log.error('Native getCrashDumpDir returned unexpected payload: $dir');
      return null;
    } catch (error, stackTrace) {
      _log.error(
        'Failed to query native crash dump directory',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  /// 解析崩溃转储目录。
  ///
  /// Windows 上优先向原生 runner 查询（`%APPDATA%\<CompanyName>\<ProductName>\crashes`，
  /// 与 `logs/` 同级），保持原生侧为单一路径真源；其他平台按日志目录的同级 `crashes` 解析。
  static Future<String?> resolveCrashDumpDir({String? logPath}) async {
    if (Platform.isWindows) {
      final nativeDir = await getCrashDumpDir();
      if (nativeDir != null) {
        return nativeDir;
      }
    }
    if (logPath == null) {
      return null;
    }
    return p.join(File(logPath).parent.parent.path, 'crashes');
  }

  static Future<void> recordPlaybackPhase(PlaybackPhase phase) async {
    try {
      await _channel
          .invokeMethod<void>('recordPlaybackPhase', phase.name)
          .timeout(const Duration(seconds: 1));
    } catch (error, stackTrace) {
      _log.error(
        'Failed to record playback phase=${phase.name}',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// 每次启动限制上传份数，未发送的留待下次启动。
  static const int maxReportsPerLaunch = 5;

  static final RegExp _summaryFileName = RegExp(r'^crash_.*\.txt$');

  // 旧摘要没有这些字段。新字段逐项校验，避免把任意文件内容带入匿名报告。
  static final _phase = PlaybackPhase.values
      .map((phase) => phase.name)
      .join('|');
  static final _diagnosticFields = {
    'playback': RegExp('^($_phase)>($_phase)\$'),
    'playback_ms': RegExp(r'^[0-9]{1,10}$'),
    'build': RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+(?:[+-][\w.-]+)?$'),
    'rva': RegExp(r'^0x[0-9a-fA-F]{1,8}$'),
    'access': RegExp(r'^(read|write|execute|unknown)$'),
    'target': RegExp(r'^(null|near_null|other)$'),
    'thread': RegExp(r'^(main|other)$'),
    'uptime_ms': RegExp(r'^[0-9]{1,20}$'),
    'exit_source': RegExp(r'^(none|tray|update|system|window)$'),
    'prior_phase': RegExp(
      r'^(running|requested|cleanup_completed|marker_delete_failed)$',
    ),
  };

  /// 新版转储直接用原文件作为附件，旧版转储沿用 latest.dump 副本。
  static Future<File?> prepareLatestDump(String crashDumpDir) async {
    final directory = Directory(crashDumpDir);
    if (!await directory.exists()) {
      return null;
    }
    final latest = File(p.join(crashDumpDir, 'latest.dump'));
    File? newest;
    DateTime? modified;
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) {
        continue;
      }
      final name = p.basename(entity.path);
      if (name != 'latest.dump' && !RegExp(r'^crash_.*\.dmp$').hasMatch(name)) {
        continue;
      }
      final stat = await entity.stat();
      if (stat.size > 0 &&
          (modified == null ||
              stat.modified.isAfter(modified) ||
              (stat.modified == modified && name == 'latest.dump'))) {
        newest = entity;
        modified = stat.modified;
      }
    }
    if (newest == null ||
        newest.path == latest.path ||
        _dumpName.hasMatch(p.basename(newest.path))) {
      return newest;
    }

    // 同目录临时副本 + rename，防止中途失败留下不完整的 latest.dump。
    final staging = File(
      p.join(crashDumpDir, '.latest-${const Uuid().v4()}.tmp'),
    );
    try {
      await newest.copy(staging.path);
      await staging.setLastModified(modified!);
      await staging.rename(latest.path);
      return latest;
    } finally {
      if (await staging.exists()) {
        await staging.delete();
      }
    }
  }

  /// 把会话 marker 路径交给原生侧（正常退出时删除），返回崩溃转储目录。
  ///
  /// 仅 Windows 可用。失败时记录错误并返回 null —— 崩溃诊断能力降级，
  /// 但不阻断启动（降级行为：日志可见、可测试）。
  Future<String?> configure({required String sessionMarkerPath}) async {
    try {
      final result = await _channel
          .invokeMethod<Map<Object?, Object?>>('configure', {
            'sessionMarkerPath': sessionMarkerPath,
            'sessionToken':
                (jsonDecode(await File(sessionMarkerPath).readAsString())
                    as Map)['session_token'],
          });
      final dir = result?['crashDumpDir'];
      if (dir is String && dir.isNotEmpty) {
        return dir;
      }
      _log.error('Native configure returned unexpected payload: $result');
      return null;
    } catch (error, stackTrace) {
      _log.error(
        'Failed to configure native crash reporting',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  /// 扫描崩溃目录，返回尚未上报的崩溃摘要（按文件名时间升序）。
  List<NativeCrashSummary> scanPending(
    String crashDumpDir, {
    void Function(File, String)? onFailure,
  }) {
    final dir = Directory(crashDumpDir);
    if (!dir.existsSync()) {
      return const [];
    }
    final summaries = <NativeCrashSummary>[];
    for (final entity in dir.listSync()) {
      if (entity is! File) {
        continue;
      }
      final name = p.basename(entity.path);
      if (!_summaryFileName.hasMatch(name) || name.contains('.reported.')) {
        continue;
      }
      final summary = tryParseSummary(
        entity,
        onFailure: (code) => onFailure?.call(entity, code),
      );
      if (summary != null) {
        summaries.add(summary);
      }
    }
    summaries.sort((a, b) => a.txtPath.compareTo(b.txtPath));
    return summaries;
  }

  /// 解析单个摘要 txt；内容不可读或缺字段时记录错误并返回 null。
  static NativeCrashSummary? tryParseSummary(
    File txtFile, {
    void Function(String)? onFailure,
  }) {
    final String content;
    try {
      content = txtFile.readAsStringSync().replaceFirst(RegExp(r'^\uFEFF'), '');
    } catch (error, stackTrace) {
      _log.error(
        'Failed to read crash summary ${txtFile.path}',
        error: error,
        stackTrace: stackTrace,
      );
      onFailure?.call('read_failed');
      return null;
    }
    final fields = <String, String>{};
    for (final line in content.split('\n')) {
      final separator = line.indexOf(': ');
      if (separator <= 0) {
        continue;
      }
      fields[line.substring(0, separator)] = line
          .substring(separator + 2)
          .trim();
    }
    if (!const {'unhandled_exception', 'abort'}.contains(fields['kind']) ||
        !RegExp(r'^0x[0-9a-fA-F]+$').hasMatch(fields['exception_code'] ?? '')) {
      _log.error('Malformed crash summary ${p.basename(txtFile.path)}');
      onFailure?.call('parse_failed');
      return null;
    }
    return NativeCrashSummary(
      txtPath: txtFile.path,
      kind: fields['kind'] ?? '',
      occurredAt: fields['timestamp'] ?? '',
      pid: fields['pid'] ?? '',
      exceptionCode: fields['exception_code'] ?? '',
      exceptionAddress: fields['exception_address'] ?? '',
      module: fields['module'] ?? '',
      dumpPath: fields['dump_file'] ?? '',
      dumpError: fields['dump_error'] ?? 'unknown',
      diagnostics: {
        for (final entry in _diagnosticFields.entries)
          if (fields[entry.key] case final String value
              when value.length <= 32 && entry.value.hasMatch(value))
            entry.key: value,
      },
    );
  }

  /// 上报未处理的崩溃摘要；成功后把 txt 改名为 `.reported.txt`。
  Future<void> reportPendingCrashes(String crashDumpDir) async {
    try {
      await prepareLatestDump(crashDumpDir);
    } catch (error, stackTrace) {
      // 整理附件失败不阻断摘要上报；手动上传时会重试并显示失败。
      _log.error(
        'Failed to prepare latest native dump',
        error: error,
        stackTrace: stackTrace,
      );
    }
    final failures = <(File, String)>[];
    final pending = scanPending(
      crashDumpDir,
      onFailure: (file, code) => failures.add((file, code)),
    );
    for (final (file, code) in failures.take(maxReportsPerLaunch)) {
      try {
        final outcome = await _reportSink(
          phase: 'native_crash_summary_$code',
          error: StateError('summary_$code file=${p.basename(file.path)}'),
          stackTrace: StackTrace.current,
        );
        if (code == 'parse_failed' &&
            outcome != StartupFailureReportOutcome.retryableFailure) {
          await file.rename(
            '${file.path.substring(0, file.path.length - 4)}.reported.txt',
          );
        }
      } catch (error, stackTrace) {
        _log.error(
          'Failed to report crash summary diagnostic',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    if (pending.isEmpty) {
      return;
    }
    _log.warning(
      'Found ${pending.length} unreported native crash(es) in $crashDumpDir',
    );

    final staleCount = pending.length > maxReportsPerLaunch
        ? pending.length - maxReportsPerLaunch
        : 0;
    for (final summary in pending.sublist(staleCount)) {
      try {
        final report = NativeCrashReport(summary);
        _log.warning(report.toString());
        final outcome = await _reportSink(
          phase: 'native_crash',
          error: report,
          // 当前栈只反映下次启动的补报流程，还会挤占原生摘要的 500 字符预算。
          stackTrace: StackTrace.empty,
        );
        if (outcome != StartupFailureReportOutcome.retryableFailure) {
          await markReported(summary);
        } else {
          _log.warning(
            'Native crash report retained for retry: ${summary.txtPath}',
          );
        }
      } catch (error, stackTrace) {
        _log.error(
          'Failed to report native crash ${summary.txtPath}',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
  }

  // 仅发送新版 runner 生成的文件。旧转储仍由用户主动上传。
  static final _dumpName = RegExp(
    r'^crash_[0-9]{8}_[0-9]{6}_pid[0-9]+_v([0-9]+\.[0-9]+\.[0-9]+[\w.+-]*)\.dmp$',
  );

  // 自动上报只包含转储，文件名与手动诊断包中的 latest.dump 区分。
  static Future<List<int>> _zipDump(String path, int expectedLength) =>
      Isolate.run(() {
        final bytes = File(path).readAsBytesSync();
        if (bytes.length != expectedLength ||
            bytes.buffer.asByteData().getUint32(0) != 0x4d444d50) {
          throw const FormatException('Incomplete minidump');
        }
        final archive = Archive()
          ..addFile(ArchiveFile.bytes('minidump.dmp', bytes));
        return ZipEncoder().encodeBytes(archive);
      });

  static Future<void> uploadPendingDumps(
    String dir, {
    Future<bool> Function()? enabled,
    AnonymousFileService? service,
  }) async {
    final consent =
        enabled ?? const AnonymousReportingConsentService().isGranted;
    final uploader =
        service ??
        AnonymousFileService(
          createClient: http.Client.new,
          baseUrl: diagnosticsBaseUrl,
        );
    try {
      final directory = Directory(dir);
      if (!await directory.exists()) {
        return;
      }
      final dumps = await directory
          .list(followLinks: false)
          .where(
            (entry) =>
                entry is File && _dumpName.hasMatch(p.basename(entry.path)),
          )
          .toList();
      dumps.sort((a, b) => b.path.compareTo(a.path));
      var attempts = 0;
      for (final entry in dumps) {
        if (attempts >= maxReportsPerLaunch || !await consent()) {
          break;
        }
        final file = File(entry.path);
        try {
          final before = await file.stat();
          final length = before.size;
          if (length < 32 || length > 50 * 1024 * 1024) {
            _log.warning('Invalid minidump length=$length, retaining file');
            continue;
          }
          final zip = await _zipDump(file.path, length);
          final version = _dumpName
              .firstMatch(p.basename(file.path))!
              .group(1)!;
          if (!await consent()) {
            break;
          }
          attempts++;
          final result = await uploader.upload(
            namespace: 'diagnostics',
            contentType: 'application/zip',
            crashBuild: version,
            fileBytes: zip,
          );
          if (!result.success ||
              result.uploadId == null ||
              result.uploadId!.isEmpty) {
            throw const FormatException('Missing minidump upload receipt');
          }
          // 只清理本次上传的文件，上传期间被替换或修改的文件留待下次处理。
          if (await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.file) {
            continue;
          }
          final after = await file.stat();
          if (after.size == length && after.modified == before.modified) {
            await file.delete();
          }
        } catch (error, stack) {
          _log.error(
            'Minidump delivery or cleanup failed, will retry',
            error: error,
            stackTrace: stack,
          );
        }
      }
    } catch (error, stack) {
      _log.error(
        'Minidump scan or consent check failed, will retry',
        error: error,
        stackTrace: stack,
      );
    }
  }

  /// 把摘要 txt 改名为 `.reported.txt`，防止下次启动重复上报。
  Future<void> markReported(NativeCrashSummary summary) async {
    final txtFile = File(summary.txtPath);
    if (!txtFile.existsSync()) {
      return;
    }
    final reportedPath = p.join(
      p.dirname(summary.txtPath),
      '${p.basenameWithoutExtension(summary.txtPath)}.reported.txt',
    );
    try {
      await txtFile.rename(reportedPath);
    } catch (error, stackTrace) {
      _log.error(
        'Failed to mark crash summary as reported: ${summary.txtPath}',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}
