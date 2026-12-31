// 职责: 验证制片与导演工具的发现、路径、原子编辑、回合快照和 UI 同步边界。
// 关联文件:
//   lib/shared/services/ai/tools_production.dart
//   lib/shared/services/ai/stagings_run_command_handler.dart
//   lib/shared/services/screenplay/staging.dart
//   lib/shared/services/director/preview.dart
import 'dart:async';
import 'package:reveric/shared/app_config.dart';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:reveric/shared/agent/message.dart';
import 'package:reveric/shared/agent/tool_result.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import 'package:reveric/shared/models/director/pose.dart';
import 'package:reveric/shared/models/director/presets.dart';
import 'package:reveric/shared/models/director/sampling.dart';
import 'package:reveric/shared/services/director/commands.dart';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/services/ai/tools.dart';
import 'package:reveric/shared/services/ai/media/production.dart';
import 'package:reveric/shared/services/ai/tool_operations.dart';
import 'package:reveric/shared/services/director/preview.dart';
import 'package:reveric/shared/services/director/file_output.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/services/director/storage.dart';
import 'package:reveric/shared/services/director/renderer.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/screenplay/staging.dart';
import 'package:reveric/shared/services/screenplay/staging_edit.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/working_overlay.dart';
import '../../../helpers/novel_write_fixture.dart';

class PreviewRenderer implements FrameRenderer {
  PreviewRenderer({this.wait, this.fail = false, this.bytes});
  final Future<void>? wait;
  final bool fail;
  final Uint8List? bytes;
  final frames = <int>[];
  DirectorDocument? captured;
  int? frame;
  String? camera;
  bool disposed = false;
  final started = Completer<void>();
  @override
  Future<Uint8List> capture(
    DirectorDocument document,
    int frame,
    String cameraId,
  ) async {
    captured = document;
    this.frame = frame;
    frames.add(frame);
    camera = cameraId;
    if (!started.isCompleted) {
      started.complete();
    }
    await wait;
    if (fail) {
      throw StateError('capture failed');
    }
    return bytes ?? Uint8List.fromList([1, 2, 3]);
  }

  @override
  void dispose() => disposed = true;
}

