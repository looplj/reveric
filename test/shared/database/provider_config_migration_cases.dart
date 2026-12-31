// 职责: 验证已发布的供应商表升级后保留温度，并以空 config 表示默认不发送温度。
// 关联文件:
//   lib/shared/database/app_database.dart
//   lib/shared/database/app_database_migrations.dart
//   lib/shared/models/ai_provider_config.dart

import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/ai_provider_config.dart';

void main() {
  for (var version = 1; version <= 12; version++) {
    test(
      'schema $version preserves providers, outbox rows and agents after upgrading',
      () async {
        final database = AppDatabase.forTest(
          NativeDatabase.memory(
            setup: (sqlite) {
              final fixture = File(
                'test/shared/database/fixtures/app_v0_${version <= 2 ? '4_0' : '7_1'}.sql',
              ).readAsStringSync();
              sqlite.execute(fixture);
              if (version == 2) {
                final v3 = File(
                  'test/shared/database/fixtures/app_v0_7_1.sql',
                ).readAsLinesSync();
                for (final table in [
                  'plugin_registry',
                  'plugin_storage',
                  'plugin_secrets',
                ]) {
                  var sql = v3.singleWhere(
                    (line) => line.startsWith('CREATE TABLE "$table"'),
                  );
                  if (table == 'plugin_storage') {
                    sql = sql.replaceFirst(
                      ', "deleted_at" INTEGER NOT NULL DEFAULT 0',
                      '',
                    );
                  }
                  sqlite.execute(sql);
                }
              }
              if (version >= 4) {
                sqlite.execute(
                  'ALTER TABLE novel_collections ADD COLUMN content_kind TEXT',
                );
              }
              if (version >= 5) {
                sqlite.execute(
                  "ALTER TABLE provider_assets ADD COLUMN kind TEXT NOT NULL DEFAULT 'certification'",
                );
                sqlite.execute(
                  'ALTER TABLE provider_assets ADD COLUMN context_hash TEXT',
                );
                sqlite.execute(
                  'ALTER TABLE provider_assets ADD COLUMN remote_url TEXT',
                );
                sqlite.execute(
                  'ALTER TABLE provider_assets ADD COLUMN expires_at INTEGER',
                );
              }
              if (version >= 6) {
                sqlite.execute(
                  'ALTER TABLE generation_tasks ADD COLUMN image_outputs TEXT',
                );
              }
              if (version >= 7) {
                sqlite.execute(
                  'ALTER TABLE generation_tasks ADD COLUMN provider_state TEXT',
                );
              }
              if (version >= 8) {
                sqlite.execute(
                  'ALTER TABLE ai_providers ADD COLUMN config TEXT',
                );
              }
              if (version >= 9) {
                sqlite.execute(
                  'DROP INDEX IF EXISTS anonymous_outbox_events_by_endpoint_product_code_device_id_next_retry_at_id',
                );
                sqlite.execute(
                  'ALTER TABLE anonymous_outbox_events DROP COLUMN product_code',
                );
                sqlite.execute(
                  'CREATE INDEX IF NOT EXISTS anonymous_outbox_events_by_endpoint_device_id_next_retry_at_id '
                  'ON anonymous_outbox_events (endpoint, device_id, next_retry_at, id)',
                );
              }
              if (version >= 10) {
                sqlite.execute(
                  "ALTER TABLE ai_providers ADD COLUMN asr_models TEXT NOT NULL DEFAULT '[]'",
                );
              }
              if (version >= 11) {
                sqlite.execute('''
                  CREATE TABLE cache_records (
                    namespace TEXT NOT NULL, key TEXT NOT NULL, value TEXT NOT NULL,
                    created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
                    expired_at INTEGER, PRIMARY KEY (namespace, key)
                  )
                ''');
              }
              sqlite.execute('PRAGMA user_version=$version');
              sqlite.execute('''
                INSERT INTO agents
                  (id, scope, slug, name, prompt, category, allowed_tool_names,
                   ignored_skill_names, created_at, updated_at, deleted_at)
                VALUES
                  ('active-agent', 'global', 'proofreader', 'Proofreader', 'Keep this prompt', 'primary',
                   '["Read"]', '["old-skill"]', 10, 20, 0),
                  ('deleted-agent', 'global', 'proofreader', 'Deleted', 'Keep this history', 'primary',
                   '["Write"]', '[]', 11, 30, 30)
              ''');
              sqlite.execute(
                "INSERT INTO ai_providers (id, name, type, temperature, updated_at, deleted_at) "
                "VALUES ('openai', 'OpenAI', 'openai', 0.4, 10, 0), "
                "('deleted', 'Deleted', 'openai', 0.9, 15, 20)",
              );
              if (version >= 12) {
                sqlite.execute(
                  'ALTER TABLE agents DROP COLUMN allowed_tool_names',
                );
              }
              sqlite.execute('''
                UPDATE ai_providers SET type='atlascloud',
                  audio_models='["minimax/music-3.0","bytedance/seed-audio-1.0","minimax/music-2.6"]'
                WHERE id='deleted'
              ''');
              sqlite.execute('''
                UPDATE ai_providers SET type='minimax',
                  audio_models='["speech-2.8-hd","music-3.0"]'
                WHERE id='openai'
              ''');
              sqlite.execute(
                "INSERT INTO anonymous_outbox_events "
                "(id, event_id, channel, priority, endpoint, ${version < 9 ? 'product_code, ' : ''}"
                "device_id, payload_json, occurred_at, created_at, next_retry_at, attempt_count) VALUES "
                "(42, 'queued-event', 'trace', 2, 'trace', ${version < 9 ? "'legacy', " : ''}"
                "'device', '{}', 10, 11, 12, 1)",
              );
            },
          ),
        );
        addTearDown(database.close);

        expect(
          (await database.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          AppDatabase.currentSchemaVersion,
        );
        final props = await database
            .customSelect('PRAGMA table_info(director_props)')
            .get();
        expect(
          props
              .singleWhere((c) => c.read<String>('name') == 'digest')
              .read<int>('pk'),
          1,
        );
        expect(
          props
              .singleWhere((c) => c.read<String>('name') == 'width')
              .read<String>('type'),
          'REAL',
        );
        expect(await database.select(database.directorProps).get(), isEmpty);
        final agentColumns = await database
            .customSelect('PRAGMA table_info(agents)')
            .get();
        expect(
          agentColumns.map((column) => column.read<String>('name')),
          isNot(contains('allowed_tool_names')),
        );
        expect(
          agentColumns
              .singleWhere((column) => column.read<String>('name') == 'id')
              .read<int>('pk'),
          1,
        );
        final agent = (await database.globalAgentDao.getBySlug('proofreader'))!;
        expect(agent.id, 'active-agent');
        expect(agent.prompt, 'Keep this prompt');
        expect(agent.ignoredSkillNames, ['old-skill']);
        expect(agent.updatedAt.millisecondsSinceEpoch, 20000);
        final allAgents = await database.select(database.agents).get();
        expect(allAgents, hasLength(2));
        expect(
          allAgents
              .singleWhere((row) => row.id == 'deleted-agent')
              .deletedAt
              .millisecondsSinceEpoch,
          30000,
        );
        final queued = await database.anonymousOutboxDao.nextReadyBatch(
          now: DateTime.fromMillisecondsSinceEpoch(12000, isUtc: true),
          limit: 100,
        );
        expect(queued.single.id, 42);
        expect(queued.single.eventId, 'queued-event');
        expect(queued.single.nextRetryAt.millisecondsSinceEpoch, 12000);
        expect(queued.single.attemptCount, 1);
        final queueColumns = await database
            .customSelect('PRAGMA table_info(anonymous_outbox_events)')
            .get();
        expect(
          queueColumns.map((column) => column.read<String>('name')),
          database.anonymousOutboxEvents.$columns.map((column) => column.$name),
        );
        final columns = await database
            .customSelect('PRAGMA table_info(ai_providers)')
            .get();
        expect(
          columns
              .singleWhere((row) => row.read<String>('name') == 'id')
              .read<int>('pk'),
          1,
        );
        final column = columns.singleWhere(
          (row) => row.read<String>('name') == 'config',
        );
        expect(column.read<String>('type'), 'TEXT');
        expect(column.read<int>('notnull'), 0);
        final asrColumn = columns.singleWhere(
          (row) => row.read<String>('name') == 'asr_models',
        );
        expect(asrColumn.read<String>('type'), 'TEXT');
        expect(asrColumn.read<int>('notnull'), 1);
        expect(
          (await database.customSelect('PRAGMA index_list(ai_providers)').get())
              .map((row) => row.read<String>('name')),
          contains('sqlite_autoindex_ai_providers_1'),
        );
        expect(
          (await database
                  .customSelect('SELECT count(*) AS n FROM ai_providers')
                  .getSingle())
              .read<int>('n'),
          2,
        );
        expect(await database.aiProviderDao.getById('deleted'), isNull);

        final stored = (await database.aiProviderDao.getById('openai'))!;
        expect(stored.name, 'OpenAI');
        final musicColumn = columns.singleWhere(
          (row) => row.read<String>('name') == 'music_models',
        );
        expect(musicColumn.read<String>('type'), 'TEXT');
        expect(musicColumn.read<int>('notnull'), 1);
        expect(stored.audioModels, ['speech-2.8-hd']);
        expect(stored.musicModels, ['music-3.0']);
        final deleted = (await database.aiProviderDao.getAllIncludingDeleted())
            .singleWhere((p) => p.id == 'deleted');
        expect(deleted.audioModels, ['bytedance/seed-audio-1.0']);
        expect(deleted.musicModels, ['minimax/music-3.0', 'minimax/music-2.6']);
        expect(stored.temperature, 0.4);
        expect(stored.asrModels, isEmpty);
        expect(stored.config, isNull);
        expect(stored.providerConfig.enableTemperature, isFalse);
        expect(stored.updatedAt.millisecondsSinceEpoch, 10000);

        await database.aiProviderDao.upsert(
          stored.copyWith(
            config: const Value(AiProviderConfig(enableTemperature: true)),
            musicModels: const ['music-2.6'],
            asrModels: const ['transcription-test-model'],
          ),
        );
        final enabled = (await database.aiProviderDao.getById('openai'))!;
        expect(enabled.providerConfig.enableTemperature, isTrue);
        expect(enabled.temperature, 0.4);
        expect(enabled.musicModels, ['music-2.6']);
        expect(enabled.asrModels, ['transcription-test-model']);
      },
    );
  }

  test(
    'missing and unknown config values default to not sending temperature',
    () {
      expect(const AiProviderConfig().enableTemperature, isFalse);
      expect(AiProviderConfig.fromJson(null).enableTemperature, isFalse);
      final config = AiProviderConfig.fromJson({
        'futureOption': 'kept',
        'enableTemperature': 'yes',
      });
      expect(config.enableTemperature, isFalse);
      expect(config.toJson(), {'enableTemperature': false});
    },
  );
}
