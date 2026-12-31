// 职责: 验证缓存记录的保存、过期和按命名空间隔离。
// 关联文件:
//   lib/shared/database/daos/cache_record_dao.dart
// 遵循的 Rules:
//   .agents/rules/testing.md

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/database/app_database.dart';

void main() {
  test('v10 application state survives adding the cache table', () async {
    // app_states schema from v0.10.8 (application schema v10).
    final database = AppDatabase.forTest(
      NativeDatabase.memory(
        setup: (db) {
          final providers = File('test/shared/database/fixtures/app_v0_7_1.sql')
              .readAsLinesSync()
              .singleWhere(
                (line) => line.startsWith('CREATE TABLE "ai_providers"'),
              );
          db.execute(providers);
          db.execute('ALTER TABLE ai_providers ADD COLUMN config TEXT');
          db.execute(
            "ALTER TABLE ai_providers ADD COLUMN asr_models TEXT NOT NULL DEFAULT '[]'",
          );
          db.execute("""
          CREATE TABLE app_states (
            key TEXT NOT NULL PRIMARY KEY,
            value TEXT NOT NULL DEFAULT '',
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          );
          INSERT INTO app_states VALUES ('last_opened', 'novel', 123, 456);
          PRAGMA user_version = 10;
        """);
        },
      ),
    );
    addTearDown(database.close);

    expect(await database.appStateDao.get('last_opened'), 'novel');
    expect(
      (await database.customSelect('PRAGMA user_version').getSingle())
          .read<int>('user_version'),
      AppDatabase.currentSchemaVersion,
    );
    final columns = await database
        .customSelect('PRAGMA table_info(cache_records)')
        .get();
    expect(
      columns
          .where((row) => row.read<int>('pk') > 0)
          .map((row) => row.read<String>('name')),
      ['namespace', 'key'],
    );
    final expiry = columns.singleWhere(
      (row) => row.read<String>('name') == 'expired_at',
    );
    expect(expiry.read<String>('type'), 'INTEGER');
    expect(expiry.read<int>('notnull'), 0);
    await database.cacheRecordDao.write('models', 'provider:video', 'catalog');
    expect(
      await database.cacheRecordDao.read('models', 'provider:video'),
      'catalog',
    );
  });

  test('updates expire on time and permanent rows survive reopening', () async {
    final directory = await Directory.systemTemp.createTemp('reveric-cache-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File(p.join(directory.path, 'reveric.sqlite'));
    const key = 'provider:video';
    final now = DateTime.utc(2026, 12, 4);
    final later = now.add(const Duration(minutes: 1));
    final expiry = later.add(const Duration(minutes: 1));
    final writer = AppDatabase.forTest(NativeDatabase(file));
    try {
      await writer.cacheRecordDao.write('models', key, 'previous', now: now);
      await writer.cacheRecordDao.write('other', key, 'keep', now: now);
      await writer.cacheRecordDao.write(
        'models',
        key,
        'latest',
        now: later,
        expiredAt: expiry,
      );
      final row = await (writer.select(
        writer.cacheRecords,
      )..where((record) => record.namespace.equals('models'))).getSingle();
      expect(row.createdAt.isAtSameMomentAs(now), isTrue);
      expect(row.updatedAt.isAtSameMomentAs(later), isTrue);
      expect(
        await writer.cacheRecordDao.read('models', key, now: later),
        'latest',
      );
    } finally {
      await writer.close();
    }

    final reader = AppDatabase.forTest(NativeDatabase(file));
    addTearDown(reader.close);
    expect(
      await reader.cacheRecordDao.read('models', key, now: expiry),
      isNull,
    );
    expect(await reader.cacheRecordDao.read('other', key, now: expiry), 'keep');
  });
}
