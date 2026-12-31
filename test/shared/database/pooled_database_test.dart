// 职责: 通过应用库和作品库的文件入口验证读连接在写事务期间的可用性和隔离性。
// 关联文件:
//   lib/shared/database/app_database.dart
//   lib/shared/database/novel_content_database.dart
//   lib/shared/database/pooled_database.dart

import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show GeneratedDatabase;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

class _TestPaths extends PathProviderPlatform {
  _TestPaths(this.root);

  final Directory root;

  @override
  Future<String> getApplicationSupportPath() async => root.path;

  @override
  Future<String> getTemporaryPath() async => root.path;
}

Future<void> _verifyConcurrentReads(
  GeneratedDatabase database, {
  required Future<String?> Function() read,
  required Future<void> Function(String value) write,
}) async {
  final mode = await database.customSelect('PRAGMA journal_mode').getSingle();
  expect(mode.read<String>('journal_mode'), 'wal');
  await write('before');

  // 在事务外注册读取回调，避免 Drift 将其路由到当前事务的写连接。
  final written = Completer<void>();
  final externalReads = written.future.then(
    (_) => Future.wait([read(), read()]),
  );
  await database.transaction(() async {
    await write('after');
    expect(await read(), 'after');
    written.complete();
    expect(await externalReads.timeout(const Duration(seconds: 5)), [
      'before',
      'before',
    ]);
  });
  expect(await read(), 'after');
}

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('reveric_read_pool_');
    addTearDown(() async {
      await root.delete(recursive: true);
    });
  });

  test(
    'app readers see committed state during a write and after reopen',
    () async {
      final previous = PathProviderPlatform.instance;
      final previousTemp = sqlite3.tempDirectory;
      PathProviderPlatform.instance = _TestPaths(root);
      addTearDown(() {
        PathProviderPlatform.instance = previous;
        if (sqlite3.tempDirectory != previousTemp) {
          sqlite3.tempDirectory = previousTemp;
        }
      });
      addTearDown(AppDatabase.closeCached);

      final database = AppDatabase();
      const key = 'read_pool_test';
      await _verifyConcurrentReads(
        database,
        read: () => database.appStateDao.get(key),
        write: (value) => database.appStateDao.set(key: key, value: value),
      );
      await database.close();
      expect(await AppDatabase().appStateDao.get(key), 'after');
    },
  );

  test(
    'content readers see committed state during a write and after reopen',
    () async {
      final path = p.join(root.path, 'content.sqlite');
      addTearDown(() => NovelContentDatabase.closeCached(path));
      final database = NovelContentDatabase(path);
      await _verifyConcurrentReads(
        database,
        read: database.novelStateDao.getActiveChatSessionId,
        write: database.novelStateDao.setActiveChatSessionId,
      );
      await database.close();
      final reopened = NovelContentDatabase(path);
      expect(await reopened.novelStateDao.getActiveChatSessionId(), 'after');
    },
  );
}
