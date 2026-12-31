// 职责: 为应用库和作品库创建共用 WAL 的后台读写连接。
// 关联文件:
//   lib/shared/database/app_database.dart
//   lib/shared/database/novel_content_database.dart

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

DatabaseConnection openPooledDatabase(File file) {
  return NativeDatabase.createBackgroundConnection(
    file,
    readPool: 2,
    setup: (db) {
      db.execute('PRAGMA busy_timeout = 3000');
      final mode = db.select('PRAGMA journal_mode = WAL').single.values.single;
      if (mode != 'wal') {
        throw StateError('SQLite could not enable WAL (journal_mode=$mode)');
      }
    },
  );
}
