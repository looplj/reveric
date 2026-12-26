// 职责: 验证画布作品的 AI 资源隔离、文本输入、剪辑节点与 Run 契约。
// 关联文件:
//   lib/shared/services/ai/tools_production.dart
//   lib/shared/services/ai/tools_production_schema.dart
//   lib/shared/services/ai/media/editing.dart
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:reveric/shared/utils/storage_paths.dart';
import 'package:reveric/shared/services/image_library_service.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/production/image_request.dart';
import 'package:reveric/shared/services/ai/tools.dart';
import 'package:reveric/shared/services/ai/media/production.dart';
import 'package:reveric/shared/services/ai/tool_operations.dart';
import 'package:reveric/shared/services/editing/sessions.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/services/working_overlay.dart';
import 'package:reveric/shared/services/production/audio_service.dart';
import 'package:reveric/shared/services/production/image_service.dart';
import 'package:reveric/shared/services/production/result_service.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';

import '../../../helpers/resource_contract.dart';
import '../../../helpers/novel_write_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late NovelContentDatabase db;
  late AppDatabase app;
  late AiToolManager tools;
  late ProductionCanvasService canvas;
  late EditingSessions sessions;
  late ToolOperationManager operations;
  Future<Map<String, dynamic>> call(
    String tool,
    String path, [
    Map<String, dynamic>? fields,
  ]) async {
    final result = await tools.executeTool(
      name: tool,
      input: {'path': path, 'fields': ?fields},
      context: ToolExecutionContext(
        sessionId: 'session',
        sourceSessionId: 'session',
        sourceTurnId: 'turn',
      ),
    );
    jsonEncode(result);
    return result;
  }

  Future<Map<String, dynamic>> run(
    String command,
    String action,
    Map<String, dynamic> options,
  ) async {
    final result = await tools.executeTool(
      name: 'Run',
      input: {'command': command, 'subcommand': action, 'options': options},
      context: ToolExecutionContext(
        sessionId: 'session',
        sourceSessionId: 'session',
        sourceTurnId: 'turn',
      ),
    );
    jsonEncode(result);
    return result;
  }

  test(
    'text node Edit replaces exact content without changing layout',
    () async {
      final created = await call('Create', 'production/canvas/nodes', {
        'type': 'text',
        'title': 'Script',
        'content': '开场\n角色回家。\n尾声',
        'x': 1400,
        'y': 320,
      });
      expect(created['ok'], true, reason: '$created');
      final id = created['id'] as String;
      final path = 'production/canvas/nodes/$id/content';
      final before = await canvas.requireNode(id);
      Future<Map<String, dynamic>> edit(
        String oldText,
        String newText, {
        bool all = false,
        String? target,
      }) async {
        final result = await tools.executeTool(
          name: 'Edit',
          input: {
            'path': target ?? path,
            'old_text': oldText,
            'new_text': newText,
            'all': all,
          },
        );
        jsonEncode(result);
        return result;
      }

      final changed = await edit('角色回家。', '角色出门。');
      expect(changed['ok'], true, reason: '$changed');
      expect(changed['edited'], true);
      expect(changed['match_count'], 1);
      final after = await canvas.requireNode(id);
      expect(after.content, '开场\n角色出门。\n尾声');
      expect(after.title, before.title);
      expect(
        (after.x, after.y, after.width, after.height, after.parentId),
        (before.x, before.y, before.width, before.height, before.parentId),
      );
      expect((await call('Read', path))['value'], after.content);

      final missing = await edit('不存在', '新内容');
      expect(missing['error_code'], 'failed_precondition');
      expect((await canvas.requireNode(id)).content, after.content);
      final unchanged = await edit('角色出门。', '角色出门。');
      expect(unchanged['edited'], false);

      expect((await edit('角色出门。', '雨声，雨声'))['ok'], true);
      expect((await edit('雨声', '风声'))['error_code'], 'invalid_argument');
      expect((await canvas.requireNode(id)).content, '开场\n雨声，雨声\n尾声');
      final multiple = await edit('雨声', '风声', all: true);
      expect(multiple['ok'], true, reason: '$multiple');
      expect(multiple['match_count'], 2);
      expect((await canvas.requireNode(id)).content, '开场\n风声，风声\n尾声');

      final empty = await call('Create', 'production/canvas/nodes', {
        'type': 'text',
      });
      final initialized = await edit(
        '',
        '正文',
        target: 'production/canvas/nodes/${empty['id']}/content',
      );
      expect(initialized['ok'], true, reason: '$initialized');
      expect((await canvas.requireNode(empty['id'] as String)).content, '正文');
      final video = await call('Create', 'production/canvas/nodes', {
        'type': 'video',
      });
      final rejected = await edit(
        '',
        '正文',
        target: 'production/canvas/nodes/${video['id']}/content',
      );
      expect(rejected['ok'], false);
      expect(
        (await canvas.requireNode(video['id'] as String)).content,
        isEmpty,
      );
    },
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp("canvas-tools-");
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    app = AppDatabase.forTest(NativeDatabase.memory());
    await ScreenplayService(db).createCanvasStructure();
    await app.novelDao.create(
      id: 'work',
      title: 'Canvas',
      description: '',
      contentKind: contentKindCanvas,
      contentDatabasePath: db.filePath,
    );
    canvas = ProductionCanvasService(
      StoryboardService(db, contentKind: contentKindCanvas),
      MediaLibraryService(app, MediaService(FfmpegRunner()), root),
      'work',
    );
    final content = NovelContentService(
      db,
      imageLibraryService: ImageLibraryService(app, () => canvas.library),
    );
    final overlay = WorkingOverlayService(
      db,
      content,
      novelWriteService: buildNovelWriteService(app),
      readNovel: app.novelDao.get,
      novelId: 'work',
    );
    sessions = EditingSessions();
    operations = ToolOperationManager(
      ownerSessionId: 'session',
      registry: ToolOperationRegistry(),
      gate: () => throw StateError('No model or file access expected'),
      onChanged: (_) {},
      onRecord: (_) {},
    );
    final host = ProductionToolHost(
      canvas: canvas,
      images: _Images(),
      audio: _Audio(),
      video: () => throw StateError('No model calls'),
      results: _Results(),
      editingSessions: sessions,
    );
    tools = AiToolManager(
      content,
      workingOverlayService: overlay,
      novelReader: () async => {
        'title': 'Canvas',
        'author_name': 'Ada',
        'description': '',
        'category': '',
        'status': 'in_progress',
        'tags': <String>[],
      },
      contentKind: contentKindCanvas,
      workId: 'work',
      sessionId: 'session',
      supportsImageInput: true,
      supportsAudioInput: true,
      operationHost: ToolOperationHost(
        operations,
        production: () async => host,
      ),
      productionStyleServiceBuilder: () async => canvas,
    )..registerAllTools();
  });
  tearDown(() async {
    tools.dispose();
    operations.dispose();
    sessions.dispose();
    await db.close();
    await app.close();
    await root.delete(recursive: true);
  });

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
  ]) {
    test(
      '$platform canvas chat creates a reference image clip and discovers production tools',
      () async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        tools.operationHost = ToolOperationHost.forChat(
          operations,
          production: tools.operationHost!.production,
          openSettings: (_) {},
        );
        final help = (await run('help', '', {}))['content'] as String;
        for (final command in [
          'production',
          'styles',
          'assets',
          'stagings',
          'editing',
        ]) {
          expect(help, contains('\n  $command '));
        }
        expect((await run('styles', 'list', {}))['entries'], isNotEmpty);
        expect((await run('assets', 'list', {}))['ok'], isTrue);
        final notes = await call('Create', 'production/canvas/nodes', {
          'type': 'text',
          'title': 'Design',
          'content': 'Costume notes',
        });
        final result = await call('Create', 'production/clips', {
          'kind': 'image',
          'title': 'Character',
          'prompt': 'Portrait',
          'inputs': [
            {
              'id': 'notes',
              'ref_type': 'node',
              'ref_id': notes['id'],
              'role': 'prompt',
            },
          ],
        });
        expect(result['ok'], true, reason: '$result');
        final clip = await canvas.shots.getShot(result['id'] as String);
        expect(clip!.inputs.single.refId, notes['id']);
        final scriptHelp = await tools.executeTool(
          name: 'Run',
          input: {'command': 'help'},
          context: ToolExecutionContext(
            sessionId: 'session',
            parentToolCallId: 'script',
          ),
        );
        final output = scriptHelp['content'] as String;
        expect(output, contains('generate-image'));
        expect(output, contains('generate-video'));
        expect(output, contains('generate-audio'));
        expect(output, contains('ffmpeg: capabilities, probe, execute'));
        expect(output, contains('audios: metadata, inspect'));
        expect(output, contains('videos: metadata, inspect'));
        final invalid = await run('ffmpeg', 'execute', {});
        expect(invalid['error'], contains('args must contain'));
        if (platform == TargetPlatform.macOS) {
          expect(tools.operationHost!.restrictFfmpegToWork, isFalse);
          return;
        }
        final outside = await run('audios', 'inspect', {
          'path': '/external/audio.wav',
          'start_ms': 0,
          'end_ms': 100,
        });
        expect(outside['error_code'], 'permission_denied');
      },
    );
  }

  test(
    'director uses authorized image assets for reversible instance overrides',
    () async {
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => root.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await RevericPaths.initialize();
      for (final owner in ['work', 'other']) {
        final path = 'file_workspaces/$owner/images/metal.png';
        final file = File(canvas.library.resolvePath(path));
        await file.parent.create(recursive: true);
        await file.writeAsBytes(
          img.encodePng(img.Image(width: 16, height: 16)),
        );
        await app.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: 'tex_$owner',
            type: 'image',
            purpose: 'production',
            novelId: Value(owner),
            path: Value(path),
            content: const Value(ImageAssetContent(mimeType: 'image/png')),
          ),
        );
      }
      Future<Map<String, dynamic>> texture(String id) =>
          run('stagings', 'import-texture', {'asset_id': id});
      expect((await texture('tex_other'))['error_code'], 'not_found');
      final imported = await texture('tex_work');
      expect(imported['ok'], true, reason: '$imported');
      final digest = imported['digest'];
      expect(digest, matches(RegExp(r'^[a-f0-9]{64}$')));
      final stage = await run('stagings', 'create', {'title': 'Metal'});
      final id = stage['id'];
      final applied = await run('stagings', 'apply', {
        'staging_id': id,
        'edits': [
          {
            'op': 'create',
            'collection': 'objects',
            'data': {
              'kind': 'prop',
              'name': 'Plate',
              'geometry_key': 'prop.cube.v1',
              'position': [0, 0, 0],
              'rotation': [0, 0, 0, 1],
              'scale': [1, 1, 1],
              'color': '#FFFFFF',
              'pose': 'none',
              'visible': true,
              'pivot_m': [.5, 0, 0],
              'material': {
                'base_color_map': digest,
                'metallic': 1,
                'roughness': .3,
              },
            },
          },
        ],
      });
      expect(applied['ok'], true, reason: '$applied');
      final obj = applied['edit_results'].single['id'];
      Future<Map<String, dynamic>> edit(Map<String, dynamic> material) =>
          run('stagings', 'apply', {
            'staging_id': id,
            'edits': [
              {
                'collection': 'objects',
                'op': 'write',
                'id': obj,
                'data': {'material': material},
              },
            ],
          });
      final invalid = await edit({'normal_map': 'a' * 64});
      expect(invalid['ok'], false);
      expect(invalid['error'], contains('material_unavailable'));
      final snapshot = await run('stagings', 'read', {
        'staging_id': id,
        'view': 'full',
      });
      expect(
        snapshot['document']['objects'].single['material']['base_color_map'],
        digest,
      );
      expect((await edit({}))['ok'], true);
    },
  );

  test(
    'assets resolve-path returns only visible, existing media files',
    () async {
      Future<void> addAsset(String id, String? owner, String path) =>
          app.assetDao.insertAsset(
            AssetsCompanion.insert(
              id: id,
              type: 'video',
              purpose: 'production',
              novelId: Value(owner),
              path: Value(path),
              content: const Value(VideoAssetContent(mimeType: 'video/mp4')),
            ),
          );
      const path = 'file_workspaces/work/videos/素材 示例.mp4';
      const sharedPath = 'file_workspaces/shared/videos/共享 示例.mp4';
      final media = File(canvas.library.resolvePath(path));
      await media.parent.create(recursive: true);
      await media.writeAsBytes([1]);
      final shared = File(canvas.library.resolvePath(sharedPath));
      await shared.parent.create(recursive: true);
      await shared.writeAsBytes([2]);
      await addAsset('local', 'work', path);
      await addAsset('shared', null, sharedPath);
      await addAsset('shared-file-reference', 'work', sharedPath);
      await addAsset(
        'foreign',
        'other',
        'file_workspaces/other/videos/clip.mp4',
      );
      await addAsset(
        'missing',
        'work',
        'file_workspaces/work/videos/missing.mp4',
      );
      await addAsset('deleted', 'work', path);
      await addAsset(
        'mismatched',
        'work',
        'file_workspaces/other/videos/clip.mp4',
      );
      final invalidPaths = {
        'parent-segment': 'file_workspaces/work/videos/../clip.mp4',
        'outside-storage': '${root.parent.path}/outside.mp4',
        'wrong-prefix': 'videos/clip.mp4',
      };
      for (final MapEntry(:key, :value) in invalidPaths.entries) {
        await addAsset(key, 'work', value);
      }
      await app.assetDao.softDeleteAsset('deleted');
      Future<Map<String, dynamic>> resolve(String id) =>
          run('assets', 'resolve-path', {'asset_id': id});

      expect((await resolve('local'))['absolute_path'], media.absolute.path);
      expect((await resolve('shared'))['absolute_path'], shared.absolute.path);
      expect(
        (await resolve('shared-file-reference'))['absolute_path'],
        shared.absolute.path,
      );
      for (final id in ['foreign', 'missing', 'deleted']) {
        final result = await resolve(id);
        expect(result['error_code'], 'not_found', reason: '$id: $result');
        expect(result, isNot(contains('absolute_path')));
      }
      expect((await resolve('mismatched'))['error_code'], 'permission_denied');
      for (final (group, action) in [
        ('audios', 'visualize'),
        ('audios', 'listen'),
        ('audios', 'inspect'),
        ('videos', 'visualize'),
        ('videos', 'watch'),
        ('videos', 'inspect'),
      ]) {
        Future<Map<String, dynamic>> inspect(String id) =>
            run(group, action, {'asset_id': id, 'start_ms': 0, 'end_ms': 1});
        for (final id in ['foreign', 'deleted', 'missing']) {
          final denied = await inspect(id);
          expect(
            denied['error_code'],
            'not_found',
            reason: '$id $action $denied',
          );
        }
        expect(
          (await inspect('mismatched'))['error_code'],
          'permission_denied',
        );
        for (final id in ['local', 'shared']) {
          final invalid = await run(group, action, {
            'asset_id': id,
            'start_ms': 1,
            'end_ms': 0,
          });
          expect(
            invalid['error_code'],
            'invalid_argument',
            reason: '$id $action $invalid',
          );
        }
      }
      for (final id in invalidPaths.keys) {
        final result = await resolve(id);
        expect(result['ok'], false, reason: '$id: $result');
        expect(
          result['error_code'],
          'failed_precondition',
          reason: '$id: $result',
        );
        expect(result, isNot(contains('absolute_path')));
      }
    },
  );

  test(
    'assets list pages filtered names and keeps shared certifications',
    () async {
      Future<void> insert(String id, String? owner, String name) =>
          app.assetDao.insertAsset(
            AssetsCompanion.insert(
              id: id,
              type: 'image',
              purpose: 'production',
              name: Value(name),
              novelId: Value(owner),
              path: Value('file_workspaces/${owner ?? 'shared'}/$id.png'),
              content: const Value(ImageAssetContent(mimeType: 'image/png')),
              createdAt: Value(DateTime(2026)),
            ),
          );
      await insert('a', null, 'Été_100% shared');
      await insert('b', 'work', 'Été_100% local');
      await insert('c', 'work', 'ÉtéX1000');
      await insert('d', 'other', 'Été_100% private');
      await app.providerAssetDao.start('a', 'provider');
      const filters = {'limit': 1, 'type': 'image', 'search': 'été_100%'};
      final first = await run('assets', 'list', filters);
      expect(first['total'], 2, reason: '$first');
      expect(first['limit'], 1);
      expect(first['has_more'], true);
      expect(first['next_offset'], 1);
      expect((first['entries'] as List).single['id'], 'b');
      final last = await run('assets', 'list', {
        ...filters,
        'offset': first['next_offset'],
      });
      expect(last['has_more'], false);
      expect(last, isNot(contains('next_offset')));
      final shared = (last['entries'] as List).single;
      expect(shared['id'], 'a');
      expect(shared['shared'], true);
      expect(shared['certifications'], [
        {'provider_id': 'provider', 'status': 'processing'},
      ]);
      final empty = await run('assets', 'list', {...filters, 'offset': 8});
      expect(empty['total'], 2);
      expect(empty['entries'], isEmpty);
      expect(empty['has_more'], false);
      expect((await run('assets', 'list', {'type': 'video'}))['total'], 0);
      expect(
        (await run('assets', 'read', {'id': 'd'}))['error_code'],
        'not_found',
      );
    },
  );

  test('assets list uses Read page sizes and validates pagination', () async {
    for (var i = 0; i < 51; i++) {
      await app.assetDao.insertAsset(
        AssetsCompanion.insert(
          id: 'image$i',
          type: 'image',
          purpose: 'production',
          novelId: const Value('work'),
          path: Value('file_workspaces/work/image$i.png'),
          content: const Value(ImageAssetContent(mimeType: 'image/png')),
          createdAt: Value(DateTime(2026).add(Duration(seconds: i))),
        ),
      );
    }
    final first = await run('assets', 'list', {});
    expect(first['total'], 51);
    expect(first['entries'], hasLength(50));
    expect(first['limit'], 50);
    expect(first['next_offset'], 50);
    final last = await run('assets', 'list', {'offset': '50', 'limit': '201'});
    expect(last['limit'], 200);
    expect(last['requested_limit'], 201);
    expect((last['entries'] as List).single['id'], 'image0');
    expect((await run('assets', 'read', {'id': 'image0'}))['id'], 'image0');
    for (final options in [
      {'limit': 0},
      {'offset': -1},
      {'limit': 1.5},
      {'offset': 'invalid'},
    ]) {
      expect(
        (await run('assets', 'list', options))['error_code'],
        'invalid_argument',
      );
    }
  });

  test(
    'other works allow inspection by ID without sharing or changing ownership',
    () async {
      await app.novelDao.create(
        id: 'other',
        title: 'Other',
        description: '',
        contentDatabasePath: db.filePath,
      );
      const path = 'file_workspaces/other/images/foreign.png';
      final file = File(canvas.library.resolvePath(path));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(img.encodePng(img.Image(width: 7, height: 5)));
      await app.assetDao.insertAsset(
        AssetsCompanion.insert(
          id: 'foreign',
          type: 'image',
          novelId: const Value('other'),
          purpose: 'production',
          path: const Value(path),
          content: const Value(ImageAssetContent(mimeType: 'image/png')),
        ),
      );
      const id = {'id': 'foreign'};
      const scoped = {'asset_id': 'foreign', 'work_id': 'other'};
      final info = await run('assets', 'read', scoped);
      expect(info['id'], 'foreign', reason: '$info');
      expect(info['shared'], isFalse);
      expect(await run('assets', 'read', id), info);
      expect(
        (await run('assets', 'resolve-path', id))['absolute_path'],
        file.absolute.path,
      );
      final inspect = await run('images', 'inspect', id);
      expect(inspect['width'], 7, reason: '$inspect');
      expect((await run('images', 'view', scoped))['ok'], true);
      expect(
        (await run('assets', 'read', {...id, 'work_id': 'work'}))['error_code'],
        'not_found',
      );
      expect(
        (await run('images', 'inspect', {
          ...id,
          'work_id': 'work',
        }))['error_code'],
        'not_found',
      );
      expect(
        (await run('images', 'inspect', {
          'path': path,
          'work_id': 'other',
        }))['error_code'],
        'invalid_argument',
      );
      expect(
        (await run('assets', 'certify', {
          ...id,
          'provider_id': 'test',
        }))['error_code'],
        'not_found',
      );
      expect((await run('assets', 'list', {}))['entries'], isEmpty);
      expect((await app.assetDao.getAsset('foreign'))!.novelId, 'other');
      expect(await file.exists(), isTrue);
      final original = tools.operationHost!;
      tools.operationHost = ToolOperationHost(
        operations,
        production: original.production,
        externalAssetAccess: true,
      );
      expect((await run('assets', 'read', id))['error_code'], 'not_found');
      expect(
        (await run('images', 'inspect', scoped))['error_code'],
        'permission_denied',
      );
      tools.operationHost = original;
      await app.novelDao.softDelete('other');
      expect((await run('assets', 'read', id))['error_code'], 'not_found');
      expect(
        (await run('assets', 'resolve-path', scoped))['error_code'],
        'not_found',
      );
    },
  );

  test(
    'assets list selects a work and sharing uses the asset ID alone',
    () async {
      await app.novelDao.create(
        id: 'other',
        title: 'Other',
        description: '',
        contentDatabasePath: db.filePath,
      );
      Future<File> addAsset(
        String id,
        String owner, {
        bool inLibrary = true,
      }) async {
        final path = 'file_workspaces/$owner/videos/$id.mp4';
        final file = File(canvas.library.resolvePath(path));
        await file.parent.create(recursive: true);
        await file.writeAsBytes([1, 2, 3]);
        await app.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: id,
            type: 'video',
            purpose: 'production',
            novelId: Value(owner),
            inLibrary: Value(inLibrary),
            path: Value(path),
            content: const Value(VideoAssetContent(mimeType: 'video/mp4')),
          ),
        );
        return file;
      }

      final source = await addAsset('local', 'work');
      final foreign = await addAsset('foreign', 'other');
      final unlisted = await addAsset('unlisted', 'work', inLibrary: false);
      final board = await canvas.ensureCanvas('');
      final node = await canvas.addMedia(board.id, 'local');
      Future<Map<String, dynamic>> share(String id) =>
          run('assets', 'share', {'id': id});
      Future<List<dynamic>> listedIds([String? workId]) async {
        final result = await run('assets', 'list', {'work_id': ?workId});
        expect(result['ok'], true, reason: '$result');
        return [for (final entry in result['entries'] as List) entry['id']];
      }

      final help = await run('help', 'assets', {});
      expect(help['content'], contains('assets share: id required'));
      expect(help['content'], contains('list accepts an optional work_id'));
      expect(await listedIds(), unorderedEquals(['local', 'unlisted']));
      expect(await listedIds('other'), ['foreign']);
      expect(
        (await run('assets', 'list', {'work_id': 'missing'}))['error_code'],
        'not_found',
      );
      expect(
        (await run('assets', 'share', {
          'id': 'foreign',
          'work_id': 'other',
        }))['error_code'],
        'invalid_argument',
      );
      expect((await share('unlisted'))['error_code'], 'failed_precondition');
      expect(await foreign.exists(), isTrue);
      expect(await unlisted.exists(), isTrue);

      final conflicting = await run('assets', 'share', {
        'asset_id': 'foreign',
        'id': 'local',
      });
      expect(conflicting['error_code'], 'invalid_argument');
      expect((await app.assetDao.getAsset('foreign'))!.novelId, 'other');
      expect((await app.assetDao.getAsset('local'))!.novelId, 'work');
      final promoted = await run('assets', 'share', {'asset_id': 'foreign'});
      expect(promoted['ok'], true, reason: '$promoted');
      expect(promoted['id'], 'foreign');
      expect(await foreign.exists(), isFalse);
      expect((await canvas.requireAsset('foreign')).novelId, isNull);
      expect(
        await listedIds(),
        unorderedEquals(['local', 'foreign', 'unlisted']),
      );
      expect(await listedIds('other'), ['foreign']);
      expect(await share('foreign'), promoted);

      final result = await share('local');
      expect(result['ok'], true, reason: '$result');
      expect(result['id'], 'local');
      expect(result['shared'], true);
      expect(result['file_path'], startsWith('file_workspaces/shared/videos/'));
      expect(await source.exists(), isFalse);
      final asset = await canvas.requireAsset(node.mediaAssetId!);
      expect(asset.id, 'local');
      expect(asset.novelId, isNull);
      expect(asset.inLibrary, isTrue);
      expect(asset.path, result['file_path']);
      expect(await File(canvas.library.resolve(asset)).readAsBytes(), [
        1,
        2,
        3,
      ]);
      expect(await share('local'), result);
    },
  );

  test(
    'clip summary is opt-in and keeps filtering, paging and full prompts',
    () async {
      final prompt = List.filled(3000, 'Saved prompt.').join();
      for (var i = 0; i < 3; i++) {
        await call('Create', 'production/clips', {
          'kind': 'image',
          'title': 'Target $i',
          'prompt': prompt,
        });
      }
      await call('Create', 'production/clips', {
        'kind': 'video',
        'title': 'Other',
        'prompt': 'Other prompt',
      });
      final full = await call('Read', 'production/clips?kind=image');
      expect(await call('Read', 'production/clips?kind=image&view=full'), full);
      final first = await tools.executeTool(
        name: 'Read',
        input: {'path': 'production/clips?kind=image&view=summary', 'limit': 2},
      );
      expect(first['ok'], true, reason: '$first');
      expect(first['total'], 3);
      expect(first['has_more'], true);
      for (final entry in first['entries'] as List) {
        expect(entry, isNot(contains('prompt')));
        expect(entry['kind'], 'image');
        final detail = await call('Read', entry['path'] as String);
        expect(detail['prompt'], prompt);
      }
      expect(jsonEncode(first).length, lessThan(jsonEncode(full).length ~/ 10));
      final last = await tools.executeTool(
        name: 'Read',
        input: {
          'path': 'production/clips?kind=image&view=summary',
          'offset': first['next_offset'],
          'limit': 2,
        },
      );
      expect(last['has_more'], false);
      expect(last['entries'], hasLength(1));
      expect(
        [
          ...first['entries'] as List,
          ...last['entries'] as List,
        ].map((entry) => entry['id']),
        (full['entries'] as List).map((entry) => entry['id']),
      );
      expect(
        (await call('Read', 'production/clips?view=unknown'))['error_code'],
        'invalid_argument',
      );
      expect(
        (await call('Read', 'production/clips?view='))['error_code'],
        'invalid_argument',
      );
    },
  );

  test(
    'generation pages omit snapshots while details preserve frozen inputs',
    () async {
      final clip = await call('Create', 'production/clips', {
        'kind': 'image',
        'title': 'History',
        'prompt': 'Current prompt',
      });
      final clipId = clip['id'] as String;
      final historyPath = 'production/clips/$clipId/generations';
      final frozen = ImageGenerationRequest(
        ProductionImageRequest(
          providerId: 'provider',
          modelId: 'model',
          originalPrompt: 'Saved prompt',
          prompt: List.filled(6000, 'Frozen input.').join(),
          ratio: '1:1',
          resolution: '1k',
          size: null,
          references: [
            const ProductionImageReference(
              assetId: 'saved-asset',
              inputId: 'reference',
            ),
          ],
        ),
      );
      final createdAt = DateTime(2026, 11, 15, 20);
      for (var i = 0; i < 3; i++) {
        await app
            .into(app.generationTasks)
            .insert(
              GenerationTasksCompanion.insert(
                id: 'history-$i',
                createdAt: Value(createdAt),
                novelId: 'work',
                sourceType: 'production_clip',
                sourceId: clipId,
                providerId: 'provider',
                providerType: 'openai',
                modelId: 'model',
                status: GenerationTaskStatus.completed,
                kind: GenerationKind.image,
                requestJson: frozen,
              ),
            );
      }
      final first = await tools.executeTool(
        name: 'Read',
        input: {'path': historyPath, 'limit': 2},
      );
      expect(first['ok'], isTrue);
      expect(first['total'], 3);
      expect(first['has_more'], isTrue);
      final entries = (first['entries'] as List).cast<Map>();
      expect(entries, hasLength(2));
      for (final entry in entries) {
        expect(entry, isNot(contains('request')));
        expect(entry['model_id'], 'model');
        expect(entry['created_at'], endsWith('Z'));
        expect(
          DateTime.parse(entry['created_at'] as String),
          createdAt.toUtc(),
        );
      }
      expect(jsonEncode(first).length, lessThan(8000));
      final second = await tools.executeTool(
        name: 'Read',
        input: {
          'path': historyPath,
          'limit': 2,
          'offset': first['next_offset'],
        },
      );
      expect(second['has_more'], isFalse);
      final last = (second['entries'] as List).single as Map;
      expect({
        ...entries.map((entry) => entry['id']),
        last['id'],
      }, hasLength(3));

      await call('Write', 'production/clips/$clipId', {
        'prompt': 'Changed afterwards',
      });
      final detail = await call('Read', entries.first['path'] as String);
      expect(detail['id'], entries.first['id']);
      expect(detail['request'], frozen.toJson());
      expect(
        (await call('Read', '${entries.first['path']}/request'))['value'],
        frozen.toJson(),
      );
      final missing = await call('Read', '$historyPath/missing');
      expect(missing['error_code'], 'not_found');
      final other = await call('Create', 'production/clips', {
        'kind': 'image',
        'title': 'Other',
      });
      expect(
        (await call(
          'Read',
          'production/clips/${other['id']}/generations/${entries.first['id']}',
        ))['error_code'],
        'not_found',
      );

      final contract = resourceContractTreeForTesting(
        '/_schema/production/clips/generations',
      );
      expect(contract['fields']['request']['listing'], isFalse);
      expect(contract['fields']['request']['detail'], isTrue);
      expect(contract['fields']['request']['read_path'], isTrue);
    },
  );

  test(
    'text Remove and remove_types clean only their downstream prompt references',
    () async {
      final path = 'production/canvas';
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
      final configured = await call('Write', 'production/clips/$clipId', {
        'prompt': 'Start $aTag/$bTag/$aTag end',
        'inputs': [
          {'id': 'a', 'ref_type': 'node', 'ref_id': a['id'], 'role': 'prompt'},
          {'id': 'b', 'ref_type': 'node', 'ref_id': b['id'], 'role': 'prompt'},
        ],
      });
      expect(configured['ok'], true, reason: '$configured');
      final removed = await call('Remove', '$path/nodes/${a['id']}');
      expect(removed['ok'], true, reason: '$removed');
      final shots = StoryboardService(db, contentKind: contentKindCanvas);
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
    'work root exposes metadata, characters and production, and reject unrelated collections',
    () async {
      final root = await call('Read', '/works/work');
      expect((root['entries'] as List).map((entry) => entry['path']), [
        '/works/work/production',
        '/works/work/characters',
      ]);
      final profile = root;
      expect(profile['title'], 'Canvas');
      expect(profile['author_name'], 'Ada');
      expect(profile.containsKey('word_count'), isFalse);
      for (final path in [
        'story_state',
        'foreshadowing',
        'skills',
        'factions',
        'creatures',
        'lore',
        'materials',
        'relations',
        'locations',
        'items',
        'canvas',
        'chapters',
        'volumes',
        'outlines',
        'screenplay',
        'episodes',
        'seasons',
        'scenes',
        'clips',
      ]) {
        expect((await call('Read', path))['error'], isNotNull, reason: path);
      }
      expect(
        pathSchemaFieldNotes(kind: contentKindCanvas),
        isNot(contains('profile')),
      );
      expect(
        pathSchemaFieldNotes(kind: contentKindCanvas),
        isNot(contains('story_state')),
      );
      final schema = resourceContractTreeForTesting('/_schema/production');
      final encoded = jsonEncode(schema);
      for (final field in [
        'episode_id',
        'scene_id',
        'sort_order',
        'is_storyboard',
        'location_id',
        'item_id',
      ]) {
        expect(encoded, isNot(contains('"$field"')), reason: field);
      }
      expect(encoded, contains('prompt'));
      expect(encoded, contains('editing'));
      expect(
        (await call('Read', '/_schema/groups/canvas'))['contracts'],
        isNotEmpty,
      );
      final guide = pathSchema(kind: contentKindCanvas);
      expect(guide, contains('production/clips/{clip_id}'));
      expect(guide, isNot(contains('chapters/{chapter_id}')));
    },
  );

  test(
    'only image clips accept a character when creating canvas media',
    () async {
      for (final kind in ['video', 'audio', null]) {
        final clip = await call('Create', 'production/clips', {
          'kind': ?kind,
          'title': 'Example',
          'character_id': 'unused',
        });
        expect(clip['ok'], true, reason: '$clip');
        final row = await call('Read', "production/clips/${clip['id']}");
        expect(row['kind'], kind ?? 'video');
        expect(row['character_id'], isNull);
      }
    },
  );

  test('clip and canvas node titles stay in sync in both directions', () async {
    final clip = await call('Create', 'production/clips', {
      'kind': 'image',
      'title': 'Old',
    });
    expect(clip['ok'], true, reason: '$clip');
    final node = await call('Create', 'production/canvas/nodes', {
      'type': 'image',
      'ref_id': clip['id'],
    });
    expect(node['ok'], true, reason: '$node');
    final path = "production/canvas/nodes/${node['id']}";
    final moved = await call('Write', path, {
      'title': 'Old',
      'x': 345,
      'y': 110,
    });
    expect(moved['ok'], true, reason: '$moved');
    final marked = await call('Write', path, {'title': '【废弃】Old'});
    expect(marked['ok'], true, reason: '$marked');
    expect(marked['title'], '【废弃】Old');
    expect((marked['x'], marked['y']), (345, 110));
    expect(
      (await call('Read', 'production/clips/${clip['id']}'))['title'],
      '【废弃】Old',
    );
    final updated = await call('Write', path, {
      'title': 'Moved',
      'x': 650,
      'y': 220,
    });
    expect(updated['ok'], true, reason: '$updated');
    final stored = (await db.canvasDao.getNodeById(node['id'] as String))!;
    expect((stored.title, stored.x, stored.y), ('Moved', 650, 220));
    expect((await canvas.shots.getShot(stored.clipId!))!.title, 'Moved');
    final renamed = await call('Write', 'production/clips/${clip['id']}', {
      'title': 'New',
    });
    expect(renamed['ok'], true, reason: '$renamed');
    expect(
      (await db.canvasDao.getNodeById(node['id'] as String))!.title,
      'New',
    );
    expect(
      (await call('Read', 'production/canvas/nodes/${node['id']}'))['title'],
      'New',
    );
  });

  test(
    'asset adoption diagnoses the rejected field and preserves the previous selection',
    () async {
      final clip = await call('Create', 'production/clips', {
        'kind': 'image',
        'title': 'Original',
      });
      final path = "production/clips/${clip['id']}";
      await call('Create', 'production/canvas/nodes', {
        'type': 'image',
        'ref_id': clip['id'],
      });
      for (final id in [
        'legacy',
        'foreign',
        'audio',
        'empty',
        'removed',
        'lost',
      ]) {
        final audio = id == 'audio';
        final stored = 'file_workspaces/work/$id.${audio ? 'wav' : 'png'}';
        if (id != 'lost') {
          final file = File(canvas.library.resolvePath(stored));
          await file.parent.create(recursive: true);
          await file.writeAsBytes(id == 'empty' ? [] : [1]);
        }
        await app.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: id,
            novelId: Value(id == 'foreign' ? 'other' : 'work'),
            type: audio ? 'audio' : 'image',
            path: Value(stored),
            purpose: 'production_output',
            content: Value(
              audio
                  ? const AudioAssetContent(mimeType: 'audio/wav')
                  : const ImageAssetContent(mimeType: 'image/png'),
            ),
          ),
        );
      }
      await app.assetDao.softDeleteAsset('removed');
      final adopted = await call('Write', path, {'adopted_asset_id': 'legacy'});
      expect(adopted['ok'], isTrue, reason: '$adopted');
      for (final (id, issue) in [
        ('ast_123456789012', 'asset_not_found'),
        ('removed', 'asset_not_found'),
        ('clip_123456', 'asset_id_expected'),
        ('cnd_123456', 'asset_id_expected'),
        ('foreign', 'asset_work_mismatch'),
        ('audio', 'asset_type_mismatch'),
        ('empty', 'asset_file_empty'),
        ('lost', 'asset_file_missing'),
      ]) {
        final result = await call('Write', path, {
          'title': 'Should roll back',
          'adopted_asset_id': id,
        });
        expect(result['error_code'], 'invalid_argument', reason: '$result');
        expect(result['validation_errors'], [
          {'field': 'adopted_asset_id', 'code': issue},
        ]);
        expect(result['hint'], contains('Run assets list/read'));
        expect(result['recovery'], {
          'field': 'adopted_asset_id',
          'reason': issue,
          'tool': 'Run',
          'input': {'command': 'assets', 'subcommand': 'list'},
        });
        if (id == 'audio') {
          expect(result['error'], allOf(contains('image'), contains('audio')));
        }
        final current = await call('Read', path);
        expect(current['adopted_asset_id'], 'legacy');
        expect(current['title'], 'Original');
      }
      final fieldWrite = await tools.executeTool(
        name: 'Write',
        input: {
          'path': '$path/adopted_asset_id',
          'value': 'private/path/input.png',
        },
        context: ToolExecutionContext(
          sessionId: 'session',
          sourceTurnId: 'turn',
        ),
      );
      expect(jsonEncode(fieldWrite), isNot(contains('private/path')));
      expect(fieldWrite['hint'], allOf(contains('Create'), contains('ref_id')));
      expect(fieldWrite['validation_errors'], [
        {'field': 'adopted_asset_id', 'code': 'asset_id_expected'},
      ]);
    },
  );

  test(
    'audio reference limits return inputs errors without saving edits',
    () async {
      await app
          .into(app.aiProviders)
          .insert(
            AiProvidersCompanion.insert(
              id: 'audio',
              name: 'Audio',
              type: 'doubao_audio',
              enabled: const Value(true),
              apiKey: const Value('test'),
              audioModels: const Value(['seed-audio-1.0']),
            ),
          );
      final clip = await call('Create', 'production/clips', {
        'kind': 'audio',
        'title': 'Original',
        'provider_id': 'audio',
        'model_id': 'seed-audio-1.0',
      });
      expect(clip['ok'], true, reason: '$clip');
      final node = await call('Create', 'production/canvas/nodes', {
        'type': 'audio',
        'ref_id': clip['id'],
      });
      expect(node['ok'], true, reason: '$node');
      final path = 'production/clips/${clip['id']}';
      for (final (kinds, code, detail) in [
        (
          ['audio', 'audio', 'audio', 'audio'],
          'audio_reference_count',
          'at most 3',
        ),
        (['audio', 'image'], 'audio_reference_mixed', 'cannot mix'),
      ]) {
        final result = await call('Write', path, {
          'title': 'Invalid',
          'inputs': [
            for (final (index, kind) in kinds.indexed)
              {
                'id': 'ref$index',
                'ref_type': 'asset',
                'ref_id': 'asset$index',
                'role': 'reference_$kind',
              },
          ],
        });
        expect(result['error_code'], 'invalid_argument', reason: '$result');
        expect(result['validation_errors'], [
          {'field': 'inputs', 'code': code},
        ], reason: '$result');
        expect(result['error'], contains(detail));
        final current = await call('Read', path);
        expect(current['title'], 'Original');
        expect(current['inputs'], isEmpty);
      }
    },
  );

  test('canvas characters bind image nodes and voice inputs', () async {
    final temp = await Directory(
      '${root.path}/file_workspaces/work',
    ).create(recursive: true);
    try {
      for (final (assetId, type) in [
        ('image', 'image'),
        ('audio', 'audio'),
        ('unregistered_audio', 'audio'),
      ]) {
        final file = File(
          '${temp.path}/$assetId.${type == 'image' ? 'png' : 'wav'}',
        );
        await file.writeAsBytes([1, 2, 3]);
        await app.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: assetId,
            type: type,
            name: Value(type),
            path: Value(file.path.substring(root.path.length + 1)),
            purpose: 'production_output',
            content: Value(
              type == 'image'
                  ? const ImageAssetContent(mimeType: 'image/png')
                  : const AudioAssetContent(mimeType: 'audio/wav'),
            ),
          ),
        );
      }
      final character = await call('Create', 'characters', {'name': 'Ada'});
      expect(character['ok'], true, reason: '$character');
      final id = character['id'] as String;
      final voices = [
        {'asset_id': 'audio', 'name': 'Ada voice'},
      ];
      final updated = await call('Write', 'characters/$id', {
        'voices': voices,
        'photos': [
          {'asset_id': 'image', 'name': 'Ada image'},
        ],
      });
      expect(updated['ok'], true, reason: '$updated');
      expect((await call('Read', 'characters/$id/voices'))['value'], voices);
      final image = await call('Create', 'production/clips', {
        'kind': 'image',
        'character_id': id,
      });
      expect(image['ok'], true, reason: '$image');
      expect(
        (await call(
          'Read',
          'production/clips/${image['id']}/character_id',
        ))['value'],
        id,
      );
      final node = await call('Create', 'production/canvas/nodes', {
        'type': 'image',
        'ref_id': image['id'],
      });
      expect(node['ok'], true, reason: '$node');
      final adopted = await call('Write', 'production/clips/${image['id']}', {
        'adopted_asset_id': 'image',
      });
      expect(adopted['ok'], true, reason: '$adopted');
      final video = await call('Create', 'production/clips', {
        'kind': 'video',
        'inputs': [
          {
            'id': 'person',
            'ref_type': 'node',
            'ref_id': node['id'],
            'role': 'reference_image',
            'voice_asset_id': 'audio',
          },
        ],
      });
      expect(video['ok'], true, reason: '$video');
      final videoPath = 'production/clips/${video['id']}';
      final detail = await call('Read', videoPath);
      final input = (detail['inputs'] as List).single as Map<String, dynamic>;
      expect(input['voice_asset_id'], 'audio');

      final unlinkedImage = await call('Create', 'production/clips', {
        'kind': 'image',
      });
      expect(unlinkedImage['ok'], true, reason: '$unlinkedImage');
      final unlinkedNode = await call('Create', 'production/canvas/nodes', {
        'type': 'image',
        'ref_id': unlinkedImage['id'],
      });
      expect(unlinkedNode['ok'], true, reason: '$unlinkedNode');
      final unlinkedAdoption = await call(
        'Write',
        'production/clips/${unlinkedImage['id']}',
        {'adopted_asset_id': 'image'},
      );
      expect(unlinkedAdoption['ok'], true, reason: '$unlinkedAdoption');

      for (final (change, reason) in [
        (
          {'ref_id': unlinkedNode['id']},
          'is not linked to a valid character profile',
        ),
        (
          {'voice_asset_id': 'unregistered_audio'},
          'is not registered in characters/$id/voices',
        ),
      ]) {
        final rejected = await call('Write', videoPath, {
          'inputs': [
            {...input, ...change},
          ],
        });
        expect(rejected['ok'], false, reason: '$rejected');
        expect(rejected['error_code'], 'invalid_argument');
        expect(
          rejected['error'],
          allOf(contains('voice_asset_id'), contains(reason)),
        );
        expect((await call('Read', videoPath))['inputs'], [input]);
      }

      final invalid = await call('Write', 'characters/$id', {
        'voices': [
          {'asset_id': 'image', 'name': 'Wrong type'},
        ],
      });
      expect(invalid['ok'], false);
      expect((await call('Read', 'characters/$id/voices'))['value'], voices);
      final nodeDetail = await call(
        'Read',
        'production/canvas/nodes/${node['id']}',
      );
      expect(nodeDetail['ref_id'], image['id']);
      for (final invalidVoices in [
        [
          ...voices,
          {'asset_id': 'audio', 'name': 'Conflicting name'},
        ],
        [
          {'asset_id': '', 'name': 'Empty'},
        ],
      ]) {
        expect(
          (await call('Write', 'characters/$id', {
            'voices': invalidVoices,
          }))['ok'],
          false,
        );
      }
      await File('${temp.path}/audio.wav').rename('${temp.path}/moved.wav');
      final unavailable = await call('Write', 'characters/$id', {
        'voices': [
          {'asset_id': 'audio', 'name': 'Renamed'},
        ],
      });
      expect(unavailable['error_code'], 'failed_precondition');
      expect((await call('Read', 'characters/$id/voices'))['value'], voices);
      final missing = await call('Create', 'production/clips', {
        'kind': 'image',
        'character_id': 'missing',
      });
      expect(missing['ok'], false);
    } finally {
      await temp.delete(recursive: true);
    }
  });

  test(
    'settings, text and clips use canvas paths and retain prompt inputs',
    () async {
      expect(
        (await call('Write', 'production/settings', {'ratio': '9:16'}))['ok'],
        true,
      );
      expect(
        (await call('Read', 'production/settings/ratio'))['value'],
        '9:16',
      );
      final text = await call('Create', 'production/canvas/nodes', {
        'type': 'text',
        'title': 'Notes',
        'content': 'Shared prompt',
      });
      expect(text['ok'], true, reason: '$text');
      final textId = text['id'] as String;
      expect(
        (await call(
          'Read',
          'production/canvas/nodes/$textId/content',
        ))['value'],
        'Shared prompt',
      );
      final created = await call('Create', 'production/clips', {
        'title': 'Shot',
        'prompt': 'Action',
        'inputs': [
          {
            'id': 'prompt1',
            'ref_type': 'node',
            'ref_id': textId,
            'role': 'prompt',
          },
        ],
      });
      expect(created['ok'], true, reason: '$created');
      expect(created['path'], 'production/clips/${created['id']}');
      expect(created.containsKey('episode_id'), false);
      final clip = await canvas.shots.getShot(created['id'] as String);
      expect(clip!.episodeId, '');
      expect(clip.inputs.single.isPrompt, true);
      final listing = await call('Read', 'production/clips?kind=video');
      expect((listing['entries'] as List).single['id'], clip.id);
      expect(
        (await call(
          'Read',
          'production/clips/${clip.id}/generations',
        ))['entries'],
        isEmpty,
      );
      expect(
        (await call('Create', 'production/clips', {
          'episode_id': 'fake',
        }))['ignored_fields'],
        contains('episode_id'),
      );
      expect(
        (await call('Read', 'production/clips?episode_id=fake'))['error'],
        isNotNull,
      );
      expect(
        (await db.screenplayDao.getSeasons(
          (await db.screenplayDao.getRoot())!.id,
        )),
        isEmpty,
      );
    },
  );

  test(
    'editing resource and Run create projects with nodes and removal cascades',
    () async {
      final created = await call('Create', 'production/canvas/nodes', {
        'type': 'editing',
        'title': 'Version',
      });
      expect(created['ok'], true, reason: '$created');
      expect(
        (await db.editingDao.get(created['ref_id'] as String))!.title,
        'Version',
      );
      final renamed = await run('editing', 'apply', {
        'id': created['ref_id'],
        'expected_revision': 0,
        'commands': [
          {'op': 'rename', 'title': 'Renamed project'},
        ],
      });
      expect(renamed['ok'], true, reason: '$renamed');
      final conflict = await run('editing', 'apply', {
        'id': 'other',
        'editing_id': created['ref_id'],
        'expected_revision': 1,
        'commands': [
          {'op': 'rename', 'title': 'Not applied'},
        ],
      });
      expect(conflict['error_code'], 'invalid_argument');
      final detail = await run('editing', 'read', {
        'id': created['ref_id'],
        'editing_id': created['ref_id'],
      });
      expect(detail['id'], created['ref_id']);
      expect(
        (await call(
          'Read',
          'production/canvas/nodes/${created['id']}',
        ))['title'],
        'Renamed project',
      );
      final result = await run('editing', 'create', {
        'title': 'Second',
        'ratio': '1:1',
      });
      expect(result['ok'], true, reason: '$result');
      final encoded = jsonEncode(result);
      expect(encoded, contains('node_id'));
      final nodes = await db.canvasDao.getNodesByCanvas(
        (await canvas.ensureCanvas('')).id,
      );
      expect(
        nodes.where((node) => node.type == canvasNodeTypeEditing),
        hasLength(2),
      );
      expect(
        (await call('Write', 'production/canvas', {
          'remove_types': ['editing'],
        }))['ok'],
        true,
      );
      expect(await db.editingDao.get(created['ref_id'] as String), isNull);
    },
  );

  test(
    'editing duplicate on canvas work creates an independent project and canvas node',
    () async {
      final created = await run('editing', 'create', {
        'title': 'Base Timeline',
        'ratio': '16:9',
      });
      expect(created['ok'], true, reason: '$created');
      final sourceId = created['editing_id'] as String;
      final sourceNodeId = created['node_id'] as String;

      final applied = await run('editing', 'apply', {
        'editing_id': sourceId,
        'expected_revision': created['revision'],
        'commands': [
          {'op': 'add_text_track', 'id': 'T2'},
          {
            'op': 'add_text',
            'id': 'wm',
            'track_id': 'T2',
            'start_frame': 0,
            'text': 'Brand',
          },
        ],
      });
      expect(applied['ok'], true, reason: '$applied');

      final duplicated = await run('editing', 'duplicate', {
        'editing_id': sourceId,
        'title': 'Variant Timeline',
      });
      expect(duplicated['ok'], true, reason: '$duplicated');
      final cloneId = duplicated['editing_id'] as String;
      final cloneNodeId = duplicated['node_id'] as String;
      expect(cloneId, isNot(sourceId));
      expect(cloneNodeId, isNot(sourceNodeId));
      expect(duplicated['node_path'], '/production/canvas/nodes/$cloneNodeId');
      expect(duplicated['source_editing_id'], sourceId);
      expect(duplicated['title'], 'Variant Timeline');

      final nodes = await db.canvasDao.getNodesByCanvas(
        (await canvas.ensureCanvas('')).id,
      );
      final editingNodes = nodes
          .where((node) => node.type == canvasNodeTypeEditing)
          .toList();
      expect(editingNodes, hasLength(2));
      expect(
        editingNodes.map((n) => n.refId),
        containsAll([sourceId, cloneId]),
      );

      final mutated = await run('editing', 'apply', {
        'editing_id': cloneId,
        'expected_revision': duplicated['revision'],
        'commands': [
          {'op': 'remove_clip', 'clip_id': 'wm'},
        ],
      });
      expect(mutated['ok'], true, reason: '$mutated');

      final sourceRead = await run('editing', 'read', {'editing_id': sourceId});
      final cloneRead = await run('editing', 'read', {'editing_id': cloneId});
      expect((sourceRead['clips'] as List).map((c) => c['id']), contains('wm'));
      expect(
        (cloneRead['clips'] as List).map((c) => c['id']),
        isNot(contains('wm')),
      );
    },
  );

  test(
    'canvas Run help and invalid subcommands route to the owning skill',
    () async {
      for (final command in ['production', 'styles', 'stagings']) {
        for (final result in [
          await run('help', command, {}),
          await run(command, '', {}),
          await run(command, 'unknown', {}),
        ]) {
          expect(
            result['content'],
            contains(command == 'stagings' ? '导演台' : '画布作品工具'),
          );
          expect(result['content'], isNot(contains('剧本工具使用规范')));
        }
      }
      expect((await run('help', '', {}))['content'], contains('画布作品工具'));
      expect(
        (await run('help', 'editing', {}))['content'],
        contains('媒体处理与剪辑'),
      );
      expect(
        (await run('production', 'models', {}))['content'],
        contains('Run providers models provider_id='),
      );
    },
  );

  test(
    'staging commands are available, subject generation is rejected',
    () async {
      final unknown = await run('stagings', 'not-a-staging-action', {});
      expect(unknown['content'], contains('unknown stagings command'));
      expect(unknown['content'], contains('导演台'));
      expect(unknown['content'], isNot(contains('剧本工具使用规范')));
      expect((await run('stagings', 'list', {}))['ok'], true);
      expect(
        (await run('characters', 'generate-avatar', {
          'character': 'fake',
          'prompt': 'portrait',
        }))['ok'],
        false,
      );
    },
  );
}

class _Images implements ImageTaskService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Audio implements AudioTaskService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Results implements ProductionResultService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
