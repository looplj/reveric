// 职责: 验证旧剧集剪辑迁移为制作画布节点并保留原时间线和相关数据。
// 关联文件:
//   lib/shared/database/novel_content_database.dart
//   test/shared/database/fixtures/content_v0_11_2_editing.sql
// 遵循的 Rules:
//   .agents/rules/db-migration.md
//   .agents/rules/testing.md

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/database/type_converters.dart';

import '../production/editing/commands_cases.dart' show fixture;

Future<void> _checkScripts(NovelContentDatabase db) async {
  for (final table in ['video_compositions', 'director_models']) {
    final columns = await db.customSelect('PRAGMA table_info($table)').get();
    expect(
      {for (final c in columns) c.read<String>('name'): c.read<int>('pk')},
      {
        'work_id': 1,
        'id': 2,
        'revision': 3,
        'summary': 0,
        'source': 0,
        'diagnostics': 0,
      },
    );
    expect(
      columns
          .singleWhere((c) => c.read<String>('name') == 'revision')
          .read<String>('type'),
      'INTEGER',
    );
  }
}

void main() {
  test('v4 keeps the current editing document and adds script tables', () async {
    final document = fixture();
    final db = NovelContentDatabase.forTest(
      NativeDatabase.memory(
        setup: (sqlite) {
          final schema =
              File(
                'test/shared/database/fixtures/content_v0_11_2_editing.sql',
              ).readAsLinesSync().singleWhere(
                (line) => line.startsWith('CREATE TABLE "video_editings"'),
              );
          sqlite.execute(schema);
          sqlite.execute(
            'INSERT INTO video_editings (id,title,document,revision,created_at,updated_at) VALUES (?,?,?,7,10,20)',
            ['edit', 'Title', const EditingDocumentConverter().toSql(document)],
          );
          sqlite.execute('PRAGMA user_version = 4');
        },
      ),
    );
    addTearDown(db.close);
    expect(
      (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
        'user_version',
      ),
      5,
    );
    await _checkScripts(db);
    final row = await db.select(db.videoEditings).getSingle();
    expect(row.revision, 7);
    expect(row.document.toJson(), document.toJson());
  });
  for (final version in [1, 2, 3]) {
    test(
      'content schema v$version migrates existing episode edits to nodes',
      () async {
        final document = fixture().copyWith(ratio: '9:16');
        final json = const EditingDocumentConverter().toSql(document);
        final db = NovelContentDatabase.forTest(
          NativeDatabase.memory(
            setup: (sqlite) {
              sqlite.execute(
                File(
                  'test/shared/database/fixtures/content_v0_11_2_editing.sql',
                ).readAsStringSync(),
              );
              sqlite.execute(
                File(
                  'test/shared/database/fixtures/canvas_edges_v3.sql',
                ).readAsStringSync(),
              );
              if (version < 3) {
                sqlite.execute('DROP TABLE chapter_highlights');
              }
              if (version < 2) {
                sqlite.execute(
                  'ALTER TABLE production_clips DROP COLUMN generate_audio',
                );
              }
              sqlite.execute('PRAGMA user_version = $version');
              for (final id in ['linked', 'without-canvas', 'unassigned']) {
                sqlite.execute(
                  'INSERT INTO video_editings (id, title, document, revision, created_at, updated_at) '
                  'VALUES (?, ?, ?, 7, 10, 20)',
                  [id, 'Same project title', json],
                );
              }
              sqlite.execute("""
              INSERT INTO canvases (id, name, kind, created_at, updated_at)
                VALUES ('board', 'production-ep1', 'production', 10, 20);
              INSERT INTO canvas_nodes (id, canvas_id, type, x, y, width, height, created_at, updated_at)
                VALUES ('prior', 'board', 'text', 400, 80, 300, 220, 10, 20);
              INSERT INTO canvas_edges
                (id, canvas_id, source_node_id, target_node_id, type, label, created_at, updated_at)
                VALUES ('edge', 'board', 'from', 'to', 'association', 'Original', 10, 20);
              INSERT INTO screenplay_episodes
                (id, screenplay_id, season_id, canvas_id, editing_id, episode_number, title, outline, created_at, updated_at, deleted_at)
              VALUES
                ('ep1', 'script', 'season', 'board', 'linked', 1, 'Episode one', 'Outline', 10, 20, 0),
                ('ep2', 'script', 'season', NULL, 'without-canvas', 2, 'Episode two', '', 10, 20, 0),
                ('ep3', 'script', 'season', NULL, NULL, 3, 'Fresh', '', 10, 20, 0),
                ('ep4', 'script', 'season', NULL, 'missing', 4, 'Broken link', '', 10, 20, 0),
                ('ep5', 'script', 'season', NULL, 'unassigned', 5, 'Deleted', '', 10, 20, 30);
              """);
            },
          ),
        );
        addTearDown(db.close);
        final versionRow = await db
            .customSelect('PRAGMA user_version')
            .getSingle();
        expect(
          versionRow.read<int>('user_version'),
          NovelContentDatabase.currentSchemaVersion,
        );
        await _checkScripts(db);
        final edge = (await db.canvasDao.getEdgeById('edge'))!;
        expect(edge.canvasId, 'board');
        expect(edge.sourceNodeId, 'from');
        expect(edge.targetNodeId, 'to');
        expect(edge.type, 'association');
        expect(edge.label, 'Original');
        expect(edge.createdAt.millisecondsSinceEpoch, 10000);
        expect(edge.updatedAt.millisecondsSinceEpoch, 20000);
        expect(edge.deletedAt, notDeletedSentinel);
        final edgeSchema = await db.customSelect('''
          SELECT type, pk FROM pragma_table_info('canvas_edges')
          WHERE name IN ('id', 'deleted_at') ORDER BY name
        ''').get();
        expect(edgeSchema[0].read<String>('type'), 'INTEGER');
        expect(edgeSchema[1].read<int>('pk'), 1);
        final storedDeletion = await db.customSelect('''
          SELECT typeof(deleted_at) AS type, deleted_at FROM canvas_edges
          WHERE id = 'edge'
        ''').getSingle();
        expect(storedDeletion.read<String>('type'), 'integer');
        expect(storedDeletion.read<int>('deleted_at'), 0);
        final edgeIndexes = await db.customSelect('''
          SELECT name, partial FROM pragma_index_list('canvas_edges')
          WHERE origin <> 'pk'
        ''').get();
        expect(
          {
            for (final row in edgeIndexes)
              row.read<String>('name'): row.read<int>('partial'),
          },
          {
            'canvas_edges_by_canvas_id': 0,
            'canvas_edges_by_source': 0,
            'canvas_edges_by_canvas_id_source_node_id_target_node_id_type_u': 1,
          },
        );
        expect(await db.select(db.canvasEdges).get(), hasLength(1));
        await db.canvasDao.softDeleteEdge(edge.id);
        await db.canvasDao.insertEdge(edge.copyWith(id: 'reconnected'));
        expect(
          (await db.canvasDao.getEdgesByCanvas('board')).single.id,
          'reconnected',
        );
        final columns = await db
            .customSelect('PRAGMA table_info(screenplay_episodes)')
            .get();
        expect(
          columns.map((c) => c.read<String>('name')),
          isNot(contains('editing_id')),
        );
        expect(
          columns
              .singleWhere((c) => c.read<int>('pk') == 1)
              .read<String>('name'),
          'id',
        );
        final indexes = await db
            .customSelect('PRAGMA index_list(screenplay_episodes)')
            .get();
        expect(
          indexes.map((r) => r.read<String>('name')),
          containsAll([
            'screenplay_episodes_by_season_id_episode_number_u',
            'screenplay_episodes_by_screenplay_id_season_id_episode_number',
          ]),
        );
        expect(
          indexes.map((r) => r.read<String>('name')),
          isNot(contains('screenplay_episodes_by_editing_id')),
        );

        final one = (await db.screenplayDao.getEpisode('ep1'))!;
        expect(one.canvasId, 'board');
        expect(one.title, 'Episode one');
        expect(one.outline, 'Outline');
        expect((await db.select(db.screenplayEpisodes).get()), hasLength(5));
        expect((await db.screenplayDao.getEpisode('ep2'))!.canvasId, isNull);
        expect(await db.select(db.canvases).get(), hasLength(1));
        expect((await db.screenplayDao.getEpisode('ep3'))!.canvasId, isNull);
        expect((await db.screenplayDao.getEpisode('ep4'))!.canvasId, isNull);
        final nodes = await db.canvasDao.getNodesByCanvas('board');
        expect(nodes, hasLength(2));
        final node = nodes.singleWhere((n) => n.type == canvasNodeTypeEditing);
        expect(node.editingId, 'linked');
        expect(node.x, greaterThan(700));
        expect(nodes.singleWhere((n) => n.id == 'prior').x, 400);
        final edits = await db.editingDao.list();
        expect(
          edits.map((e) => e.id),
          unorderedEquals(['linked', 'without-canvas', 'unassigned']),
        );
        for (final edit in edits) {
          expect(edit.revision, 7);
          expect(edit.document.toJson(), document.toJson());
        }
      },
    );
  }
}
