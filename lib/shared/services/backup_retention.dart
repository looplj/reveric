// 职责: 只轮换本地已完成且可明确识别来源的自动备份与恢复前安全备份。
// 关联文件:
//   lib/shared/services/auto_backup_scheduler.dart
//   lib/shared/services/backup_service.dart
// 遵循的 Rules:
//   .agents/rules/data-deletion.md
//   .agents/rules/file-access.md

import 'dart:io';

import 'package:path/path.dart' as p;

import '../logger/app_logger.dart';

final _log = AppLogger.forModule('BackupRetention');

abstract final class BackupRetention {
  static const _automatic = 'reveric_backup_auto_';
  static const _safety = 'reveric_before_restore_';

  /// 仅调度器拿到完整成功回执后才标记来源。旧包与手动包无法区分，永不猜测。
  static Future<void> automatic(String directory, String path) async {
    final file = File(path);
    if (!p.equals(file.parent.path, directory) ||
        !RegExp(
          r'^reveric_backup_\d{8}_\d{6}(?:_\d+)?\.zip$',
        ).hasMatch(p.basename(path))) {
      return;
    }
    try {
      if (await FileSystemEntity.type(path, followLinks: false) !=
              FileSystemEntityType.file ||
          await file.length() == 0) {
        return;
      }
      final stamp = DateTime.now().toUtc().microsecondsSinceEpoch;
      final target = p.join(directory, '$_automatic$stamp.zip');
      if (await FileSystemEntity.type(target, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const FileSystemException('Automatic backup name is occupied');
      }
      final current = await file.rename(target);
      await _trim(current, _automatic, 5);
    } on FileSystemException catch (error, stack) {
      _report(error, stack);
    }
  }

  static Future<void> beforeRestore(String path) =>
      _trim(File(path), _safety, 3);

  static Future<void> _trim(File current, String prefix, int limit) async {
    final name = RegExp(
      '^${RegExp.escape(prefix)}'
      r'\d{16}\.zip$',
    );
    final directory = current.parent;
    try {
      if (!name.hasMatch(p.basename(current.path)) ||
          await FileSystemEntity.type(directory.path, followLinks: false) !=
              FileSystemEntityType.directory ||
          await FileSystemEntity.type(current.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await current.length() == 0) {
        return;
      }
      final previous = <File>[];
      await for (final entry in directory.list(followLinks: false)) {
        if (entry is File &&
            !p.equals(entry.path, current.path) &&
            name.hasMatch(p.basename(entry.path))) {
          previous.add(entry);
        }
      }
      // 固定长度的 UTC 微秒时间戳按文件名排序。即使系统时间回拨，也保护刚创建的一份。
      previous.sort((a, b) => b.path.compareTo(a.path));
      for (final file in previous.skip(limit - 1)) {
        try {
          if (await FileSystemEntity.type(file.path, followLinks: false) ==
              FileSystemEntityType.file) {
            await file.delete();
          }
        } on FileSystemException catch (error, stack) {
          _report(error, stack);
        }
      }
    } on FileSystemException catch (error, stack) {
      _report(error, stack);
    }
  }

  static void _report(FileSystemException error, StackTrace stack) {
    _log.error(
      'Local backup retention failed code=${error.osError?.errorCode}',
      error: error.message,
      stackTrace: stack,
    );
  }
}