void main() {
  late NovelContentDatabase db;
  late AppDatabase app;
  late AiToolManager tools;
  late String episode;
  late String canvasPath;
  var turnId = 'turn';
  late Directory previewDirectory;
  late StagingEditService stagingService;
  late PreviewRenderer Function() createRenderer;
  final renderers = <PreviewRenderer>[];
  Future<DirectorStorage> previewWorkspace(String id) async {
    final directory = DirectorFileOutput.workspaceDirectory(
      id,
      novelId: 'work',
      root: previewDirectory,
    );
    await directory.create(recursive: true);
    return DirectorStorage(directory, previewDirectory);
  }

  setUp(() async {
    turnId = 'turn';
    renderers.clear();
    createRenderer = () => PreviewRenderer();
    previewDirectory = await Directory.systemTemp.createTemp(
      'staging-tool-preview-',
    );
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    app = AppDatabase.forTest(NativeDatabase.memory());
    episode = (await ScreenplayService(db).createInitialStructure()).episodeId;
    canvasPath = 'episodes/$episode/production/canvas';
    stagingService = StagingEditService(db);
    final content = NovelContentService(db);
    final overlay = WorkingOverlayService(
      db,
      content,
      novelWriteService: buildNovelWriteService(app),
      readNovel: app.novelDao.get,
    );
    final operations = ToolOperationManager(
      ownerSessionId: 'session',
      registry: ToolOperationRegistry(),
      gate: () => throw StateError('No permission check expected'),
      onChanged: (_) {},
      onRecord: (_) {},
    );
    addTearDown(operations.dispose);
    tools = AiToolManager(
      content,
      directorPreviews: (target) => LocalDirectorPreviews(
        target,
        root: previewDirectory,
        renderer: () {
          final renderer = createRenderer();
          renderers.add(renderer);
          return renderer;
        },
      ),
      workingOverlayService: overlay,
      contentKind: 'screenplay',
      sessionId: 'session',
      workId: 'work',
      operationHost: ToolOperationHost(operations),
      productionStyleServiceBuilder: () async => ProductionCanvasService(
        StoryboardService(db),
        MediaLibraryService(
          app,
          MediaService(FfmpegRunner()),
          previewDirectory,
        ),
        'work',
      ),
    )..registerAllTools();
  });
  tearDown(() async {
    await db.close();
    await app.close();
    await previewDirectory.delete(recursive: true);
  });
  Future<Map<String, dynamic>> call(
    String tool,
    String path, [
    Map<String, dynamic>? fields,
  ]) => tools.executeTool(
    name: tool,
    input: {'path': path, 'fields': ?fields},
    context: ToolExecutionContext(sourceTurnId: turnId),
  );
  Future<Map<String, dynamic>> director(
    String action,
    Map<String, dynamic> options,
  ) => tools.executeTool(
    name: 'Run',
    input: {'command': 'stagings', 'subcommand': action, 'options': options},
    context: ToolExecutionContext(sourceTurnId: turnId),
  );
  Future<Json> readDocument(String id) async =>
      (await director('read', {'view': 'full', 'staging_id': id}))['document']
          as Json;

  Future<Map<String, dynamic>> applyEdit(
    String stagingId,
    String collection,
    String op,
    Map<String, dynamic> fields,
  ) async {
    final result = await director('apply', {
      'staging_id': stagingId,
      'edits': [
        {'op': op, 'collection': collection, ...fields},
      ],
    });
    if (result['ok'] != true) {
      return result;
    }
    return {...result, 'id': (result['edit_results'] as List).single['id']};
  }

  void ok(Map value) => expect(value['error_code'], isNull, reason: '$value');
  Map<String, dynamic> actor() => {
    'kind': 'actor',
    'name': 'Actor',
    'geometry_key': 'actor.male.v1',
    'position': [0, 0, 0],
    'rotation': [0, 0, 0, 1],
    'scale': [1, 1, 1],
    'pose': ActorPose.standing().toJson(),
    'visible': true,
    'color': '#B7A48B',
  };

  test(
    'text Remove and remove_types clean only their downstream prompt references',
    () async {
      final path = canvasPath;
      final a = await call('Create', '$path/nodes', {
        'type': 'text',
        'content': 'A',
      });
      final b = await call('Create', '$path/nodes', {
        'type': 'text',
        'content': 'B',
      });
      final target = await call('Create', '$path/nodes', {
        'type': 'image',
        'title': 'Kept',
      });
      expect(a['ok'], true, reason: '$a');
      expect(b['ok'], true, reason: '$b');
      expect(target['ok'], true, reason: '$target');
      final clipId = target['ref_id'] as String;
      const aTag = '<ref input_id="a" label="A" />';
      const bTag = '<ref input_id="b" label="B" />';
      // This fixture has no media host; seed inputs before exercising AI deletion.
      final shots = StoryboardService(db);
      await shots.restoreInputs(clipId, [
        {'id': 'a', 'ref_type': 'node', 'ref_id': a['id'], 'role': 'prompt'},
        {'id': 'b', 'ref_type': 'node', 'ref_id': b['id'], 'role': 'prompt'},
      ]);
      await (db.update(
        db.productionClips,
      )..where((t) => t.id.equals(clipId))).write(
        const ProductionClipsCompanion(
          prompt: Value('Start $aTag/$bTag/$aTag end'),
        ),
      );
      final removed = await call('Remove', '$path/nodes/${a['id']}');
      expect(removed['ok'], true, reason: '$removed');
      var clip = (await shots.getShot(clipId))!;
      expect(clip.prompt, 'Start /$bTag/ end');
      expect(clip.inputs.map((input) => input.id), ['b']);
      final batched = await call('Write', path, {
        'remove_types': ['text'],
      });
      expect(batched['ok'], true, reason: '$batched');
      jsonEncode(batched);
      clip = (await shots.getShot(clipId))!;
      expect(clip.prompt, 'Start // end');
      expect(clip.inputs, isEmpty);
      expect(clip.title, 'Kept');
      expect(await db.canvasDao.getNodeById(target['id'] as String), isNotNull);
      expect(await db.canvasDao.getNodeById(b['id'] as String), isNull);
    },
  );

  test(
    'staging summaries bound large collections and full reads preserve data',
    () async {
      final document = DirectorDocument.blank('Set').toJson();
      document['objects'] = [
        for (var i = 0; i < 52; i++)
          {
            ...actor(),
            'name': 'Actor $i',
            'id': '11111111-1111-4111-8111-${i.toString().padLeft(12, '0')}',
          },
      ];
      final created = await director('create', {
        'title': 'Set',
        'document': document,
      });
      ok(created);
      final id = created['id'];
      final summary = await director('read', {'id': id});
      ok(summary);
      expect(
        summary,
        await director('read', {'staging_id': id, 'view': 'summary'}),
      );
      expect(summary['version'], created['version']);
      expect(summary['duration_seconds'], 5);
      expect(summary['collection_counts']['objects'], 52);
      expect(summary['objects'], hasLength(50));
      expect(summary['cameras'].single['id'], created['default_camera_id']);
      expect(summary, isNot(contains('document')));
      expect(summary, isNot(contains('lighting')));
      expect(summary['has_world'], false);
      final whole = await readDocument(id);
      expect(whole['objects'], hasLength(52));
      expect(
        jsonEncode(summary).length,
        lessThan(jsonEncode(whole).length ~/ 2),
      );
      final options = {'id': id, 'collection': 'objects'};
      final page = await director('read-collection', options);
      expect(page['entries'], summary['objects']);
      expect(
        page['entries'].first.keys,
        unorderedEquals(['id', 'kind', 'name']),
      );
      expect(page['total'], 52);
      expect(page['has_more'], true);
      expect(page['next_offset'], 50);
      final rest = await director('read-collection', {
        ...options,
        'view': 'full',
        'offset': page['next_offset'],
        'limit': 201,
      });
      expect(rest['entries'], (whole['objects'] as List).skip(50).toList());
      expect(rest['limit'], 200);
      expect(rest['has_more'], false);
      expect(rest, isNot(contains('next_offset')));
      final detail = await director('read-object', {
        ...options,
        'object_id': rest['entries'].last['id'],
      });
      for (final entry in (whole['objects'].last as Map).entries) {
        expect(detail[entry.key], entry.value);
      }
      expect(detail, isNot(contains('data')));
      expect(detail['staging_id'], id);
      expect(detail['version'], summary['version']);
      final world = await director('read-object', {
        'id': id,
        'collection': 'world',
      });
      expect(world, containsPair('value', isNull));
      expect(world['ok'], true);
      for (final collection in ['light', 'lighting']) {
        final light = await director('read-object', {
          'id': id,
          'collection': collection,
        });
        ok(light);
        expect(light['value'], whole['lighting']);
      }
    },
  );

  test('Codemode can resolve a camera from a staging collection', () async {
    final created = await director('create', {'title': 'Script'});
    Future<Json> nested(String action, {String? objectId}) => tools.executeTool(
      name: 'Run',
      input: {
        'command': 'stagings',
        'subcommand': action,
        'options': {
          'staging_id': created['id'],
          'collection': 'cameras',
          'object_id': ?objectId,
        },
      },
      context: ToolExecutionContext(
        sourceTurnId: turnId,
        parentToolCallId: 'script',
      ),
    );
    final page = await nested('read-collection');
    ok(page);
    final camera = await nested(
      'read-object',
      objectId: page['entries'].single['id'],
    );
    ok(camera);
    expect(camera['id'], created['default_camera_id']);
    expect(camera['position'], hasLength(3));
  });

  test(
    'staging reads reject old options and invalid object or page selectors',
    () async {
      final created = await director('create', {'title': 'Validation'});
      final id = created['id'];
      final camera = created['default_camera_id'];
      final old = await director('read', {
        'staging_id': id,
        'collection': 'cameras',
        'id': camera,
      });
      expect(old['error_code'], 'invalid_argument');
      expect(old['error'], contains('read-object'));
      for (final (action, options) in <(String, Json)>[
        ('read', {'view': 'invalid'}),
        ('read-collection', {'collection': 'world'}),
        ('read-collection', {'collection': 'objects', 'offset': -1}),
        ('read-collection', {'collection': 'objects', 'limit': 0}),
        ('read-collection', {'collection': 'objects', 'view': 'invalid'}),
        ('read-object', {'collection': 'objects'}),
        ('read-object', {'collection': 'world', 'object_id': camera}),
        ('read-object', {'collection': 'light', 'frame': 1}),
        (
          'read-object',
          {'collection': 'cameras', 'object_id': camera, 'frame': 1},
        ),
      ]) {
        final result = await director(action, {'staging_id': id, ...options});
        expect(
          result['error_code'],
          'invalid_argument',
          reason: '$action $options: $result',
        );
      }
      final missing = await director('read-object', {
        'id': id,
        'collection': 'objects',
        'object_id': camera,
      });
      expect(missing['error_code'], 'not_found');
    },
  );

  test(
    'Run stagings rejects impossible coverage and keeps inactive cameras playable',
    () async {
      final original = await director('create', {'title': 'Coverage'});
      ok(original);
      final id = original['id'] as String;
      final originalDoc = await readDocument(id);
      final rejected = await director('apply', {
        'staging_id': id,
        'commands': [
          {
            'op': 'stage_script',
            'cast': [
              {
                'name': 'A',
                'geometry_key': 'actor.male.v1',
                'position': [0, 0, 6500],
              },
              {
                'name': 'B',
                'geometry_key': 'actor.female.v1',
                'position': [0, 0, -6500],
              },
            ],
            'beats': [
              {'actor': 'A', 'line': 'Wait!'},
            ],
          },
        ],
      });
      expect(rejected['error_code'], 'invalid_argument');
      final unchanged = await director('read', {
        'view': 'full',
        'staging_id': id,
      });
      expect(unchanged['version'], original['version']);
      expect(unchanged['document'], originalDoc);
      final saved = await director('apply', {
        'staging_id': id,
        'commands': [
          {
            'op': 'stage_script',
            'cast': [
              {'name': 'A', 'geometry_key': 'actor.male.v1'},
            ],
            'beats': [
              {
                'actor': 'A',
                'action': 'walk',
                'destination': [0, 0, -2.4],
              },
              {'actor': 'A', 'line': 'Arrived.'},
              {
                'actor': 'A',
                'action': 'walk',
                'destination': [0, 0, 3.6],
              },
            ],
          },
        ],
      });
      ok(saved);
      final doc = DirectorDocument.fromJson(
        (await director('read', {
          'view': 'full',
          'staging_id': id,
        }))['document'],
      );
      for (var frame = 0; frame <= doc.durationFrames; frame++) {
        final sample = sampleDocument(doc, frame);
        for (final c in sample.cameras.values) {
          final dx = (c['position'][0] - c['target'][0]) as num;
          final dz = (c['position'][2] - c['target'][2]) as num;
          expect(dx * dx + dz * dz, greaterThan(.1), reason: 'frame $frame');
        }
      }
    },
  );
  test(
    'Run stagings expands presets and edits a specific layout item without replacing its neighbors',
    () async {
      final created = await director('create', {'title': 'Layout'});
      final id = created['id'];
      Future<Json> apply(List<Json> commands) =>
          director('apply', {'staging_id': id, 'commands': commands});
      final loaded = await apply([
        {'op': 'load_location', 'preset': 'ancient_street'},
      ]);
      ok(loaded);
      final world = (await readDocument(id))['world'];
      expect(world, isNot(contains('template')));
      final items = world['items'] as List;
      final first = items.first['id'];
      final edited = await apply([
        {
          'op': 'edit_world_item',
          'id': first,
          'data': {'visible': false},
        },
        {
          'op': 'set_world',
          'world': {'weather': 'overcast'},
        },
      ]);
      ok(edited);
      final editedDoc = await readDocument(id);
      final overview = await director('read', {'staging_id': id});
      expect(overview['has_world'], isTrue);
      expect(overview, isNot(contains('world')));
      final environment = await director('read-object', {
        'staging_id': id,
        'collection': 'world',
      });
      expect(environment['value'], editedDoc['world']);
      expect(editedDoc['world']['items'].first['visible'], false);
      expect(editedDoc['world']['items'].skip(1), items.skip(1));
      final bad = await apply([
        {'op': 'remove_world_item', 'id': first},
        {
          'op': 'layout_row',
          'kind': 'hall',
          'points': [
            [0, 0],
            [1000, 0],
          ],
          'spacing': .05,
        },
      ]);
      expect(bad['error_code'], 'invalid_argument');
      expect(bad['error'], contains('geometry_budget_exceeded'));
      final read = await director('read', {'view': 'full', 'staging_id': id});
      expect(read['document'], editedDoc);
      expect(read['version'], edited['version']);
    },
  );

  test(
    'Run stagings stages a script and rejects partial updates atomically',
    () async {
      final created = await director('create', {'title': 'Script'});
      ok(created);
      final id = created['id'];
      final world = newWorld()..['hour'] = 9;
      final commands = [
        {'op': 'set_world', 'world': world},
        {
          'op': 'stage_script',
          'cast': [
            {'name': 'Z', 'geometry_key': 'actor.female.v1'},
          ],
          'beats': [
            {'actor': 'Z', 'line': 'One moment.'},
          ],
        },
      ];
      final saved = await director('apply', {
        'staging_id': id,
        'commands': commands,
      });
      ok(saved);
      expect(jsonEncode(saved), isNot(contains('One moment.')));
      final script = await readDocument(id);
      final doc = DirectorDocument.fromJson(script);
      expect(doc.world, world);
      expect(doc.captionAt(24), 'Z · One moment.');
      final bad = await director('apply', {
        'staging_id': id,
        'commands': [
          {'op': 'set_world', 'world': null},
          commands.last,
        ],
      });
      expect(bad['error_code'], isNotNull);
      expect(
        (await director('read', {
          'view': 'full',
          'staging_id': id,
        }))['document'],
        script,
      );
      final actor = doc.objects.single['id'];
      final object = await director('read-object', {
        'staging_id': id,
        'collection': 'objects',
        'object_id': actor,
      });
      ok(object);
      expect(object['id'], actor);
      expect(object['staging_id'], id);
      final performed = await director('apply', {
        'id': id,
        'commands': [
          {
            'op': 'perform_actor',
            'target_id': actor,
            'action': 'bow',
            'start_frame': 0,
            'end_frame': 24,
          },
        ],
      });
      ok(performed);
      expect(performed['command_results'][0]['id'], actor);
      expect((await readDocument(id))['tracks'][0]['property'], 'pose');
    },
  );

  test(
    'stagings normalizes plural IDs without advertising the alias',
    () async {
      final created = await director('create', {'title': 'Original'});
      ok(created);
      final id = created['id'];
      expect((await director('read', {'id': id}))['id'], id);
      for (final includeCanonical in [false, true]) {
        final options = <String, dynamic>{
          'stagings_id': id,
          if (includeCanonical) 'staging_id': id,
          'commands': [
            {'op': 'set_title', 'title': 'Updated $includeCanonical'},
          ],
        };
        final originalOptions = jsonEncode(options);
        final updated = await director('apply', options);
        ok(updated);
        expect(updated['title'], 'Updated $includeCanonical');
        expect(jsonEncode(options), originalOptions);
        final read = await director('read', {'stagings_id': id});
        ok(read);
        expect(read['id'], id);
        expect(read['version'], updated['version']);
      }
      final help = await tools.executeTool(
        name: 'Run',
        input: {'command': 'help', 'subcommand': 'stagings'},
      );
      expect(help['content'], contains('导演台'));
      expect(help['content'], isNot(contains('stagings_id')));
    },
  );

  test(
    'stagings rejects conflicting IDs before editing either document',
    () async {
      final first = await director('create', {'title': 'First'});
      final second = await director('create', {'title': 'Second'});
      final originals = {
        for (final row in [first, second])
          row['id']: await readDocument(row['id']),
      };
      final result = await director('apply', {
        'staging_id': first['id'],
        'stagings_id': second['id'],
        'commands': [
          {'op': 'set_title', 'title': 'Must not be saved'},
        ],
      });
      expect(result['error_code'], 'invalid_argument');
      expect(
        result['error'],
        contains('staging_id and stagings_id must match'),
      );
      for (final before in [first, second]) {
        final after = await director('read', {
          'view': 'full',
          'staging_id': before['id'],
        });
        expect(after['document'], originals[before['id']]);
        expect(after['version'], before['version']);
      }
    },
  );

  test(
    'stagings keeps ID validation and reports unsupported options',
    () async {
      for (final value in [null, '', 42]) {
        final result = await director('read', {'stagings_id': value});
        expect(result['error_code'], 'invalid_argument');
        expect(result['error'], contains('staging_id is required'));
      }
      final result = await director('read', {'unexpected': true});
      expect(result['error_code'], 'invalid_argument');
      expect(result['error'], contains('Unknown command options: unexpected.'));
      expect(result['error'], contains('Allowed: staging_id, view.'));
      final list = await director('list', {'stagings_id': 'unused'});
      expect(list['error_code'], 'invalid_argument');
      expect(list['error'], contains('Allowed: none.'));
    },
  );

  test(
    'Run discovers stagings commands while removed roots and commands fail',
    () async {
      final help = await tools.executeTool(
        name: 'Run',
        input: {'command': 'help', 'subcommand': 'stagings'},
      );
      expect(help['content'], contains('导演台'));
      expect(help['content'], isNot(contains('stagings apply:')));
      final oldCommand = await tools.executeTool(
        name: 'Run',
        input: {'command': 'director', 'subcommand': 'list'},
      );
      expect(oldCommand['error_code'], 'invalid_argument');
      for (final path in [
        '/assets',
        '/stagings',
        '/_schema/assets',
        '/_schema/stagings',
      ]) {
        final result = await call('Read', path);
        expect(result['error_code'], isNotNull, reason: '$path: $result');
      }
      final created = await director('create', {'title': 'Independent'});
      ok(created);
      expect(created, isNot(contains('path')));
      expect((await director('list', {}))['entries'], [
        {
          'id': created['id'],
          'title': 'Independent',
          'version': created['version'],
        },
      ]);
      final missing = await director('read', {'staging_id': 'missing'});
      expect(missing['error_code'], 'not_found');
      for (final options in [
        {'staging_id': created['id'], 'id': 'orphan'},
        {'staging_id': created['id'], 'collection': 'objects', 'frame': 0},
        {'staging_id': created['id'], 'collection': 'unknown'},
      ]) {
        expect(
          (await director('read', options))['error_code'],
          'invalid_argument',
        );
      }
      expect(
        (await director('restore', {
          'staging_id': created['id'],
          'version': -1,
        }))['error_code'],
        'invalid_argument',
      );
      final removed = await director('remove', {'staging_id': created['id']});
      ok(removed);
      expect((await director('list', {}))['entries'], isEmpty);
      expect(
        (await director('read', {'staging_id': created['id']}))['error_code'],
        'not_found',
      );
      final retained = await (db.select(
        db.videoStagings,
      )..where((t) => t.id.equals(created['id'] as String))).getSingle();
      expect(retained.deletedAt, isNot(notDeletedSentinel));
    },
  );

  test(
    'director rejects non-screenplay work and referenced document removal',
    () async {
      final node = await call('Create', '$canvasPath/nodes', {
        'type': 'staging',
      });
      ok(node);
      expect(
        (await director('remove', {
          'staging_id': node['ref_id'],
        }))['error_code'],
        'invalid_argument',
      );
      expect(
        await db.screenplayDao.getStaging(node['ref_id'] as String),
        isNotNull,
      );
      final novelTools = AiToolManager(
        NovelContentService(db),
        workingOverlayService: tools.workingOverlayService,
        contentKind: 'novel',
        operationHost: tools.operationHost,
      )..registerAllTools();
      addTearDown(novelTools.dispose);
      final result = await novelTools.executeTool(
        name: 'Run',
        input: {'command': 'stagings', 'subcommand': 'list'},
      );
      expect(result['error_code'], 'unavailable');
    },
  );

  test(
    'model commands are work-scoped, validate inputs and never edit the active scene',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => previewDirectory.path,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await RevericPaths.initialize();
      final page = await director('model-list', {});
      expect(page['entries'], isEmpty, reason: '$page');
      expect(page['total'], 0);
      final invalid = [
        ('model-list', <String, dynamic>{'limit': 0}),
        ('model-read', <String, dynamic>{'model_id': '../outside'}),
        ('model-spec', <String, dynamic>{'topic': '--help'}),
        (
          'model-build',
          <String, dynamic>{
            'name': 'static',
            'source': 'x=load("outside.glb")',
          },
        ),
        (
          'model-build',
          <String, dynamic>{
            'name': 'ball',
            'source': 'x=sphere(1)',
            'expected_revision': 1,
          },
        ),
        (
          'model-build',
          <String, dynamic>{
            'name': 'ball',
            'source': 'x=sphere(1)',
            'output': '../foo',
          },
        ),
      ];
      for (final (action, options) in invalid) {
        final response = await director(action, options);
        expect(
          response['error_code'],
          'invalid_argument',
          reason: jsonEncode(response),
        );
      }
      final noImages = await director('model-build', {
        'name': 'ball',
        'source': 'x=sphere(1)',
        'preview': true,
      });
      expect(
        noImages['error_code'],
        'unsupported',
        reason: jsonEncode(noImages),
      );
      expect((await director('model-list', {}))['entries'], isEmpty);
      expect(await db.select(db.videoStagings).get(), isEmpty);
    },
  );

  test('Bob rejects invalid render requests before starting a job', () async {
    final scene = {
      'name': 'Scene',
      'source': 'ball=sphere(1)',
      'episode_id': episode,
    };
    for (final invalid in <Map<String, dynamic>>[
      {'frames': 2, 'transparent': true},
      {'width': 4097},
      {'fast': 'true'},
      {'source': 'x=load("file.glb")'},
      {'output': 'file.png'},
      {'node_id': 'staging'},
    ]) {
      final response = await director('scene-render', {...scene, ...invalid});
      expect(
        response['error_code'],
        'invalid_argument',
        reason: jsonEncode(response),
      );
    }
    for (final invalid in <Map<String, dynamic>>[
      {'kind': 'video', 'transparent': true},
      {'fast': 1},
      {'transparent': null},
    ]) {
      final response = await director('render', {
        'node_id': 'node',
        ...invalid,
      });
      expect(
        response['error_code'],
        'invalid_argument',
        reason: jsonEncode(response),
      );
    }
    final missingEpisode = await director('scene-render', {
      'name': 'Scene',
      'source': 'ball=sphere(1)',
    });
    expect(missingEpisode['error'], contains('episode_id'));
    expect(await db.select(db.videoStagings).get(), isEmpty);
    expect(await app.select(app.assets).get(), isEmpty);
  });

  test('preview uses explicit work ID without a database file path', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => previewDirectory.path,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await RevericPaths.initialize();
    final renderer = PreviewRenderer();
    final service = StagingEditService(db);
    final staging = await service.create('Explicit owner');
    expect(db.filePath, ':memory:');

    final previews = LocalDirectorPreviews((
      work: localWorkRef('explicit-work'),
      stagingId: staging.id,
    ), renderer: () => renderer);
    await previews.write((await service.freeze(staging.id)).document);

    final file = File(
      p.join(
        previewDirectory.path,
        'file_workspaces',
        'explicit-work',
        'files',
        'director',
        'workspaces',
        staging.id,
        'preview.png',
      ),
    );
    expect(await file.readAsBytes(), [1, 2, 3]);
    expect(renderer.disposed, isTrue);
  });

  test(
    'explicit preview writes PNG for closed staging without modifying document, history, or overlay',
    () async {
      final staging = await director('create', {'title': 'Preview'});
      final id = staging['id'] as String;
      final before = (await db.screenplayDao.getStaging(id))!;
      final result = await tools.executeTool(
        name: 'Run',
        input: {
          'command': 'stagings',
          'subcommand': 'preview',
          'options': {'staging_id': id},
        },
      );
      ok(result);
      expect(result['updated'], isTrue);
      expect(result['id'], id);
      expect(await DirectorPreview(await previewWorkspace(id)).read(), [
        1,
        2,
        3,
      ]);
      expect(renderers.single.frame, 0);
      expect(renderers.single.camera, before.document!['cameras'][0]['id']);
      expect(renderers.single.disposed, isTrue);
      final after = (await db.screenplayDao.getStaging(id))!;
      expect(after.document, before.document);
      expect(after.version, before.version);
      expect(after.updatedAt, before.updatedAt);
      expect(await db.select(db.revisions).get(), isEmpty);
      expect(await db.select(db.workingChanges).get(), isEmpty);
      final invalid = await tools.executeTool(
        name: 'Run',
        input: {
          'command': 'stagings',
          'subcommand': 'preview',
          'options': {'staging_id': id, 'preview': false},
        },
      );
      expect(invalid['error_code'], isNotNull, reason: '$invalid');
      final rootWrite = await tools.executeTool(
        name: 'Run',
        input: {
          'command': 'stagings',
          'subcommand': 'apply',
          'options': {'staging_id': id, 'preview': true},
        },
      );
      expect(rootWrite['error_code'], 'invalid_argument', reason: '$rootWrite');
      expect(renderers, hasLength(1));
    },
  );

  test(
    'explicit preview reads after queued local saves and does not lock edits while rendering',
    () async {
      final row = await stagingService.create('Original');
      final binding = VideoStagingBinding(db.screenplayDao, row.id);
      final session = await binding.load(camera: 'Camera');
      addTearDown(() {
        binding.dispose();
        session.dispose();
      });
      final blockWrites = Completer<void>();
      final blocked = db.screenplayDao.serializeStaging(
        row.id,
        () => blockWrites.future,
      );
      session.history.execute((json) => json['title'] = 'Latest');
      final releaseRender = Completer<void>();
      final renderer = PreviewRenderer(wait: releaseRender.future);
      createRenderer = () => renderer;
      var completed = false;
      final operation = tools
          .executeTool(
            name: 'Run',
            input: {
              'command': 'stagings',
              'subcommand': 'preview',
              'options': {'staging_id': row.id},
            },
          )
          .then((result) {
            completed = true;
            return result;
          });
      blockWrites.complete();
      await blocked;
      await renderer.started.future;
      expect(renderer.captured!.title, 'Latest');
      expect(completed, isFalse);
      await stagingService.save(
        row.id,
        turnId: 'during-preview',
        title: 'Later',
      );
      expect((await stagingService.require(row.id)).title, 'Later');
      releaseRender.complete();
      ok(await operation);
      expect(await DirectorPreview(await previewWorkspace(row.id)).read(), [
        1,
        2,
        3,
      ]);
    },
  );

  test(
    'failed explicit preview reports failure, keeps last image, and disposes renderer',
    () async {
      final row = await stagingService.create('Preview');
      final cache = DirectorPreview(await previewWorkspace(row.id));
      await cache.write(Uint8List.fromList([8]));
      createRenderer = () => PreviewRenderer(fail: true);
      final result = await tools.executeTool(
        name: 'Run',
        input: {
          'command': 'stagings',
          'subcommand': 'preview',
          'options': {'staging_id': row.id},
        },
      );
      expect(result['error_code'], isNotNull);
      expect(result['updated'], isNot(true));
      expect(await cache.read(), [8]);
      expect(renderers.single.disposed, isTrue);
      expect(await db.select(db.revisions).get(), isEmpty);
    },
  );

  test('staging nodes persist unified types and reject old types', () async {
    ok(await call('Create', canvasPath));
    for (final fields in [
      {'type': 'director'},
      {'type': 'staging', 'ref_type': 'screenplay_staging'},
      {'type': 'staging', 'ref_type': 'video_staging'},
    ]) {
      final old = await call('Create', '$canvasPath/nodes', fields);
      expect(old['error_code'], 'invalid_argument');
    }
    expect(await db.select(db.videoStagings).get(), isEmpty);
    final created = await call('Create', '$canvasPath/nodes', {
      'type': 'staging',
      'ref_type': 'staging',
    });
    ok(created);
    expect(created['type'], 'staging');
    expect(created['ref_type'], 'staging');
    final stored = (await db.canvasDao.getNodeById(created['id'] as String))!;
    expect(stored.type, 'staging');
    expect(stored.refType, 'staging');
    expect(stored.stagingId, created['ref_id']);
    ok(await director('read', {'staging_id': stored.stagingId}));
    ok(
      await call('Write', canvasPath, {
        'remove_types': ['staging'],
      }),
    );
    expect(await db.canvasDao.getNodesByCanvas(stored.canvasId), isEmpty);
    ok(await director('read', {'staging_id': stored.stagingId}));
  });

  test('screenplay supports text and independent editing nodes', () async {
    final text = await call('Create', '$canvasPath/nodes', {
      'type': 'text',
      'title': 'Notes',
      'content': 'Shared text',
    });
    ok(text);
    expect(
      (await call('Read', '$canvasPath/nodes/${text['id']}/content'))['value'],
      'Shared text',
    );
    ok(
      await call('Write', '$canvasPath/nodes/${text['id']}', {
        'content': 'Updated',
      }),
    );
    expect(
      (await db.canvasDao.getNodeById(text['id'] as String))!.content,
      'Updated',
    );
    final edited = await tools.executeTool(
      name: 'Edit',
      input: {
        'path': '$canvasPath/nodes/${text['id']}/content',
        'old_text': 'Updated',
        'new_text': 'Edited in screenplay',
      },
    );
    ok(edited);
    jsonEncode(edited);
    expect(edited['match_count'], 1);
    expect(
      (await call('Read', '$canvasPath/nodes/${text['id']}/content'))['value'],
      'Edited in screenplay',
    );
    final editing = await call('Create', '$canvasPath/nodes', {
      'type': 'editing',
      'title': 'Episode cut',
    });
    ok(editing);
    expect(editing['ref_type'], canvasNodeRefTypeEditing);
    final project = await db.editingDao.get(editing['ref_id'] as String);
    expect(project?.title, 'Episode cut');
    expect(project?.document.clips, isEmpty);
    final saved = await call('Read', editing['path'] as String);
    expect(saved['ref_id'], project?.id);
  });

  for (final kind in ['video', 'audio']) {
    test(
      '$kind ignores image subject IDs and keeps episode metadata',
      () async {
        final created = await call('Create', 'clips', {
          'episode_id': episode,
          'kind': kind,
          'title': 'Arrival',
          'location_id': 'unused',
          'character_id': 'unused',
          'item_id': 'unused',
          if (kind == 'video') 'duration_ms': 8000,
        });
        ok(created);
        final clip = await StoryboardService(
          db,
        ).getShot(created['id'] as String);
        expect(clip!.episodeId, episode);
        expect(clip.title, 'Arrival');
        expect(clip.kind, kind);
        expect(clip.durationMs, kind == 'video' ? 8000 : null);
        expect([
          clip.locationId,
          clip.characterId,
          clip.itemId,
        ], everyElement(isNull));
      },
    );
  }

  test('subject image nodes reject renaming without moving', () async {
    final content = NovelContentService(db);
    final subjects = {
      'character_id': await content.createCharacterProfile(name: 'Actor'),
      'location_id': await content.locationsService.createLocation(name: 'Set'),
      'item_id': await content.createItem(type: 'item', title: 'Prop'),
    };
    final shots = StoryboardService(db);
    for (final subject in subjects.entries) {
      final clip = await call('Create', 'clips', {
        'episode_id': episode,
        'kind': 'image',
        'title': 'Reference',
        subject.key: subject.value,
      });
      ok(clip);
      final node = await shots.ensureClipNode(clip['id'] as String);
      final result = await call('Write', '$canvasPath/nodes/${node.id}', {
        'title': 'Changed',
        'x': node.x + 100,
      });
      expect(result['error_code'], 'invalid_argument', reason: '$result');
      final stored = (await db.canvasDao.getNodeById(node.id))!;
      expect((stored.title, stored.x), (node.title, node.x));
      expect((await shots.getShot(node.clipId!))!.title, 'Reference');
    }
  });

  test('image Create still validates the subject', () async {
    final image = await call('Create', 'clips', {
      'episode_id': episode,
      'kind': 'image',
      'location_id': 'missing',
    });
    expect(image['error_code'], 'invalid_argument');
    expect(image['error'], contains('location missing was not found'));
  });

  test(
    'explicit production paths work without discovering hidden resources',
    () async {
      final created = await call('Create', canvasPath);
      ok(created);
      expect(created['updated'], isTrue);
      expect(created['id'], isNotNull);
      final video = await call('Create', '$canvasPath/nodes', {
        'type': 'video',
      });
      ok(video);
      expect(video['created'], isTrue);
      final directorNode = await call('Create', '$canvasPath/nodes', {
        'type': 'staging',
        'title': 'Set',
      });
      ok(directorNode);
      expect(video['ref_type'], canvasNodeRefTypeProductionClip);
      expect(directorNode['ref_type'], canvasNodeRefTypeStaging);
      expect(directorNode.containsKey('staging_id'), isFalse);
      final all = await call('Read', canvasPath);
      ok(all);
      expect(all['nodes'], hasLength(2));
      expect(all['edges'], isEmpty);
      final ideation = await call('Read', 'canvas');
      if (ideationCanvasEnabled) {
        expect(ideation['entries'], isEmpty);
      } else {
        expect(ideation['error'], isNotNull);
      }
      final glob = await tools.executeTool(
        name: 'Glob',
        input: {'pattern': 'episodes/**'},
      );
      ok(glob);
      expect(glob.toString(), isNot(contains('/production')));
      final root = await call('Read', '/works/work');
      ok(root);
      expect(root.toString(), isNot(contains('stagings')));
      final explicit = await director('read', {
        'staging_id': directorNode['ref_id'],
      });
      ok(explicit);
      expect(explicit['output']['width'], 1280);
      final directory = await call('Read', 'episodes/$episode/production');
      ok(directory);
      expect(directory['id'], episode);
      expect(directory['canvas_path'], canvasPath);
      final productionId = await call(
        'Read',
        'episodes/$episode/production/id',
      );
      ok(productionId);
      expect(productionId['value'], episode);
      expect(productionId.containsKey('canvas_path'), isFalse);
    },
  );

  test('layout and removals roll back together on an invalid node', () async {
    final video = await call('Create', '$canvasPath/nodes', {'type': 'video'});
    ok(video);
    final nodeId = video['id'] as String;
    final before = (await db.canvasDao.getNodeById(nodeId))!;
    final invalid = await call('Write', canvasPath, {
      'positions': [
        {'id': nodeId, 'x': 100, 'y': 200},
        {'id': 'missing', 'x': 1, 'y': 2},
      ],
      'remove_types': ['video'],
    });
    expect(invalid['error_code'], isNotNull);
    expect((await db.canvasDao.getNodeById(nodeId))!.x, before.x);
    expect(
      await StoryboardService(db).getShot(video['ref_id'] as String),
      isNotNull,
    );
    final success = await call('Write', canvasPath, {
      'positions': [
        {'id': nodeId, 'x': 100, 'y': 200},
      ],
    });
    ok(success);
    expect(success['updated'], isTrue);
    expect((await db.canvasDao.getNodeById(nodeId))!.x, 100);
    final moved = await call('Write', '$canvasPath/nodes/$nodeId', {
      'x': 120,
      'y': 240,
    });
    ok(moved);
    expect(moved['updated'], isTrue);
    expect((await db.canvasDao.getNodeById(nodeId))!.x, 120);
    ok(
      await call('Write', canvasPath, {
        'remove_types': ['video'],
      }),
    );
    expect(await db.canvasDao.getNodeById(nodeId), isNull);
    expect(
      await StoryboardService(db).getShot(video['ref_id'] as String),
      isNull,
    );
  });

  test('canvas tools keep storyboard groups whole', () async {
    final cells = [
      for (var i = 0; i < 2; i++)
        await call('Create', '$canvasPath/nodes', {'type': 'image'}),
    ];
    cells.forEach(ok);
    final canvasId = (await db.canvasDao.getNodeById(
      cells.first['id'] as String,
    ))!.canvasId;
    final group = await ProductionGroupService(StoryboardService(db))
        .createStoryboard(
          canvasId,
          layout: const StoryboardGroupLayout(cols: 2, rows: 1),
          origin: const Offset(10, 20),
          memberIds: [for (final cell in cells) cell['id'] as String],
        );
    final member = await call('Read', '$canvasPath/nodes/${cells.last['id']}');
    ok(member);
    expect(member['parent_id'], group.id);
    final stuck = await call('Write', '$canvasPath/nodes/${cells.last['id']}', {
      'title': 'Rejected move',
      'x': 999,
    });
    expect(stuck['error_code'], isNotNull);
    expect(stuck.toString(), contains('invalid_config'));
    final unchanged = (await db.canvasDao.getNodeById(member['id'] as String))!;
    expect((unchanged.title, unchanged.x), (member['title'], member['x']));
    expect(
      (await StoryboardService(db).getShot(unchanged.clipId!))!.title,
      member['title'],
    );
    ok(
      await call('Write', '$canvasPath/nodes/${group.id}', {'x': 110, 'y': 20}),
    );
    final moved = await db.canvasDao.getNodeById(cells.first['id'] as String);
    expect((moved!.x, moved.y), (110.0, 20.0));
    ok(await call('Remove', '$canvasPath/nodes/${group.id}'));
    for (final cell in cells) {
      expect(await db.canvasDao.getNodeById(cell['id'] as String), isNull);
      expect(
        await StoryboardService(db).getShot(cell['ref_id'] as String),
        isNull,
      );
    }
    final again = await ProductionGroupService(StoryboardService(db))
        .createStoryboard(
          canvasId,
          layout: const StoryboardGroupLayout(cols: 1, rows: 1),
          origin: Offset.zero,
          memberIds: [
            (await call('Create', '$canvasPath/nodes', {'type': 'image'}))['id']
                as String,
          ],
        );
    ok(
      await call('Write', canvasPath, {
        'remove_types': ['image'],
      }),
    );
    // 按类型删成员只留下空分组。
    expect((await db.canvasDao.getNodesByCanvas(canvasId)).map((n) => n.id), [
      again.id,
    ]);
  });

  test(
    'director elements and keyframes save atomically against latest content',
    () async {
      final staging = await director('create', {'title': 'Scene'});
      ok(staging);
      final base = staging['id'] as String;
      final object = await applyEdit(base, 'objects', 'create', {
        'data': actor(),
      });
      ok(object);
      final id = object['id'];
      ok(
        await applyEdit(base, 'objects', 'write', {
          'id': id,
          'data': {
            'position': [2, 0, 0],
          },
        }),
      );
      final invalid = await director('apply', {
        'staging_id': base,
        'edits': [
          {
            'op': 'write',
            'collection': 'objects',
            'id': id,
            'data': {
              'position': [3, 0, 0],
            },
          },
          {
            'op': 'write',
            'collection': 'cameras',
            'id': 'missing',
            'data': {'name': 'X'},
          },
        ],
      });
      expect(invalid['error_code'], isNotNull);
      final current = await director('read-object', {
        'staging_id': base,
        'collection': 'objects',
        'object_id': id,
      });
      ok(current);
      expect(current['position'], [2, 0, 0]);
      expect((await director('read', {'staging_id': base}))['version'], 3);
      final track = await applyEdit(base, 'tracks', 'create', {
        'data': {
          'target_id': id,
          'property': 'position',
          'keys': [
            {
              'frame': 0,
              'value': [2, 0, 0],
              'easing': 'linear',
            },
            {
              'frame': 120,
              'value': [4, 0, 0],
              'easing': 'linear',
            },
          ],
        },
      });
      ok(track);
      final trackId = track['id'];
      ok(
        await applyEdit(base, 'tracks', 'create', {
          'id': trackId,
          'frame': 60,
          'data': {
            'value': [3, 0, 0],
            'easing': 'smoothstep',
          },
        }),
      );
      expect(
        (await director('read-object', {
          'staging_id': base,
          'collection': 'tracks',
          'object_id': trackId,
        }))['keys'],
        hasLength(3),
      );
      final summary = await director('read', {'id': base});
      expect(summary['tracks'].single, {
        'id': trackId,
        'target_id': id,
        'property': 'position',
        'key_count': 3,
      });
      final keyOptions = {
        'id': base,
        'collection': 'tracks',
        'object_id': trackId,
        'frame': 60,
      };
      final key = await director('read-object', keyOptions);
      expect(key['value'], [3, 0, 0]);
      expect(key['frame'], 60);
      ok(
        await applyEdit(base, 'tracks', 'remove', {'id': trackId, 'frame': 60}),
      );
      expect(
        (await director('read-object', keyOptions))['error_code'],
        'not_found',
      );
      expect(
        (await director('read-object', {
          'staging_id': base,
          'collection': 'tracks',
          'object_id': trackId,
        }))['keys'],
        hasLength(2),
      );
      final badRef = await applyEdit(base, 'tracks', 'create', {
        'data': {
          'target_id': 'missing',
          'property': 'pose',
          'keys': [
            {
              'frame': 24,
              'value': ActorPose.standing().toJson(),
              'easing': 'linear',
            },
          ],
        },
      });
      expect(badRef['error_code'], isNotNull);
      final removedAction = await applyEdit(base, 'action_clips', 'create', {
        'data': {},
      });
      expect(removedAction['error_code'], 'invalid_argument');
      expect((await director('read', {'staging_id': base}))['version'], 6);
      expect(await db.select(db.workingChanges).get(), isEmpty);
    },
  );

  test('staging edits accept nested and repeated resource IDs', () async {
    final created = await director('create', {'title': 'Resource identities'});
    ok(created);
    final base = created['id'] as String;
    const firstId = '11111111-1111-4111-8111-000000000001';
    const secondId = '11111111-1111-4111-8111-000000000002';
    final nestedData = {...actor(), 'id': firstId};
    final result = await director('apply', {
      'staging_id': base,
      'edits': [
        {'op': 'create', 'collection': 'objects', 'data': nestedData},
        {
          'op': 'create',
          'collection': 'objects',
          'id': secondId,
          'data': {...actor(), 'id': secondId},
        },
        {
          'op': 'write',
          'collection': 'objects',
          'data': {'id': firstId, 'name': 'Renamed'},
        },
      ],
    });
    ok(result);
    expect(result['edit_results'].map((r) => r['id']), [
      firstId,
      secondId,
      firstId,
    ]);
    final updated = await readDocument(base);
    expect(updated['objects'][0]['name'], 'Renamed');
    expect(nestedData['id'], firstId);

    final camera = Map<String, dynamic>.from(updated['cameras'][0]);
    final cameraId = camera['id'];
    camera['name'] = 'Updated camera';
    ok(
      await applyEdit(base, 'cameras', 'write', {
        'id': cameraId,
        'data': camera,
      }),
    );
    final read = await director('read-object', {
      'staging_id': base,
      'collection': 'cameras',
      'object_id': cameraId,
    });
    expect(read['id'], cameraId);
    expect(read['name'], 'Updated camera');
    final missing = await applyEdit(base, 'cameras', 'write', {
      'data': {...camera, 'id': '33333333-3333-4333-8333-000000000001'},
    });
    expect(missing['error_code'], 'not_found');
  });

  test(
    'duplicate object IDs identify the failed edit and leave the batch unchanged',
    () async {
      final created = await director('create', {'title': 'Hall'});
      final id = created['id'] as String;
      const occupied = 'b0000000-0000-4000-8000-000000000020';
      final plate = await applyEdit(id, 'objects', 'create', {
        'data': {
          ...actor(),
          'name': '掀翻装甲板2',
          'kind': 'prop',
          'geometry_key': 'prop.cube.v1',
          'pose': 'none',
          'id': occupied,
        },
      });
      ok(plate);
      final before = await readDocument(id);
      for (final collision in [occupied, occupied.toUpperCase()]) {
        final result = await director('apply', {
          'staging_id': id,
          'edits': [
            {'op': 'create', 'collection': 'objects', 'data': actor()},
            {
              'op': 'create',
              'collection': 'objects',
              'data': {...actor(), 'id': collision},
            },
          ],
        });
        expect(result['error_code'], 'invalid_argument');
        final message = result['error'];
        expect(message, contains('edits[1].id: duplicate_id'));
        expect(message, contains(collision));
        expect(message, contains('objects[0]'));
        expect(message, contains('掀翻装甲板2'));
        expect(message, contains('Omit id'));
        final after = await director('read', {
          'view': 'full',
          'staging_id': id,
        });
        expect(after['document'], before);
        expect(after['version'], plate['version']);
      }
      final camera = before['cameras'].single;
      final reusedCameraId = await applyEdit(id, 'objects', 'create', {
        'data': {...actor(), 'id': camera['id']},
      });
      expect(reusedCameraId['error'], contains('edits[0].id: duplicate_id'));
      expect(reusedCameraId['error'], contains('cameras[0]'));
      expect(reusedCameraId['error'], contains(camera['name']));
      expect(await readDocument(id), before);
      final retry = await applyEdit(id, 'objects', 'create', {'data': actor()});
      ok(retry);
      expect(retry['id'], isNot(occupied));
    },
  );

  test(
    'conflicting staging IDs reject the batch without saving earlier edits',
    () async {
      final created = await director('create', {
        'title': 'Conflicting identities',
      });
      ok(created);
      final base = created['id'] as String;
      final original = await readDocument(base);
      final cameraId = created['default_camera_id'];
      for (final op in ['create', 'write', 'remove']) {
        final result = await director('apply', {
          'staging_id': base,
          'edits': [
            {
              'op': 'write',
              'collection': 'cameras',
              'id': cameraId,
              'data': {'name': 'Must not persist'},
            },
            {
              'op': op,
              'collection': 'objects',
              'id': '11111111-1111-4111-8111-000000000001',
              'data': {
                ...actor(),
                'id': '11111111-1111-4111-8111-000000000002',
              },
            },
          ],
        });
        expect(result['error_code'], 'invalid_argument');
        expect(result['error'], contains('id and data.id must match'));
        final current = await stagingService.require(base);
        expect(current.document, original);
        expect(current.version, created['version']);
      }
    },
  );

  test(
    'set_cut keeps the cut identity and validates optional captions atomically',
    () async {
      final created = await director('create', {'title': 'Sequence'});
      final id = created['id'] as String;
      final cut = {
        'op': 'set_cut',
        'frame': 24,
        'camera_id': created['default_camera_id'],
      };
      Future<Json> apply(Json command) => director('apply', {
        'staging_id': id,
        'commands': [command],
      });
      final initial = await apply({...cut, 'caption': '交锋'});
      ok(initial);
      final cutId = initial['command_results'].single['id'];
      final same = await apply(cut);
      ok(same);
      expect(same['version'], initial['version']);
      expect((await readDocument(id))['camera_cuts'].single, {
        'id': cutId,
        'frame': 24,
        'camera_id': cut['camera_id'],
        'caption': '交锋',
      });
      final longCaption = '🎬' * 1100;
      final changed = await apply({...cut, 'caption': longCaption});
      ok(changed);
      expect(changed['command_results'].single['id'], cutId);
      final before = await readDocument(id);
      expect(before['camera_cuts'].single['caption'], longCaption);
      for (final caption in [null, '', ' 字幕', '字幕 ', 42, '$longCaption!']) {
        final failed = await director('apply', {
          'staging_id': id,
          'commands': [
            {'op': 'set_title', 'title': 'Must not persist'},
            {...cut, 'caption': caption},
          ],
        });
        expect(failed['error_code'], 'invalid_argument');
        expect(failed['error'], contains('command.caption: invalid_text'));
      }
      final after = await director('read', {'view': 'full', 'staging_id': id});
      expect(after['document'], before);
      expect(after['version'], changed['version']);
    },
  );

  test(
    'apply preserves omitted collections and write requires a complete replacement',
    () async {
      final created = await director('create', {'title': 'Scene'});
      ok(created);
      final id = created['id'] as String;
      final added = await applyEdit(id, 'objects', 'create', {'data': actor()});
      ok(added);
      final animated = await director('apply', {
        'staging_id': id,
        'commands': [
          {
            'op': 'upsert_path',
            'data': {
              'target_id': added['id'],
              'kind': 'line',
              'start_frame': 0,
              'end_frame': 48,
              'easing': 'linear',
              'orient_to_path': false,
              'geometry': {
                'start': [0, 0, 0],
                'end': [2, 0, 0],
              },
            },
          },
          {
            'op': 'upsert_move',
            'data': {
              'camera_id': created['default_camera_id'],
              'kind': 'dolly_in',
              'start_frame': 0,
              'end_frame': 48,
            },
          },
        ],
      });
      ok(animated);
      final animatedDoc = await readDocument(id);
      final output = {'width': 1280, 'height': 720, 'background': '#112233'};
      final updated = await director('apply', {
        'staging_id': id,
        'commands': [
          {'op': 'set_title', 'title': 'Updated'},
          {'op': 'set_duration', 'duration_frames': 240},
          {'op': 'set_output', 'output': output},
        ],
      });
      ok(updated);
      expect(updated['title'], 'Updated');
      final updatedDoc = await readDocument(id);
      expect(updatedDoc['duration_frames'], 240);
      expect(updatedDoc['output'], output);
      expect(updated['version'], animated['version'] + 1);
      for (final collection in ['objects', 'motion_paths', 'camera_moves']) {
        expect(updatedDoc[collection], animatedDoc[collection]);
      }
      final whole = cloneJson(updatedDoc);
      final wrongApply = await director('apply', {
        'staging_id': id,
        'document': whole,
      });
      expect(wrongApply['error_code'], 'invalid_argument');
      expect(wrongApply['error'], contains('stagings write'));
      final oldTitle = await director('apply', {
        'staging_id': id,
        'title': 'Old',
      });
      expect(oldTitle['error_code'], 'invalid_argument');
      expect(oldTitle['error'], contains('set_title'));
      for (final options in <Json>[
        {'staging_id': id},
        {'staging_id': id, 'document': null},
        {'staging_id': id, 'document': <String, dynamic>{}},
        {
          'staging_id': id,
          'document': cloneJson(whole)..remove('motion_paths'),
        },
        {
          'staging_id': id,
          'document': cloneJson(whole)..remove('camera_moves'),
        },
        {
          'staging_id': id,
          'document': {...whole, 'id': created['id']},
        },
        {'staging_id': id, 'document': whole, 'edits': []},
        {'staging_id': id, 'document': whole, 'commands': []},
        {'staging_id': id, 'document': whole, 'title': 'Other'},
        {'document': whole},
      ]) {
        expect(
          (await director('write', options))['error_code'],
          'invalid_argument',
        );
      }
      final unchanged = await director('read', {
        'view': 'full',
        'staging_id': id,
      });
      expect(unchanged['document'], whole);
      expect(unchanged['version'], updated['version']);
      final replaced = await director('write', {
        'staging_id': id,
        'document': {
          ...whole,
          'title': 'Replacement',
          'motion_paths': [],
          'camera_moves': [],
        },
      });
      ok(replaced);
      expect(replaced['title'], 'Replacement');
      expect(replaced, isNot(contains('document')));
      expect(replaced['document_id'], whole['id']);
      final replacement = await readDocument(id);
      expect(replacement['motion_paths'], isEmpty);
      expect(replacement['camera_moves'], isEmpty);
      expect(replacement['objects'], whole['objects']);
      expect(replaced['version'], updated['version'] + 1);
    },
  );

  test('invalid document settings roll back the whole apply batch', () async {
    final created = await director('create', {'title': 'Original'});
    final id = created['id'] as String;
    final added = await applyEdit(id, 'objects', 'create', {'data': actor()});
    ok(added);
    final keyed = await director('apply', {
      'staging_id': id,
      'commands': [
        {
          'op': 'set_key',
          'target_id': added['id'],
          'property': 'position',
          'frame': 100,
          'value': [2, 0, 0],
        },
      ],
    });
    ok(keyed);
    final keyedDoc = await readDocument(id);
    for (final invalid in <Json>[
      {'op': 'set_duration', 'duration_frames': 48},
      {'op': 'set_duration', 'duration_frames': DirectorDocument.maxFrames + 1},
      {'op': 'set_duration', 'duration_frames': 120.5},
      {'op': 'set_title', 'title': ''},
      {
        'op': 'set_output',
        'output': {'background': '#000000'},
      },
      {'op': 'set_output', 'output': null},
    ]) {
      final result = await director('apply', {
        'staging_id': id,
        'commands': [
          {'op': 'set_title', 'title': 'Must roll back'},
          invalid,
        ],
      });
      expect(result['error_code'], 'invalid_argument');
      final after = await director('read', {'view': 'full', 'staging_id': id});
      expect(after['document'], keyedDoc);
      expect(after['version'], keyed['version']);
    }
    for (final options in <Json>[
      {'staging_id': id},
      {'staging_id': id, 'edits': []},
      {'staging_id': id, 'commands': []},
      {
        'commands': [
          {'op': 'set_title', 'title': 'Missing ID'},
        ],
      },
    ]) {
      expect(
        (await director('apply', options))['error_code'],
        'invalid_argument',
      );
    }
  });

  test(
    'prop base and key scales enforce bounds and visibility uses hold keys',
    () async {
      final created = await director('create', {'title': 'Scale'});
      final id = created['id'] as String;
      final prop = {
        ...actor(),
        'kind': 'prop',
        'geometry_key': 'prop.cube.v1',
        'pose': 'none',
      };
      for (final scale in [0.01, 1e100]) {
        final result = await applyEdit(id, 'objects', 'create', {
          'data': {
            ...prop,
            'scale': [scale, 1, 1],
          },
        });
        expect(result['error_code'], 'invalid_argument');
      }
      expect(
        (await director('read', {'staging_id': id}))['version'],
        created['version'],
      );
      final added = await applyEdit(id, 'objects', 'create', {
        'data': {
          ...prop,
          'scale': [52, 0.6, 44],
        },
      });
      ok(added);
      final propId = added['id'];
      for (final scale in [0.01, 1e100]) {
        final result = await director('apply', {
          'staging_id': id,
          'commands': [
            {
              'op': 'set_key',
              'target_id': propId,
              'property': 'scale',
              'frame': 24,
              'value': [scale, 1, 1],
            },
          ],
        });
        expect(result['error_code'], 'invalid_argument');
      }
      final valid = await director('apply', {
        'staging_id': id,
        'commands': [
          {
            'op': 'set_key',
            'target_id': propId,
            'property': 'scale',
            'frame': 24,
            'value': [104, 1, 0.1],
          },
          {
            'op': 'set_key',
            'target_id': propId,
            'property': 'visible',
            'frame': 0,
            'value': false,
            'easing': 'hold',
          },
          {
            'op': 'set_key',
            'target_id': propId,
            'property': 'visible',
            'frame': 24,
            'value': true,
            'easing': 'hold',
          },
        ],
      });
      ok(valid);
      final document = DirectorDocument.fromJson(await readDocument(id));
      expect(sampleDocument(document, 0).objects.single['visible'], isFalse);
      expect(sampleDocument(document, 24).objects.single['visible'], isTrue);
      expect(sampleDocument(document, 0).objects.single['scale'], [
        52,
        0.6,
        44,
      ]);
      expect(sampleDocument(document, 24).objects.single['scale'], [
        104,
        1,
        0.1,
      ]);
    },
  );

  test(
    'director discovers schema, ID catalogs and selected model-specific details',
    () async {
      final schema = await director('schema', {});
      ok(schema);
      expect(schema['commands']['set_title']['required'], ['title']);
      expect(schema['commands']['set_duration']['required'], [
        'duration_frames',
      ]);
      expect(schema['commands']['set_output']['required'], ['output']);
      expect(schema['commands']['set_cut'], {
        'required': ['frame', 'camera_id'],
        'optional': ['caption'],
      });
      expect(
        schema['command_inputs']['set_cut']['properties']['caption'],
        schema['cut']['properties']['caption'],
      );
      expect(schema['commands']['apply_pose'], {
        'required': ['target_id', 'preset'],
        'optional': ['frame'],
      });
      expect(schema['pose']['required'], hasLength(26));
      expect(schema['pose']['properties']['root_offset_y']['minimum'], -50);
      expect(schema['properties_by_target']['actor'], contains('pose'));
      expect(schema['limits'], {'bytes': DirectorDocument.maxBytes});
      expect(schema['commands']['stage_script']['required'], ['cast', 'beats']);
      expect(
        schema['command_inputs']['perform_actor']['properties']['action']['enum'],
        contains('walk'),
      );
      expect(schema['path']['properties']['kind']['enum'], hasLength(5));
      expect(
        schema['commands']['set_key']['required'],
        containsAll(['target_id', 'property', 'frame', 'value']),
      );
      final presets = await director('presets', {});
      ok(presets);
      final entries = presets['entries'] as List;
      expect(entries.where((item) => item['catalog'] == 'poses'), [
        for (final id in poseIds) {'catalog': 'poses', 'id': id},
      ]);
      final selected = await director('presets', {
        'catalog': 'poses',
        'ids': ['squat'],
      });
      ok(selected);
      expect(selected.containsKey('props'), isFalse);
      expect(selected['entries'], hasLength(1));
      expect(selected['entries'][0]['id'], 'squat');
      final variants = selected['entries'][0]['variants'] as List;
      for (final geometry in actorGeometries) {
        expect(
          variants.singleWhere((v) => v['geometry_key'] == geometry)['pose'],
          posePreset('squat', geometry).toJson(),
        );
      }
      expect(
        entries.where((item) => item['catalog'] == 'moves').map((m) => m['id']),
        moveKinds,
      );
      expect(schema.containsKey('action_clips'), isFalse);
      expect(presets.containsKey('actions'), isFalse);
      expect(presets.containsKey('view'), isFalse);
      expect(presets.containsKey('pose_semantics'), isFalse);
    },
  );

  test(
    'Run finds a scene by its Chinese title and stages the returned ID',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final defaults = await director('presets', {});
      ok(defaults);
      expect(defaults, isNot(contains('locations')));
      final result = await director('presets', {
        'catalog': 'locations',
        'query': '听风客栈·前堂',
      });
      ok(result);
      final hall = jsonDecode(jsonEncode(result))['entries'].single;
      expect(hall['id'], 'inn_hall');
      expect(hall['name'], '听风客栈·前堂');
      expect(hall['description'], contains('掌柜'));
      expect(hall['group_name'], '客栈与戏楼');
      expect(hall['types'], contains('dialogue'));
      expect(hall, isNot(contains('objects')));
      final byCue = await director('presets', {
        'catalog': 'locations',
        'group': hall['group'],
        'query': '大堂 楼梯口 文戏',
      });
      ok(byCue);
      expect(byCue['entries'].single, hall);
      final byId = await director('presets', {
        'catalog': 'locations',
        'ids': ['inn_room', hall['id']],
      });
      ok(byId);
      expect(byId['entries'].first['name'], '听风客栈·上房');
      expect(byId['entries'].last['preserves_environment'], isFalse);
      final created = await director('create', {'title': hall['name']});
      ok(created);
      final staged = await director('apply', {
        'staging_id': created['id'],
        'commands': [
          {'op': 'load_location', 'preset': hall['id']},
        ],
      });
      ok(staged);
      final doc = DirectorDocument.fromJson(await readDocument(created['id']));
      expect(doc.world!['items'], isNotEmpty);
      expect(
        doc.objects.any((o) => o['geometry_key'] == 'prop.counter.v1'),
        isTrue,
      );
    },
  );

  test(
    'Run discovers a plate and mounts it on both sides of the back',
    () async {
      final assets = await director('presets', {
        'catalog': 'assets',
        'group': 'basic',
        'query': '梯形板',
      });
      ok(assets);
      final plate = assets['entries'].single;
      final catalog = await director('presets', {'catalog': 'attachments'});
      ok(catalog);
      final wings = (catalog['entries'] as List)
          .where((item) => (item['id'] as String).endsWith('_wing'))
          .toList();
      expect(
        wings.map((w) => w['id']),
        unorderedEquals(['left_wing', 'right_wing']),
      );
      final created = await director('create', {'title': 'Wings'});
      final id = created['id'] as String;
      final added = await director('apply', {
        'staging_id': id,
        'edits': [
          {'op': 'create', 'collection': 'objects', 'data': actor()},
          for (final wing in wings)
            {
              'op': 'create',
              'collection': 'objects',
              'data': {
                ...actor(),
                'kind': 'prop',
                'name': wing['id'],
                'geometry_key': plate['geometry_key'],
                'scale': [.5, 1.1, 1],
                'pose': 'none',
              },
            },
        ],
      });
      ok(added);
      final ids = added['edit_results'];
      final result = await director('apply', {
        'staging_id': id,
        'commands': [
          for (final (i, wing) in wings.indexed)
            {
              'op': 'attach_prop',
              'actor_id': ids.first['id'],
              'prop_id': ids[i + 1]['id'],
              'preset': wing['id'],
            },
        ],
      });
      ok(result);
      final doc = await readDocument(id);
      for (final (i, wing) in wings.indexed) {
        final link = doc['objects'][i + 1]['attachments'].single;
        expect(link['actor_id'], ids.first['id']);
        expect(link['bone'], wing['bone']);
        expect(link, isNot(contains('preset')));
      }
      final sampled = await director('sample', {
        'staging_id': id,
        'frames': [0],
      });
      ok(sampled);
      final props = (sampled['samples'].single['objects'] as List).skip(1);
      for (final p in props) {
        expect(p['position'][2], lessThan(0));
        expect(
          p['position'][0],
          p['name'] == 'left_wing' ? greaterThan(0) : lessThan(0),
        );
      }
    },
  );

  test('Run searches, stages and adjusts GLBs alongside world items', () async {
    final props = await director('presets', {
      'catalog': 'assets',
      'group': 'heritage',
      'query': '客栈',
      'limit': 1,
    });
    ok(props);
    final inn = jsonDecode(jsonEncode(props))['entries'].single;
    final scenery = await director('presets', {
      'catalog': 'assets',
      'group': 'world',
      'query': '道路',
    });
    ok(scenery);
    final road = scenery['entries'].single;
    final created = await director('create', {'title': 'Street'});
    ok(created);
    final staged = await director('apply', {
      'staging_id': created['id'],
      'edits': [
        {
          'op': 'create',
          'collection': 'objects',
          'data': {
            'kind': 'prop',
            'name': inn['name'],
            'geometry_key': inn['geometry_key'],
            'position': [0, 0, 0],
            'rotation': [0, 0, 0, 1],
            'scale': [1, 1, 1],
            'color': '#FFFFFF',
            'pose': 'none',
            'visible': true,
          },
        },
      ],
      'commands': [
        {
          'op': 'add_world_item',
          'data': {
            'kind': road['kind'],
            'points': [
              [-15, 12],
              [15, 12],
            ],
          },
        },
      ],
    });
    ok(staged);
    expect(
      staged.keys,
      unorderedEquals([
        'ok',
        'id',
        'version',
        'title',
        'edit_results',
        'command_results',
      ]),
    );
    expect(staged['command_results'].single['op'], 'add_world_item');
    final instance = staged['edit_results'].single['id'];
    final updated = await applyEdit(created['id'], 'objects', 'write', {
      'id': instance,
      'data': {
        'position': [2, 0, 0],
        'scale': [.9, 1, 1],
      },
    });
    ok(updated);
    final doc = await readDocument(created['id']);
    expect(doc['objects'].single['geometry_key'], inn['id']);
    expect(doc['objects'].single['position'], [2, 0, 0]);
    expect(doc['objects'].single['scale'], [.9, 1, 1]);
    expect(doc['world']['items'].single['kind'], 'road');
  });

  Future<Directory> localLibrary() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => previewDirectory.path,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await RevericPaths.initialize();
    return Directory(
      p.join(
        previewDirectory.path,
        'file_workspaces/shared/files/director/props',
      ),
    ).create(recursive: true);
  }

  Future<void> registerProp(String digest, String name, List<num> size) async {
    final database = AppDatabase();
    try {
      await database.customStatement(
        'INSERT INTO director_props (digest,name,path,width,height,depth) VALUES (?,?,?,?,?,?)',
        [
          digest,
          name,
          'file_workspaces/shared/files/director/props/$digest.glb',
          ...size,
        ],
      );
    } finally {
      await database.close();
    }
  }

  test(
    'Run queries imported models by name and returns reusable dimensions without paths',
    () async {
      await localLibrary();
      final digest = 'b' * 64;
      await registerProp(digest, '定制道具', [1, 2, .5]);
      final result = await director('presets', {
        'catalog': 'assets',
        'query': '定制道具',
      });
      ok(result);
      expect(jsonEncode(result), isNot(contains(previewDirectory.path)));
      final id = result['entries'].single['id'];
      expect(id, 'prop.local.$digest.v1');
      final detail = await director('presets', {
        'catalog': 'assets',
        'ids': [id],
      });
      ok(detail);
      final item = detail['entries'].single;
      expect(item['group'], 'local');
      expect(item['geometry_key'], id);
      expect(item['local_size_m'], [1, 2, .5]);
    },
  );

  test(
    'Run validates changed local references before saving and permits repairs',
    () async {
      final dir = await localLibrary();
      final bytes = await File(
        'assets/director/models/props/cube.glb',
      ).readAsBytes();
      final digest = sha256.convert(bytes).toString();
      final file = File(p.join(dir.path, '$digest.glb'));
      final model = <String, dynamic>{
        'kind': 'prop',
        'name': 'Local cube',
        'geometry_key': 'prop.local.$digest.v1',
        'local_size_m': [1, 1, 1],
        'position': [0, 0, 0],
        'rotation': [0, 0, 0, 1],
        'scale': [1, 1, 1],
        'color': '#FFFFFF',
        'pose': 'none',
        'visible': true,
      };
      final doc = DirectorDocument.blank('Imported').toJson();
      doc['objects'] = [
        {...model, 'id': '40000000-0000-4000-8000-000000000001'},
      ];
      void rejected(Json result, {bool sizeMismatch = false}) {
        expect(result['error_code'], 'invalid_argument', reason: '$result');
        expect(
          result['error'],
          contains(
            sizeMismatch
                ? 'local_prop_size_mismatch'
                : 'local_prop_unavailable',
          ),
        );
        expect(jsonEncode(result), isNot(contains(dir.path)));
      }

      rejected(await director('create', {'document': doc}));
      await registerProp(digest, 'Cube', [1, 1, 1]);
      rejected(await director('create', {'document': doc}));
      expect((await director('list', {}))['entries'], isEmpty);
      await file.writeAsBytes(bytes);
      final saved = await director('create', {'document': doc});
      ok(saved);
      final id = saved['id'] as String;
      expect(saved, isNot(contains('document')));
      final savedDoc = await readDocument(id);
      final instance = savedDoc['objects'].single['id'];
      final missing = await applyEdit(id, 'objects', 'write', {
        'id': instance,
        'data': {
          'model_lights': {
            'geometry_key': model['geometry_key'],
            'overrides': [
              {'index': 0, 'intensity': 1},
            ],
          },
        },
      });
      expect(missing['error_code'], 'invalid_argument');
      expect(missing['error'], contains('model_light_missing'));
      final tampered = cloneJson(savedDoc);
      tampered['objects'].single['local_size_m'] = [1, 2, 1];
      rejected(
        await director('write', {'staging_id': id, 'document': tampered}),
        sizeMismatch: true,
      );
      rejected(
        await applyEdit(id, 'objects', 'write', {
          'id': instance,
          'data': {'geometry_key': 'prop.local.${'a' * 64}.v1'},
        }),
      );
      rejected(
        await director('apply', {
          'staging_id': id,
          'edits': [
            for (final size in [
              [1, 1, 1],
              [1, 2, 1],
            ])
              {
                'op': 'create',
                'collection': 'objects',
                'data': {...model, 'local_size_m': size},
              },
          ],
        }),
        sizeMismatch: true,
      );
      final unchanged = await director('read', {
        'view': 'full',
        'staging_id': id,
      });
      expect(unchanged['version'], saved['version']);
      expect(unchanged['document'], savedDoc);
      expect(
        await (db.select(
          db.revisions,
        )..where((t) => t.entityId.equals(id))).get(),
        isEmpty,
      );

      // 旧文档中的模型文件失效后，允许调整无关内容与移除，禁止复制坏引用。
      await file.writeAsString('changed');
      rejected(await applyEdit(id, 'objects', 'create', {'data': model}));
      rejected(await director('duplicate', {'staging_id': id}));
      final renamed = await director('apply', {
        'staging_id': id,
        'commands': [
          {'op': 'set_title', 'title': 'Repair'},
        ],
      });
      ok(renamed);
      expect(renamed['title'], 'Repair');
      final repaired = await applyEdit(id, 'objects', 'remove', {
        'id': instance,
      });
      ok(repaired);
      expect((await readDocument(id))['objects'], isEmpty);
    },
  );

  test(
    'preset options reject invalid filters and partial ID matches',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      for (final options in <Json>[
        {'catalog': 'unknown'},
        {'catalog': null},
        {'catalog': 'poses', 'query': 'sit'},
        {'catalog': 'assets', 'group': 'world', 'offset': -2},
        {'catalog': 'assets', 'group': 'world', 'limit': 51},
        {'catalog': 'locations', 'query': ''},
        {'catalog': 'locations', 'group': 'unknown'},
        {'catalog': 'locations', 'limit': 0},
        {'catalog': 'locations', 'offset': -1},
        {
          'catalog': 'locations',
          'ids': ['inn_hall', 'not_a_set'],
        },
        {
          'catalog': 'locations',
          'ids': ['inn_hall'],
          'query': '客栈',
        },
        {
          'ids': ['sit'],
        },
        {'catalog': 'poses', 'ids': []},
        {'catalog': 'poses', 'ids': 'sit'},
        {
          'catalog': 'poses',
          'ids': ['sit', 'unknown'],
        },
        {
          'catalog': 'poses',
          'ids': ['sit'],
          'geometry_key': 'actor.male.v1',
        },
      ]) {
        final result = await director('presets', options);
        expect(result['ok'], isFalse, reason: '$options: $result');
        expect(result['error_code'], 'invalid_argument');
        expect(result.containsKey('poses'), isFalse);
      }
      final filtered = await director('presets', {'catalog': 'cameras'});
      ok(filtered);
      expect(filtered['entries'], [
        for (final id in cameraPresets) {'id': id},
      ]);
      expect(filtered.containsKey('props'), isFalse);
    },
  );

  test(
    'apply_pose resolves models and rolls back invalid command batches',
    () async {
      final created = await director('create', {});
      ok(created);
      final stagingId = created['id'] as String;
      final actors = <String>[];
      for (final geometry in actorGeometries) {
        final added = await applyEdit(stagingId, 'objects', 'create', {
          'data': {
            ...actor(),
            'geometry_key': geometry,
            'scale': [2, 2, 2],
          },
        });
        ok(added);
        actors.add(added['id']);
      }
      final prop = await applyEdit(stagingId, 'objects', 'create', {
        'data': {
          ...actor(),
          'kind': 'prop',
          'geometry_key': 'prop.chair.v1',
          'pose': 'none',
        },
      });
      ok(prop);
      final base = await director('apply', {
        'staging_id': stagingId,
        'commands': [
          for (final id in actors)
            {'op': 'apply_pose', 'target_id': id, 'preset': 'sit'},
        ],
      });
      ok(base);
      expect((base['command_results'] as List).map((r) => r['id']), actors);
      final keyed = await director('apply', {
        'staging_id': stagingId,
        'commands': [
          for (final id in actors)
            {
              'op': 'apply_pose',
              'target_id': id,
              'preset': 'kneel',
              'frame': 24,
            },
        ],
      });
      ok(keyed);
      final document = DirectorDocument.fromJson(await readDocument(stagingId));
      for (final frame in [0, 24]) {
        final sampled = sampleDocument(document, frame);
        for (final id in actors) {
          final person = sampled.objects.singleWhere((o) => o['id'] == id);
          expect(
            person['pose'],
            posePreset(
              frame == 0 ? 'sit' : 'kneel',
              person['geometry_key'],
            ).toJson(),
          );
          expect(person['scale'], [2, 2, 2]);
        }
      }
      final before = await stagingService.require(stagingId);
      final valid = <String, dynamic>{
        'op': 'apply_pose',
        'target_id': actors.first,
        'preset': 'squat',
        'frame': 12,
      };
      for (final bad in <Json>[
        {...valid, 'target_id': 'missing'},
        {...valid, 'target_id': prop['id']},
        {...valid, 'preset': 'unknown'},
        {...valid, 'frame': -1},
        {...valid, 'frame': document.durationFrames + 1},
        {...valid, 'frame': 1.5},
        {...valid, 'frame': null},
        {'op': 'apply_pose', 'target_id': actors.first, 'preset': 'sit'},
      ]) {
        turnId = 'invalid-pose';
        final failed = await director('apply', {
          'staging_id': stagingId,
          'commands': [valid, bad],
        });
        expect(failed['ok'], isFalse, reason: '$bad: $failed');
        expect(failed['error_code'], 'invalid_argument');
        final after = await stagingService.require(stagingId);
        expect(after.document, before.document);
        expect(after.version, before.version);
      }
    },
  );

  test(
    'director shared commands upsert keys and commit one atomic editor update',
    () async {
      final created = await director('create', {'title': 'Commands'});
      final stagingId = created['id'] as String;
      final object = await applyEdit(stagingId, 'objects', 'create', {
        'data': actor(),
      });
      final actorId = object['id'];
      final before = await stagingService.require(stagingId);
      final binding = VideoStagingBinding(db.screenplayDao, stagingId);
      final session = await binding.load(camera: 'A');
      addTearDown(() {
        binding.dispose();
        session.dispose();
      });
      final ui = CommandHistory(DirectorDocument.fromJson(before.document!));
      addTearDown(ui.dispose);
      final pose = posePreset('squat', 'actor.male.v1').toJson();
      ui.upsertKey(actorId, 'pose', 24, pose, easing: 'hold');
      final result = await director('apply', {
        'staging_id': stagingId,
        'commands': [
          {
            'op': 'set_key',
            'target_id': actorId,
            'property': 'pose',
            'frame': 24,
            'value': pose,
            'easing': 'hold',
          },
          {
            'op': 'set_key',
            'target_id': actorId,
            'property': 'pose',
            'frame': 24,
            'value': pose,
          },
          {
            'op': 'set_cut',
            'frame': 48,
            'camera_id': before.document!['default_camera_id'],
          },
        ],
      });
      ok(result);
      expect(result['version'], before.version + 1);
      expect(
        result['command_results'][0]['id'],
        result['command_results'][1]['id'],
      );
      final saved = DirectorDocument.fromJson(await readDocument(stagingId));
      expect(saved.tracks.single['keys'], ui.document.tracks.single['keys']);
      expect(sampleDocument(saved, 24).objects.single['pose'], pose);
      expect(session.history.document.businessContent, saved.businessContent);
      final failed = await director('apply', {
        'staging_id': stagingId,
        'commands': [
          {
            'op': 'set_key',
            'target_id': actorId,
            'property': 'pose',
            'frame': 48,
            'value': pose,
          },
          {
            'op': 'set_camera_mode',
            'camera_id': 'missing',
            'mode': 'free',
            'frame': 0,
          },
        ],
      });
      expect(failed['error_code'], 'invalid_argument');
      expect(
        (await stagingService.require(stagingId)).document,
        saved.toJson(),
      );
      expect(session.history.document.businessContent, saved.businessContent);
      ok(
        await director('apply', {
          'staging_id': stagingId,
          'commands': [
            {
              'op': 'remove_key',
              'target_id': actorId,
              'property': 'pose',
              'frame': 24,
            },
          ],
        }),
      );
      expect(
        (await stagingService.require(stagingId)).document!['tracks'],
        isEmpty,
      );
    },
  );

  test(
    'director contact checks use the saved version without writing',
    () async {
      final created = await director('create', {'title': 'Contact'});
      final id = created['id'] as String;
      final object = await applyEdit(id, 'objects', 'create', {
        'data': actor(),
      });
      final before = await stagingService.require(id);
      final check = {
        'frame': 0,
        'from': {'actor_id': object['id'], 'bone': 'rightHand'},
        'to': {'actor_id': object['id'], 'bone': 'leftHand'},
      };
      final result = await director('inspect', {
        'staging_id': id,
        'checks': [check],
      });
      ok(result);
      expect(result['version'], before.version);
      expect(result['checks'].single['gap_m'], greaterThan(0));
      expect(result['checks'].single['from_visible'], isTrue);
      expect(jsonEncode(result), contains('bone_point'));
      final invalid = await director('inspect', {
        'staging_id': id,
        'checks': [
          {...check, 'after': 13},
        ],
      });
      expect(invalid['error_code'], 'invalid_argument');
      expect(invalid['error'], contains('checks[0].after'));
      final after = await stagingService.require(id);
      expect(after.document, before.document);
      expect(after.version, before.version);
    },
  );

  test('director samples bounded frames without writes', () async {
    final created = await director('create', {'title': 'Audit'});
    final stagingId = created['id'] as String;
    final camera = (await readDocument(stagingId))['cameras'][0];
    final second = DirectorDocument.newCamera('Side', [4, 2, 0], [0, 1, 0], 35);
    ok(
      await director('apply', {
        'staging_id': stagingId,
        'edits': [
          {'op': 'create', 'collection': 'cameras', 'data': second},
          // 用原始轨道模拟已有的异常帧，set_key 会在编辑时拒绝相机与目标重合。
          {
            'op': 'create',
            'collection': 'tracks',
            'data': {
              'target_id': camera['id'],
              'property': 'camera_target',
              'keys': [
                {
                  'frame': 120,
                  'value': {'type': 'point', 'position': camera['position']},
                  'easing': 'linear',
                },
              ],
            },
          },
        ],
        'commands': [
          {'op': 'set_cut', 'frame': 60, 'camera_id': second['id']},
        ],
      }),
    );
    final before = await stagingService.require(stagingId);
    final frames = [0, 60, 119, for (var i = 1; i <= 12; i++) i, 120];
    final sampled = await director('sample', {
      'staging_id': stagingId,
      'frames': frames,
    });
    ok(sampled);
    final samples = jsonDecode(jsonEncode(sampled))['samples'] as List;
    expect([for (final sample in samples) sample['frame']], frames);
    final cameraIds = [camera['id'], second['id']];
    for (final sample in samples.take(15)) {
      expect(sample['diagnostics'], isEmpty);
      final cameras = sample['cameras'] as List;
      expect([for (final c in cameras) c['id']], cameraIds);
      final active = sample['frame'] < 60 ? 0 : 1;
      expect(sample['effective_camera_id'], cameraIds[active]);
      expect(sample['effective_camera'], cameras[active]);
    }
    expect(samples.last['diagnostics'], isNotEmpty);
    for (final frames in [
      [],
      List.filled(17, 0),
      [0.5],
      [-1],
      [121],
    ]) {
      expect(
        (await director('sample', {
          'staging_id': stagingId,
          'frames': frames,
        }))['error_code'],
        'invalid_argument',
      );
    }
    expect((await stagingService.require(stagingId)).document, before.document);
    expect((await stagingService.require(stagingId)).version, before.version);
  });

  test(
    'director frames returns a labeled contact sheet as model image content',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final root = await Directory.systemTemp.createTemp('staging-frames-');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(channel, (_) async => root.path);
      await RevericPaths.initialize();
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await root.delete(recursive: true);
      });
      createRenderer = () => PreviewRenderer(
        bytes: img.encodePng(img.Image(width: 64, height: 36)),
      );
      final created = await director('create', {'title': 'Frames'});
      final stagingId = created['id'] as String;
      final camera = (await readDocument(stagingId))['cameras'][0];
      final before = await stagingService.require(stagingId);
      final result = await director('frames', {
        'staging_id': stagingId,
        'frames': [0, 60, 120],
      });
      ok(result);
      expect([for (final c in result['cells']) c['frame']], [0, 60, 120]);
      expect(result['cells'][0]['camera_id'], camera['id']);
      expect(result['cells'][0]['camera_name'], camera['name']);
      expect(result['cells'][0]['label'], 'F0 C1');
      expect(renderers.single.frames, [0, 60, 120]);
      expect(renderers.single.disposed, isTrue);
      final image = (result as StructuredToolResult).content
          .whereType<ImageBlock>()
          .single;
      expect(image.mimeType, 'image/jpeg');
      final sheet = img.decodeJpg(base64Decode(image.data))!;
      expect([sheet.width, sheet.height], [result['width'], result['height']]);
      expect(result['file_path'], startsWith('sessions/'));
      expect(
        File(p.join(root.path, result['snapshot_path'] as String)).existsSync(),
        isTrue,
      );
      final fixed = await director('frames', {
        'staging_id': stagingId,
        'frames': [30],
        'camera_mode': 'fixed',
        'camera_id': camera['id'],
      });
      ok(fixed);
      expect(fixed['cells'].single['camera_id'], camera['id']);
      for (final options in [
        {'frames': []},
        {'frames': List.filled(17, 0)},
        {
          'frames': [121],
        },
        {
          'frames': [0],
          'camera_mode': 'fixed',
        },
        {
          'frames': [0],
          'camera_id': camera['id'],
        },
      ]) {
        expect(
          (await director('frames', {
            'staging_id': stagingId,
            ...options,
          }))['error_code'],
          'invalid_argument',
        );
      }
      final missing = await director('frames', {
        'frames': [0],
      });
      expect(missing['error_code'], 'invalid_argument');
      expect(missing['error'], contains('staging_id is required'));
      final unknown = await director('frames', {
        'staging_id': 'staging_missing',
        'frames': [0],
      });
      expect(unknown['error_code'], 'not_found');
      expect(unknown['error'], contains('Run stagings list'));
      final unknownAction = await director('not-a-staging-action', {});
      expect(unknownAction['content'], contains('unknown stagings command'));
      expect(unknownAction['content'], contains('导演台'));
      expect(unknownAction['content'], isNot(contains('画布作品工具')));
      expect((await stagingService.require(stagingId)).version, before.version);
    },
  );

  test(
    'open editor accepts AI edits with pending input and gesture preview',
    () async {
      final service = StagingEditService(db);
      final row = await service.create('Original');
      final binding = VideoStagingBinding(db.screenplayDao, row.id);
      final session = await binding.load(camera: 'A');
      addTearDown(() {
        binding.dispose();
        session.dispose();
      });
      session.hasPendingInput = true;
      session.history.previewEdit((j) => j['title'] = 'Preview');
      ok(
        await director('apply', {
          'staging_id': row.id,
          'commands': [
            {'op': 'set_title', 'title': 'Remote'},
          ],
        }),
      );
      expect(session.history.document.title, 'Remote');
      expect(session.history.preview, isNull);
      expect(session.history.dirty, isFalse);
      expect((await service.require(row.id)).title, 'Remote');
    },
  );
  test(
    'unbound actors accept null catalog IDs and reject invalid bindings',
    () async {
      final schema = await director('schema', {});
      expect(schema['object']['properties']['catalog_id']['type'], [
        'string',
        'null',
      ]);
      final created = await director('create', {'title': 'Unbound actors'});
      ok(created);
      final base = created['id'] as String;
      for (var i = 0; i < 2; i++) {
        ok(
          await applyEdit(base, 'objects', 'create', {
            'data': {...actor(), 'catalog_id': null},
          }),
        );
      }
      final saved = await stagingService.require(base);
      final document = DirectorDocument.parse(jsonEncode(saved.document));
      expect(document.objects, hasLength(2));
      expect(document.objects.every((o) => o['catalog_id'] == null), isTrue);
      final actorId = document.objects.first['id'];
      ok(
        await applyEdit(base, 'objects', 'write', {
          'id': actorId,
          'data': {'name': 'Renamed', 'catalog_id': null},
        }),
      );
      final beforeInvalid = await stagingService.require(base);
      for (final invalidId in ['', 42, 'missing']) {
        final result = await applyEdit(base, 'objects', 'write', {
          'id': actorId,
          'data': {'catalog_id': invalidId},
        });
        expect(result['error_code'], 'invalid_argument');
        expect(
          (await stagingService.require(base)).document,
          beforeInvalid.document,
        );
      }
    },
  );
  test(
    'camera and pose editing, whole replacement and revision restore preserve consistency',
    () async {
      final created = await director('create', {'title': 'Set'});
      ok(created);
      final base = created['id'] as String;
      final actorResult = await applyEdit(base, 'objects', 'create', {
        'data': actor(),
      });
      ok(actorResult);
      final actorId = actorResult['id'];
      final first = (await readDocument(base))['cameras'][0] as Map;
      final cameraData = Map<String, dynamic>.from(first)..remove('id');
      cameraData['name'] = 'B';
      final camera = await applyEdit(base, 'cameras', 'create', {
        'data': cameraData,
      });
      ok(camera);
      final action = await applyEdit(base, 'tracks', 'create', {
        'data': {
          'target_id': actorId,
          'property': 'pose',
          'keys': [
            {
              'frame': 24,
              'value': ActorPose.standing().toJson(),
              'easing': 'linear',
            },
          ],
        },
      });
      ok(action);
      final move = await applyEdit(base, 'camera_moves', 'create', {
        'data': {
          'camera_id': camera['id'],
          'kind': 'dolly_in',
          'start_frame': 0,
          'end_frame': 24,
        },
      });
      ok(move);
      final edited = await applyEdit(base, 'tracks', 'write', {
        'id': action['id'],
        'data': {
          'keys': [
            {
              'frame': 48,
              'value': ActorPose.standing().withValues({
                'head_yaw': 45,
              }).toJson(),
              'easing': 'linear',
            },
          ],
        },
      });
      ok(edited);
      final malformed = await director('apply', {
        'staging_id': base,
        'edits': [
          {'op': 'write', 'collection': 'objects', 'id': actorId, 'data': 42},
        ],
      });
      expect(malformed['error_code'], 'invalid_argument');
      final badActor = await applyEdit(base, 'objects', 'create', {
        'data': {...actor(), 'catalog_id': 'missing'},
      });
      expect(badActor['error_code'], 'invalid_argument');
      turnId = 'second-turn';
      ok(await applyEdit(base, 'objects', 'remove', {'id': actorId}));
      final removedDocument = (await director('read', {
        'view': 'full',
        'staging_id': base,
      }))['document'];
      expect(removedDocument['objects'], isEmpty);
      expect(removedDocument['tracks'], isEmpty);
      expect(
        (await director('read-collection', {
          'staging_id': base,
          'collection': 'tracks',
        }))['entries'],
        isEmpty,
      );
      final whole = Map<String, dynamic>.from(
        (await director('read', {
              'view': 'full',
              'staging_id': base,
            }))['document']
            as Map,
      )..['title'] = 'Whole';
      ok(await director('write', {'staging_id': base, 'document': whole}));
      final receipt = await director('restore', {
        'staging_id': base,
        'version': 6,
      });
      ok(receipt);
      expect(receipt, isNot(contains('document')));
      expect(receipt['version'], 9);
      final restored = await director('read', {
        'staging_id': base,
        'view': 'full',
      });
      ok(restored);
      expect(restored['title'], 'Set');
      expect(restored['version'], 9);
      expect(
        (await director('read-collection', {
          'staging_id': base,
          'collection': 'objects',
        }))['entries'],
        hasLength(1),
      );
      expect(
        DirectorDocument.fromJson(
          restored['document'] as Map<String, dynamic>,
        ).activeCameras,
        hasLength(2),
      );
    },
  );
  test(
    'batch remove rolls back an earlier deletion when a later reference is invalid',
    () async {
      final video = await call('Create', '$canvasPath/nodes', {
        'type': 'video',
      });
      ok(video);
      final id = video['id'] as String;
      final node = (await db.canvasDao.getNodeById(id))!;
      await db
          .into(db.canvasNodes)
          .insert(
            CanvasNodesCompanion.insert(
              id: 'broken',
              canvasId: node.canvasId,
              type: const Value(canvasNodeTypeVideo),
              refType: const Value(canvasNodeRefTypeProductionClip),
              refId: const Value('missing'),
              sortOrder: const Value(100),
            ),
          );
      final result = await call('Write', canvasPath, {
        'remove_types': ['video'],
      });
      expect(result['error_code'], isNotNull);
      expect(await db.canvasDao.getNodeById(id), isNotNull);
      expect(
        await StoryboardService(db).getShot(video['ref_id'] as String),
        isNotNull,
      );
    },
  );
  test(
    'staging edits keep the last preview until an explicit image update',
    () async {
      final created = await director('create', {'title': 'Preview'});
      ok(created);
      final id = created['id'] as String;
      final row = (await db.screenplayDao.getStaging(id))!;
      expect(VideoStagingBinding.openFor(db.screenplayDao, id), isNull);
      final directory = await Directory.systemTemp.createTemp(
        'director-preview-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final preview = DirectorPreview(DirectorStorage(directory, directory));
      final originalBytes = Uint8List.fromList([1, 2, 3]);
      await preview.image.writeAsBytes(originalBytes);
      expect(await preview.read(), originalBytes);
      await preview.write(originalBytes);
      expect(await preview.read(), originalBytes);
      final camera = (row.document!['cameras'] as List).first as Map;
      ok(
        await applyEdit(id, 'cameras', 'write', {
          'id': camera['id'],
          'data': {'focal_length_mm': 50},
        }),
      );
      final changed = (await db.screenplayDao.getStaging(id))!;
      expect(changed.version, row.version + 1);
      expect(await preview.read(), originalBytes);
      expect(await preview.image.readAsBytes(), originalBytes);
      final currentBytes = Uint8List.fromList([4, 5, 6]);
      await preview.write(currentBytes);
      expect(await preview.read(), currentBytes);
      await preview.image.writeAsBytes([7, 8, 9]);
      expect(await preview.read(), [7, 8, 9]);
    },
  );

  test(
    'stagings duplicate deep-clones document, remaps IDs, and isolates edits',
    () async {
      final created = await director('create', {'title': 'Original Stage'});
      ok(created);
      final sourceId = created['id'] as String;
      expect(created, isNot(contains('document')));
      final sourceDoc = await readDocument(sourceId);
      expect(created['document_id'], sourceDoc['id']);
      expect(created['default_camera_id'], sourceDoc['default_camera_id']);
      final defaultCamId = sourceDoc['default_camera_id'] as String;

      final actorRes = await applyEdit(sourceId, 'objects', 'create', {
        'data': {...actor(), 'name': 'Hero'},
      });
      ok(actorRes);
      final heroId = actorRes['id'] as String;

      final firstCam = (sourceDoc['cameras'] as List).first as Map;
      final closeUpData = Map<String, dynamic>.from(firstCam)..remove('id');
      closeUpData['name'] = 'CloseUp';
      closeUpData['focal_length_mm'] = 50;
      closeUpData['camera_target'] = {
        'type': 'object',
        'object_id': heroId,
        'offset': [0, 1, 0],
      };
      final closeUpRes = await applyEdit(sourceId, 'cameras', 'create', {
        'data': closeUpData,
      });
      ok(closeUpRes);
      final closeUpId = closeUpRes['id'] as String;

      final pathRes = await applyEdit(sourceId, 'motion_paths', 'create', {
        'data': {
          'target_id': heroId,
          'kind': 'line',
          'start_frame': 0,
          'end_frame': 24,
          'easing': 'linear',
          'orient_to_path': false,
          'geometry': {
            'start': [0, 0, 0],
            'end': [1, 0, 1],
          },
        },
      });
      ok(pathRes);

      final lightRes = await applyEdit(sourceId, 'tracks', 'create', {
        'data': {
          'target_id': sourceDoc['id'],
          'property': 'lighting.ambient_intensity',
          'keys': [
            {'frame': 0, 'value': 0.5, 'easing': 'linear'},
          ],
        },
      });
      ok(lightRes);

      final cutRes = await applyEdit(sourceId, 'camera_cuts', 'create', {
        'data': {'frame': 12, 'camera_id': closeUpId},
      });
      ok(cutRes);

      final sourceRow = (await db.screenplayDao.getStaging(sourceId))!;
      final conflict = await director('duplicate', {
        'staging_id': sourceId,
        'expected_version': sourceRow.version - 1,
      });
      expect(conflict['ok'], false);
      expect(conflict['error_code'], 'conflict');

      final defaultDup = await director('duplicate', {'stagings_id': sourceId});
      ok(defaultDup);
      expect(defaultDup['id'], isNot(sourceId));
      expect(defaultDup['staging_id'], defaultDup['id']);
      expect(defaultDup['source_staging_id'], sourceId);
      expect(defaultDup['title'], 'Original Stage Copy');
      expect(defaultDup['version'], 1);

      final customDup = await director('duplicate', {
        'staging_id': sourceId,
        'title': 'Experiment Stage',
        'expected_version': sourceRow.version,
      });
      ok(customDup);
      final cloneId = customDup['id'] as String;
      expect(customDup['title'], 'Experiment Stage');
      expect(customDup, isNot(contains('document')));
      final cloneDoc = await readDocument(cloneId);
      expect(customDup['document_id'], cloneDoc['id']);
      expect(customDup['default_camera_id'], cloneDoc['default_camera_id']);
      expect(cloneDoc['id'], isNot(sourceDoc['id']));
      expect(cloneDoc['revision'], 0);
      expect(cloneDoc['default_camera_id'], isNot(defaultCamId));

      final cloneObjects = (cloneDoc['objects'] as List)
          .cast<Map<String, dynamic>>();
      final cloneHero = cloneObjects.firstWhere((o) => o['name'] == 'Hero');
      final cloneHeroId = cloneHero['id'] as String;
      expect(cloneHeroId, isNot(heroId));

      final cloneCameras = (cloneDoc['cameras'] as List)
          .cast<Map<String, dynamic>>();
      final cloneCloseUp = cloneCameras.firstWhere(
        (c) => c['name'] == 'CloseUp',
      );
      final cloneCloseUpId = cloneCloseUp['id'] as String;
      expect(cloneCloseUpId, isNot(closeUpId));
      expect(cloneCloseUp['camera_target']['object_id'], cloneHeroId);

      final clonePaths = (cloneDoc['motion_paths'] as List)
          .cast<Map<String, dynamic>>();
      expect(clonePaths.single['target_id'], cloneHeroId);
      final cloneCuts = (cloneDoc['camera_cuts'] as List)
          .cast<Map<String, dynamic>>();
      expect(cloneCuts.last['camera_id'], cloneCloseUpId);

      final cloneTracks = (cloneDoc['tracks'] as List)
          .cast<Map<String, dynamic>>();
      final lightingTrack = cloneTracks.firstWhere(
        (t) => (t['property'] as String).startsWith('lighting.'),
      );
      expect(lightingTrack['target_id'], cloneDoc['id']);

      ok(
        await applyEdit(cloneId, 'cameras', 'write', {
          'id': cloneCloseUpId,
          'data': {'focal_length_mm': 85},
        }),
      );

      final sourceAfter = await director('read', {
        'view': 'full',
        'staging_id': sourceId,
      });
      final cloneAfter = await director('read', {
        'view': 'full',
        'staging_id': cloneId,
      });
      final sourceCloseUp =
          ((sourceAfter['document'] as Map)['cameras'] as List)
              .cast<Map>()
              .firstWhere((c) => c['id'] == closeUpId);
      final cloneCloseUpAfter =
          ((cloneAfter['document'] as Map)['cameras'] as List)
              .cast<Map>()
              .firstWhere((c) => c['id'] == cloneCloseUpId);
      expect(sourceCloseUp['focal_length_mm'], 50);
      expect(cloneCloseUpAfter['focal_length_mm'], 85);
    },
  );
}
