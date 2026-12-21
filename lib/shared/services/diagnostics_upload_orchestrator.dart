// 职责: 用户确认后，上传当前应用日志、可用的窗口响应日志和最近崩溃转储。
// 关联文件:
//   lib/shared/services/anonymous_file_service.dart
//   lib/shared/services/crash_reporting/native_crash_reporting.dart
//   lib/shared/widgets/settings/diagnostics_upload_button.dart
//   windows/runner/window_diagnostics.cpp
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/file-access.md
//   .agents/rules/error-handling.md

import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../logger/app_logger.dart';
import 'anonymous_file_service.dart';
import 'crash_reporting/native_crash_reporting.dart';

final _log = AppLogger.forModule('DiagnosticsUpload');

class DiagnosticsUploadOrchestrator {
  static const _windowLogName = 'window_response.log';

  Future<UploadResult> upload({
    required String logPath,
    required AnonymousFileService uploadService,
    String? crashDumpDir,
  }) async {
    var stage = 'collect';
    try {
      final logFile = File(logPath);
      final logBytes = await logFile.readAsBytes();
      // Windows runner 在应用日志旁写入当前响应日志，不收集轮转备份或链接。
      final windowLog = File(p.join(logFile.parent.path, _windowLogName));
      final windowLogType = await FileSystemEntity.type(
        windowLog.path,
        followLinks: false,
      );
      final windowBytes = windowLogType == FileSystemEntityType.file
          ? await windowLog.readAsBytes()
          : null;
      final hasWindowLog = windowBytes != null && windowBytes.isNotEmpty;
      final dumpDir =
          crashDumpDir ??
          await NativeCrashReporting.resolveCrashDumpDir(logPath: logPath);
      final dump = dumpDir == null
          ? null
          : await NativeCrashReporting.prepareLatestDump(dumpDir);
      final useZip = dump != null || hasWindowLog;
      final List<int> bytes;
      if (useZip) {
        stage = 'bundle';
        final dumpBytes = await dump?.readAsBytes();
        bytes = await Isolate.run(() {
          final archive = Archive()
            ..addFile(ArchiveFile.bytes('latest.log', logBytes));
          if (dumpBytes != null) {
            archive.addFile(ArchiveFile.bytes('latest.dump', dumpBytes));
          }
          if (hasWindowLog) {
            archive.addFile(ArchiveFile.bytes(_windowLogName, windowBytes));
          }
          return ZipEncoder().encodeBytes(archive);
        });
      } else {
        bytes = logBytes;
      }
      // 后端 diagnostics namespace 的单文件上限为 50 MB。
      if (bytes.isEmpty || bytes.length > 50 * 1024 * 1024) {
        throw StateError('Diagnostic upload size is outside the allowed range');
      }
      stage = 'upload';
      _log.info(
        'Uploading diagnostics dump=${dump != null} '
        'windowLog=$hasWindowLog bytes=${bytes.length}',
      );
      final result = await uploadService.upload(
        namespace: 'diagnostics',
        fileBytes: bytes,
        contentType: useZip ? 'application/zip' : 'text/plain',
      );
      if (!result.success || result.error != null) {
        _log.warning(
          'Diagnostic upload failed stage=$stage error=${result.error}',
        );
        return UploadResult(
          uploadId: result.uploadId,
          success: false,
          error: result.error,
        );
      }
      return result;
    } catch (error, stackTrace) {
      _log.error(
        'Diagnostic upload failed stage=$stage',
        error: error,
        stackTrace: stackTrace,
      );
      return const UploadResult(
        success: false,
        error: 'Diagnostic upload failed',
      );
    }
  }
}
