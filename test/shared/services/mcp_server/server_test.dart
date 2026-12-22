// 职责: 验证本地 MCP 服务的 HTTP 契约、作品写入历史与关闭边界。
// 关联文件:
//   lib/shared/services/mcp_server/server_service.dart
//   lib/shared/services/mcp_server/work_access.dart
//   lib/shared/services/mcp_server/run_bindings.dart
//   lib/shared/services/mcp_server/run_result.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mcp_dart/mcp_dart.dart' as sdk;
import 'package:reveric/shared/agent/message.dart' show AudioBlock;
import 'package:reveric/shared/agent/tool_result.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/agent_skill.dart';
import 'package:reveric/shared/models/agent_skill_reference.dart';
import 'package:reveric/shared/models/mcp_server/config.dart';
import 'package:reveric/shared/models/mcp_server/runtime_state.dart';
import 'package:reveric/shared/providers/ai_providers.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/production_images.dart';
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/providers/video_tasks.dart';
import 'package:reveric/shared/services/ai/assets/certification.dart';
import 'package:reveric/shared/services/ai/image.dart';
import 'package:reveric/shared/services/mcp_server/run_bindings.dart';
import 'package:reveric/shared/services/mcp_server/run_result.dart';
import 'package:reveric/shared/services/mcp_server/server_service.dart';
import "package:reveric/shared/services/ai/tools.dart"
    show CrossWorkAccessException, SkillLoaderCallback;
import 'package:reveric/shared/services/mcp_server/work_access.dart';
import 'package:reveric/shared/services/novel_write.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/image_generate_orchestrator.dart';
import 'package:reveric/shared/services/production/image_service.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/working_overlay.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import '../../../helpers/novel_write_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  late AppDatabase app;
  late NovelWriteService novelWriteService;
  late McpWorkAccess workAccess;
  late McpServerService server;
  late HttpClient http;
  late SkillLoaderCallback loadSkill;
  late McpRunBindings bindings;
  late ProductionImageInvoke invoke;

  setUp(() async {
    final previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousHttpOverrides);
    temporary = await Directory.systemTemp.createTemp('reveric_mcp_server_');
    addTearDown(() => temporary.delete(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => temporary.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await RevericPaths.initialize();

    app = AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(app.close);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(app),
        appSettingsDatabaseProvider.overrideWithValue(app),
        // No live certification or plugin resume on the test transport.
        providerAssetServiceProvider.overrideWith((ref) {
          final assets = ProviderAssetService(
            database: app,
            references: ref.watch(referenceStorageServiceProvider),
            probe: ref.watch(mediaServiceProvider).probe,
          );
          ref.onDispose(assets.dispose);
          return assets;
        }),
        imageGenerationCallbackProvider.overrideWith(
          (ref, workId) =>
              (
                prompt, {
                model,
                options,
                size,
                quality,
                complexity,
              }) async => AiImageGenerationResult(
                assetId: 'fixture-$workId-${options?.preferredRatio}',
                localFilePath:
                    '${RevericPaths.fileWorkspaceRoot}/$workId/images/output.png',
              ),
        ),
        imageTaskServiceProvider.overrideWith((ref) {
          final results = ref.watch(productionResultServiceProvider);
          final service = ImageTaskService(
            database: app,
            images: ref.watch(imageLibraryServiceProvider),
            invoke: (id, provider, request, submitted, outputs, cancel) =>
                invoke(id, provider, request, submitted, outputs, cancel),
            beforeCreate: results.beforeCreate,
            beforeSubmit: results.beforeSubmit,
            recoverSources: results.recover,
          );
          addTearDown(service.shutdown);
          return service;
        }),
      ],
    );
    addTearDown(container.dispose);
    novelWriteService = buildNovelWriteService(app);
    workAccess = McpWorkAccess(
      database: app,
      novelWriteService: novelWriteService,
      mediaLibrary: () =>
          MediaLibraryService(app, MediaService(FfmpegRunner()), temporary),
    );
    bindings = McpRunBindings(container, workAccess);
    loadSkill = (name) async => name == 'continuity'
        ? const AgentSkillLoadResult(
            instructions: 'Check the timeline.',
            references: [
              AgentSkillReferenceFile(
                path: 'references/timeline.md',
                content: 'Track character ages.',
              ),
            ],
          )
        : null;
    server = McpServerService(
      runBindings: bindings,
      workAccess: workAccess,
      novelWriteService: novelWriteService,
      skillLoader: (name) => loadSkill(name),
      availableSkills: () => const [
        AgentSkillSummary(
          name: 'continuity',
          description: 'Check the timeline.',
        ),
      ],
    );
    addTearDown(server.close);
    http = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => http.close(force: true));
  });

  Future<Uri> start({
    bool allowLanAccess = false,
    McpServerAuthorization authorization = const McpServerAuthorization(),
  }) async {
    final port = await _freePort();
    await server.configure(
      McpServerSettings(
        enabled: true,
        port: port,
        allowLanAccess: allowLanAccess,
        authorization: authorization,
      ),
    );
    expect(
      server.state.status,
      McpServerStatus.running,
      reason: server.state.errorMessage,
    );
    return Uri.parse(server.state.endpointUrl!);
  }

  test('settings decode with loopback defaults and reject malformed data', () {
    for (final raw in [
      null,
      'invalid JSON',
      '{"enabled":true,"port":19527,"allowLanAccess":7}',
      '{"enabled":true,"port":1023}',
      '{"enabled":true,"port":65536}',
      '{"enabled":true,"port":19527,"authorization":{"enabled":true,"type":"api_key"}}',
      '{"enabled":true,"port":19527,"authorization":{"enabled":true,"type":"unknown","apiKey":"key"}}',
    ]) {
      final settings = McpServerSettings.decode(raw);
      expect(settings.enabled, isFalse);
      expect(settings.port, 19527);
      expect(settings.allowLanAccess, isFalse);
    }
    final settings = McpServerSettings.decode('{"enabled":true,"port":19530}');
    expect(settings.enabled, isTrue);
    expect(settings.port, 19530);
    expect(settings.allowLanAccess, isFalse);
    expect(settings.authorization.enabled, isFalse);
    expect(
      McpServerSettings.decode(settings.encode()).encode(),
      settings.encode(),
    );
  });

  test(
    'checks API keys on every request and closes sessions on revocation',
    () async {
      const initialKey = 'rv_mcp_first_key';
      const nextKey = 'rv_mcp_other_key';
      final url = await start(
        authorization: const McpServerAuthorization(
          enabled: true,
          apiKey: initialKey,
        ),
      );
      final anonymous = _Connection(http, url);
      final queryUrl = url.replace(queryParameters: {'api_key': initialKey});
      final query = _Connection(http, queryUrl);
      final header = _Connection(
        http,
        url.replace(queryParameters: {'api_key': 'ignored'}),
        requestHeaders: {'Authorization': 'Bearer $initialKey'},
      );
      await query.initialize();
      await header.initialize();
      final sseRequest = await http.getUrl(url);
      sseRequest.headers.set('Accept', 'text/event-stream');
      sseRequest.headers.set('Authorization', 'Bearer $initialKey');
      sseRequest.headers.set('MCP-Protocol-Version', _Connection._protocol);
      sseRequest.headers.set('MCP-Session-Id', header._sessionId!);
      final sseResponseFuture = sseRequest.close();

      expect(
        (await query.call('Read', {'path': '/works'}))['entries'],
        isEmpty,
      );
      expect(
        (await header.call('Read', {'path': '/works'}))['entries'],
        isEmpty,
      );

      expect(
        (await anonymous.request('POST')).statusCode,
        HttpStatus.forbidden,
      );
      expect(
        (await query.request(
          'POST',
          headers: {'Authorization': 'Bearer $nextKey'},
        )).statusCode,
        HttpStatus.forbidden,
      );
      final duplicateQuery = _Connection(
        http,
        url.replace(
          queryParameters: {
            'api_key': [initialKey, initialKey],
          },
        ),
      );
      expect(
        (await duplicateQuery.request('POST')).statusCode,
        HttpStatus.forbidden,
      );

      // Re-applying unchanged settings keeps active sessions intact.
      await server.configure(
        McpServerSettings(
          enabled: true,
          port: url.port,
          authorization: const McpServerAuthorization(
            enabled: true,
            apiKey: initialKey,
          ),
        ),
      );
      expect(server.state.activeSessionCount, 2);

      // Rotating the API key closes active sessions and open SSE streams.
      await server.configure(
        McpServerSettings(
          enabled: true,
          port: url.port,
          authorization: const McpServerAuthorization(
            enabled: true,
            apiKey: nextKey,
          ),
        ),
      );
      final sseResponse = await sseResponseFuture.timeout(
        const Duration(seconds: 5),
      );
      expect(sseResponse.statusCode, HttpStatus.ok);
      await sseResponse.drain<void>().timeout(const Duration(seconds: 5));
      expect(server.state.activeSessionCount, 0);
      expect((await query.request('POST')).statusCode, HttpStatus.forbidden);
      expect((await header.request('POST')).statusCode, HttpStatus.forbidden);
      final rotatedClient = _Connection(
        http,
        url,
        requestHeaders: {'Authorization': 'Bearer $nextKey'},
      );
      expect(
        (await rotatedClient.initialize())['serverInfo'],
        containsPair('name', 'reveric'),
      );
      expect(server.state.activeSessionCount, 1);

      // Disabling auth preserves authenticated sessions, while revoked sessions
      // remain closed and cannot be resumed with their old session ID.
      await server.configure(
        McpServerSettings(
          enabled: true,
          port: url.port,
          authorization: const McpServerAuthorization(apiKey: nextKey),
        ),
      );
      expect(server.state.activeSessionCount, 1);
      final revokedResume = await query.request(
        'POST',
        body: {
          'jsonrpc': '2.0',
          'id': 99,
          'method': 'tools/list',
          'params': const <String, Object?>{},
        },
      );
      expect(revokedResume.statusCode, HttpStatus.notFound);
      await anonymous.initialize();
      expect(server.state.activeSessionCount, 2);

      // Enabling auth closes existing unauthenticated sessions.
      await server.configure(
        McpServerSettings(
          enabled: true,
          port: url.port,
          authorization: const McpServerAuthorization(
            enabled: true,
            apiKey: nextKey,
          ),
        ),
      );
      expect(server.state.activeSessionCount, 0);
      expect(
        (await anonymous.request('POST')).statusCode,
        HttpStatus.forbidden,
      );
    },
  );

  test('initialize, list annotated tools and call tools', () async {
    final connection = _Connection(http, await start());
    await connection.initialize();
    expect(server.state.activeSessionCount, 1);
    final listing = await connection.rpc('tools/list');
    final tools = (listing['tools'] as List).cast<Map<String, dynamic>>();
    const readOnly = {
      'readOnlyHint': true,
      'destructiveHint': false,
      'idempotentHint': true,
      'openWorldHint': false,
    };
    const write = {
      'readOnlyHint': false,
      'destructiveHint': false,
      'idempotentHint': false,
      'openWorldHint': false,
    };
    expect(
      {for (final tool in tools) tool['name']: tool['annotations']},
      {
        for (final name in [
          'Read',
          'Glob',
          'Grep',
          'GraphSearch',
          'AgentSkill',
        ])
          name: readOnly,
        for (final name in ['Create', 'Edit', 'Replace']) name: write,
        'Run': {...write, 'openWorldHint': true, 'destructiveHint': true},
        'Write': {...write, 'idempotentHint': true},
        'Remove': {...write, 'destructiveHint': true, 'idempotentHint': true},
      },
    );
    expect(
      (await connection.call('Read', {'path': '/works'}))['entries'],
      isEmpty,
    );
    expect((await connection.call('Read', {'path': '/_schema'}))['ok'], isTrue);
    final skillResult = await connection.call('AgentSkill', {
      'name': 'continuity',
    });
    expect(skillResult['content'], contains('Check the timeline.'));
    expect(skillResult['content'], isNot(contains('references/timeline.md')));
    expect(
      (await connection.call('AgentSkill', {
        'name': 'continuity',
        'path': 'references/timeline.md',
      }))['content'],
      'Track character ages.',
    );
    expect(
      (await connection.call('Read', {
        'path': 'chapters',
      }, isError: true))['error_code'],
      'work_id_required',
    );
    final response = await connection.request('DELETE');
    expect(response.statusCode, HttpStatus.ok);
    expect(server.state.activeSessionCount, 0);
  });

  test(
    'Run help reflects available commands and requires explicit work scope',
    () async {
      final client = _Connection(http, await start());
      await client.initialize();
      final help = await client.call('Run', {'command': 'help'});
      for (final action in [
        'generate-image',
        'generate-video',
        'generate-audio',
        'images:',
        'audios:',
        'videos:',
      ]) {
        expect(help['output'], contains(action));
      }
      final fileHelp = await client.call('Run', {
        'command': 'help',
        'subcommand': 'files',
      });
      expect(fileHelp['output'], isNot(contains('view-image')));
      final reversed = await client.call('Run', {
        'command': 'files',
        'subcommand': 'help',
      });
      expect(reversed['ok'], isTrue);
      expect(
        (reversed['output'] as String).split('\n[exit:').first,
        (fileHelp['output'] as String).split('\n[exit:').first,
      );
      for (final (command, action) in [
        ('images', 'view'),
        ('audios', 'listen'),
        ('videos', 'watch'),
      ]) {
        final details = await client.call('Run', {
          'command': 'help',
          'subcommand': command,
        });
        expect(details['output'], contains(action));
        final missing = await client.call('Run', {
          'command': command,
          'subcommand': action,
        }, isError: true);
        expect(missing['error_code'], 'work_id_required');
      }
      for (final (command, action) in [
        ('assets', 'view-image'),
        ('files', 'view-image'),
        ('assets', 'inspect_audio'),
        ('ffmpeg', 'listen_audio'),
        ('ffmpeg', 'frames'),
      ]) {
        final denied = await client.call('Run', {
          'command': command,
          'subcommand': action,
          'work_id': 'work-a',
        }, isError: true);
        expect(denied['error_code'], 'permission_denied');
      }
      expect(fileHelp['output'], isNot(contains('remove')));
      for (final command in ['notify', 'mcp', 'debug']) {
        expect(help['output'], isNot(contains('  $command:')));
        final denied = await client.call('Run', {
          'command': command,
        }, isError: true);
        expect(denied['error_code'], 'unsupported');
      }
      final missing = await client.call('Run', {
        'command': 'operations',
        'subcommand': 'list',
      }, isError: true);
      expect(missing['error_code'], 'work_id_required');
      final mismatch = await client.call('Run', {
        'work_id': 'work-a',
        'command': 'assets',
        'subcommand': 'list',
        'options': {'work_id': 'work-b'},
      }, isError: true);
      expect(mismatch['error_code'], 'invalid_argument');
    },
  );

  test(
    'Run edits rules only in the selected work, without an open editor',
    () async {
      final client = _Connection(http, await start());
      await client.initialize();
      final a = await novelWriteService.createNovel(
        title: 'A',
        description: '',
      );
      final b = await novelWriteService.createNovel(
        title: 'B',
        description: '',
      );
      Future<Map<String, dynamic>> rules(String id, String action) =>
          client.call('Run', {
            'command': 'agent-rules',
            'subcommand': action,
            'work_id': id,
            if (action == 'create')
              'options': {'name': 'Narration', 'content': 'First person.'},
          });
      final created = await rules(a, 'create');
      expect(created['id'], isNotEmpty);
      expect((await rules(b, 'list'))['rules'], isEmpty);
      expect(
        (await rules(a, 'list'))['rules'],
        contains(containsPair('id', created['id'])),
      );
      final assets = await client.call('Run', {
        'work_id': a,
        'command': 'assets',
        'subcommand': 'list',
      });
      expect(assets['entries'], isA<List>());
    },
  );

  test(
    'Run images and files read work and external files without allowing removal',
    () async {
      final client = _Connection(http, await start());
      await client.initialize();
      final id = await novelWriteService.createNovel(
        title: 'Files',
        description: '',
      );
      final work = await Directory(
        '${RevericPaths.fileWorkspaceRoot}/$id',
      ).create(recursive: true);
      final image = await File(
        '${work.path}/海报.png',
      ).writeAsBytes(img.encodePng(img.Image(width: 12, height: 7)));
      Map<String, dynamic> args(String action, String path) => {
        'command': 'files',
        'subcommand': action,
        'work_id': id,
        'options': {'path': path},
      };
      final result = await client.rpc('tools/call', {
        'name': 'Run',
        'arguments': {
          'command': 'images',
          'subcommand': 'view',
          'work_id': id,
          'options': {'path': '海报.png'},
        },
      });
      final blocks = result['content'] as List;
      expect(blocks, hasLength(2), reason: '$result');
      expect(
        jsonDecode(blocks.first['text'] as String),
        result['structuredContent'],
      );
      expect(blocks.last['type'], 'image');
      expect(blocks.last['mimeType'], 'image/jpeg');
      final jpeg = img.decodeJpg(base64Decode(blocks.last['data'] as String))!;
      expect((jpeg.width, jpeg.height), (12, 7));
      expect(
        jsonEncode(result['structuredContent']),
        isNot(contains(blocks.last['data'])),
      );
      final outside = await File(
        '${temporary.path}/private.txt',
      ).writeAsString('private');
      final read = await client.call(
        'Run',
        args('read-text', outside.absolute.path),
      );
      expect(read['result']['text'], contains('private'));
      final listing = await client.call(
        'Run',
        args('list', '${temporary.absolute.path}/*.txt'),
      );
      expect(
        listing['result']['entries'],
        contains(containsPair('path', endsWith('/private.txt'))),
      );
      for (final input in [
        args('remove', outside.absolute.path),
        args('remove', '海报.png'),
        {
          'work_id': id,
          'command': 'operations',
          'subcommand': 'cancel',
          'options': {'task_id': 'other-task'},
        },
      ]) {
        final denied = await client.call('Run', input, isError: true);
        expect(denied['error_code'], 'permission_denied', reason: '$denied');
      }
      expect(await image.exists(), isTrue);
      expect(await outside.readAsString(), 'private');
    },
  );

  test(
    'Run uses prepared audio only and rejects a JSON-only attachment',
    () async {
      final payload = {
        'ok': true,
        'content_format': 'session_files_v1',
        'content': [
          {'type': 'audio', 'file_path': '/untrusted/path'},
        ],
      };
      final unprepared = await mcpRunResult(payload);
      expect(unprepared.isError, isTrue);
      expect(unprepared.content.whereType<sdk.AudioContent>(), isEmpty);
      final content = await mcpRunResult(
        StructuredToolResult(
          payload,
          content: const [
            AudioBlock(data: 'AQID', mimeType: 'audio/wav', durationMs: 1),
          ],
        ),
      );
      expect(content.isError, isFalse);
      final audio = content.content.whereType<sdk.AudioContent>().single;
      expect((audio.data, audio.mimeType), ('AQID', 'audio/wav'));
      expect(jsonEncode(content.structuredContent), isNot(contains('AQID')));
    },
  );

  test('Run generates an avatar for the selected character', () async {
    final client = _Connection(http, await start());
    await client.initialize();
    final workId = await novelWriteService.createNovel(
      title: 'Characters',
      description: '',
    );
    final lease = await workAccess.acquire(workId);
    try {
      final db = lease.service.database;
      await db
          .into(db.characterProfiles)
          .insert(CharacterProfilesCompanion.insert(id: 'hero', name: 'Hero'));
    } finally {
      await lease.release();
    }
    final result = await client
        .call('Run', {
          'work_id': workId,
          'command': 'characters',
          'subcommand': 'generate-avatar',
          'options': {'character': 'hero', 'prompt': 'ink portrait'},
        })
        .timeout(const Duration(seconds: 5));
    expect(result['asset_id'], 'fixture-$workId-1:1');
    expect(result['character_id'], 'hero');
  });

  Future<({String id, String clipId, String history})> createImageClip(
    _Connection client,
  ) async {
    await app
        .into(app.aiProviders)
        .insert(
          AiProvidersCompanion.insert(
            id: 'images',
            name: 'Images',
            type: 'openai',
            enabled: const Value(true),
            apiKey: const Value('fixture-secret'),
            imageModels: const Value(['gpt-image-2']),
          ),
        );
    final work = await client.call('Create', {
      'path': '/works',
      'fields': {'title': 'Generate', 'content_kind': 'canvas'},
    });
    final id = work['id'] as String;
    final clip = await client.call('Create', {
      'path': '${work['path']}/production/clips',
      'fields': {
        'kind': 'image',
        'provider_id': 'images',
        'model_id': 'gpt-image-2',
        'ratio': '1:1',
        'resolution': '2K',
        'prompt': 'A passing train',
        'title': 'Train',
      },
    });
    final clipId = clip['id'] as String;
    return (
      id: id,
      clipId: clipId,
      history: '${work['path']}/production/clips/$clipId/generations',
    );
  }

  test(
    'stateless SDK calls can submit and read a run before another client cancels it',
    () async {
      final url = await start();
      final setup = _Connection(http, url);
      await setup.initialize();
      final clip = await createImageClip(setup);
      await setup.request('DELETE');
      final stateless = sdk.McpClient(
        const sdk.Implementation(name: 'stateless-run', version: '1.0.0'),
      );
      addTearDown(stateless.close);
      await stateless.connect(sdk.StreamableHttpClientTransport(url));
      Future<Map<String, dynamic>> run(Map<String, dynamic> args) async {
        final result = await stateless
            .callTool(sdk.CallToolRequest(name: 'Run', arguments: args))
            .timeout(const Duration(seconds: 5));
        expect(result.isError, isFalse, reason: '${result.structuredContent}');
        return result.structuredContent!;
      }

      final started = Completer<void>();
      final cancelled = Completer<void>();
      invoke = (_, _, _, _, _, cancellation) async {
        cancellation.onCancel(cancelled.complete);
        started.complete();
        await cancelled.future.timeout(const Duration(seconds: 10));
        return const AiImageGenerationResult();
      };
      final receipt = await run({
        'command': 'production',
        'subcommand': 'generate-image',
        'work_id': clip.id,
        'options': {'clip_id': clip.clipId},
      });
      expect(receipt['background'], isTrue);
      expect(receipt['run_id'], isNotEmpty);
      await started.future.timeout(const Duration(seconds: 5));
      final operation = {
        'command': 'operations',
        'work_id': clip.id,
        'options': {'run_id': receipt['run_id']},
      };
      expect(
        (await run({...operation, 'subcommand': 'read'}))['status'],
        'running',
      );
      expect(server.state.activeSessionCount, 0);
      final client = _Connection(http, url);
      await client.initialize();
      final accepted = await client.call('Run', {
        ...operation,
        'subcommand': 'cancel',
      });
      expect(accepted['accepted'], isTrue);
      final done = await client.call('Run', {
        ...operation,
        'subcommand': 'wait',
      }, isError: true);
      expect(done['status'], 'cancelled');
      await cancelled.future.timeout(const Duration(seconds: 5));
    },
  );

  test(
    'Run production survives reconnect, port change, key rotation and listener restart within its work',
    () async {
      final url = await start();
      var client = _Connection(http, url);
      await client.initialize();
      final (:id, :clipId, :history) = await createImageClip(client);
      final providers = await client.call('Run', {
        'command': 'providers',
        'subcommand': 'list',
      });
      expect(providers['entries'], contains(containsPair('id', 'images')));
      expect(jsonEncode(providers), isNot(contains('fixture-secret')));
      expect(
        (await client.call('Read', {'path': history}))['entries'],
        isEmpty,
      );
      final started = Completer<String>();
      final finish = Completer<void>();
      invoke = (taskId, _, request, _, _, cancellation) async {
        started.complete(request.prompt);
        await finish.future.timeout(const Duration(seconds: 10));
        final file = await File(
          '${temporary.path}/generated.png',
        ).writeAsBytes(img.encodePng(img.Image(width: 8, height: 8)));
        return AiImageGenerationResult(localFilePath: file.path);
      };
      final receipt = await client
          .call('Run', {
            'command': 'production',
            'subcommand': 'generate-image',
            'work_id': id,
            'options': {'clip_id': clipId},
          })
          .timeout(const Duration(seconds: 5));
      Map<String, dynamic> operation(String action, String workId) => {
        'work_id': workId,
        'command': 'operations',
        'subcommand': action,
        'options': {'run_id': receipt['run_id']},
      };
      try {
        expect(receipt['background'], isTrue);
        expect(
          await started.future.timeout(const Duration(seconds: 5)),
          contains('A passing train'),
        );
        expect((await client.request('DELETE')).statusCode, HttpStatus.ok);
        expect(server.state.activeSessionCount, 0);
        client = _Connection(http, url);
        await client.initialize();
        final listed = await client.call('Run', {
          'command': 'operations',
          'subcommand': 'list',
          'work_id': id,
        });
        expect(
          listed['entries'],
          contains(containsPair('run_id', receipt['run_id'])),
        );
        final active = await client.call('Run', operation('read', id));
        expect(active['status'], 'running');
        expect(active['task_id'], isNotEmpty);
        final otherId = await novelWriteService.createNovel(
          title: 'Other',
          description: '',
        );
        final denied = await client.call(
          'Run',
          operation('cancel', otherId),
          isError: true,
        );
        expect(denied['error_code'], 'not_found');

        const first = McpServerAuthorization(enabled: true, apiKey: 'first');
        const next = McpServerAuthorization(enabled: true, apiKey: 'next');
        Future<_Connection> connect(
          Uri endpoint,
          McpServerAuthorization auth,
        ) async {
          final connection = _Connection(
            http,
            endpoint,
            requestHeaders: {'Authorization': 'Bearer ${auth.apiKey}'},
          );
          await connection.initialize();
          final resumed = await connection.call('Run', operation('read', id));
          expect(resumed['task_id'], active['task_id']);
          expect(resumed['status'], 'running');
          return connection;
        }

        final moved = await start(authorization: first);
        expect(moved.port, isNot(url.port));
        client = await connect(moved, first);
        await server.configure(
          McpServerSettings(
            enabled: true,
            port: moved.port,
            authorization: next,
          ),
        );
        expect((await client.request('POST')).statusCode, HttpStatus.forbidden);
        await connect(moved, next);
        await server.configure(const McpServerSettings());
        expect(server.state.status, McpServerStatus.stopped);
        client = await connect(await start(authorization: next), next);
      } finally {
        finish.complete();
      }
      final done = await client.call('Run', operation('wait', id));
      expect(done['status'], 'completed');
      final assetId = done['result']['result_asset_id'];
      expect(assetId, isNotEmpty);
      expect(done['result']['result_applied'], isTrue);
      expect((await app.assetDao.getAsset(assetId as String))?.novelId, id);
      final records = await client.call('Read', {'path': history});
      expect(
        records['entries'],
        contains(containsPair('result_asset_id', assetId)),
      );
      final otherCanvas = await client.call('Create', {
        'path': '/works',
        'fields': {'title': 'Other canvas', 'content_kind': 'canvas'},
      });
      for (final action in ['read', 'share']) {
        final denied = await client.call('Run', {
          'work_id': otherCanvas['id'],
          'command': 'assets',
          'subcommand': action,
          'options': {'id': assetId},
        }, isError: true);
        expect(denied['error_code'], 'not_found');
      }
      final viewImage = {
        'command': 'images',
        'subcommand': 'view',
        'options': {'asset_id': assetId},
      };
      final wrongWork = await client.call('Run', {
        ...viewImage,
        'work_id': otherCanvas['id'],
      }, isError: true);
      expect(wrongWork['error_code'], 'not_found');
      final viewed = await client.rpc('tools/call', {
        'name': 'Run',
        'arguments': {...viewImage, 'work_id': id},
      });
      expect(viewed['content'], contains(containsPair('type', 'image')));
    },
  );

  test(
    'work writes share the open database and isolate each history commit',
    () async {
      final connection = _Connection(http, await start());
      await connection.initialize();
      final work = await connection.call('Create', {
        'path': '/works',
        'fields': {'title': 'MCP test work', 'content_kind': 'novel'},
      });
      final workId = work['id'] as String;
      final workPath = work['path'] as String;
      final novel = (await app.novelDao.get(workId))!;
      final openDatabase = NovelContentDatabase(novel.contentDatabasePath!);
      addTearDown(openDatabase.close);
      final content = NovelContentService(openDatabase).forNovel(workId);
      final overlay = WorkingOverlayService(
        openDatabase,
        content,
        novelWriteService: novelWriteService,
        readNovel: app.novelDao.get,
      ).forNovel(workId);

      final borrowed = await workAccess.acquire(workId);
      expect(borrowed.service.database, same(openDatabase));
      await borrowed.release();

      final ids = <String>[];
      for (final name in ['First chapter', 'Second chapter']) {
        final id = await content.createChapter(
          siblingOrder: ids.length + 1,
          title: name,
        );
        ids.add(id);
        await content.updateChapterContent(
          chapterId: id,
          title: name,
          outline: '',
          content: 'Before editing.',
        );
      }
      final results = await Future.wait([
        for (final id in ids)
          connection.call('Edit', {
            'path': '$workPath/chapters/$id/content',
            'old_text': 'Before editing.',
            'new_text': 'After editing.',
          }),
      ]);
      expect(results.map((result) => result['work_id']), everyElement(workId));
      final editCommits = (await overlay.getChangeCommits())
          .where((commit) => commit.source == 'ai')
          .toList();
      expect(editCommits, hasLength(2));
      for (final commit in editCommits) {
        expect(
          await overlay.getChangeCommitItemsForCommit(commit.id),
          hasLength(1),
        );
        await overlay.rollbackCommit(commitId: commit.id);
      }
      final chapterPath = '$workPath/chapters/${ids.first}';
      expect(
        (await content.getChapterById(ids.first))?.content,
        'Before editing.',
      );
      expect(
        (await connection.call('Read', {
          'path': '$chapterPath/content',
        }))['value'],
        'Before editing.',
      );
      await connection.call('Write', {
        'path': workPath,
        'fields': {'title': 'Renamed work'},
      });
      expect((await app.novelDao.get(workId))?.title, 'Renamed work');
      final removed = await connection.call('Remove', {'path': chapterPath});
      expect(removed['removed'], isTrue);
      expect(await content.getChapterById(ids.first), isNull);
      final stored = await (openDatabase.select(
        openDatabase.chapters,
      )..where((row) => row.id.equals(ids.first))).getSingleOrNull();
      expect(stored, isNotNull);
      expect(stored!.deletedAt.isAfter(notDeletedSentinel), isTrue);
      expect(stored.content, 'Before editing.');
      expect(await content.getChapterById(ids.last), isNotNull);
    },
  );

  test('canvas imports external images into the selected work', () async {
    final connection = _Connection(http, await start());
    await connection.initialize();
    final work = await connection.call('Create', {
      'path': '/works',
      'fields': {'title': 'MCP test canvas', 'content_kind': 'canvas'},
    });
    final novel = (await app.novelDao.get(work['id'] as String))!;
    final openDatabase = NovelContentDatabase(novel.contentDatabasePath!);
    addTearDown(openDatabase.close);
    final nodesPath = '${work['path']}/production/canvas/nodes';

    final text = await connection.call('Create', {
      'path': nodesPath,
      'fields': {'type': 'text', 'title': 'Notes', 'content': 'Before'},
    });
    final editing = await connection.call('Create', {
      'path': nodesPath,
      'fields': {'type': 'editing', 'title': 'Sequence'},
    });
    final textId = text['id'] as String;
    final editingId = editing['id'] as String;
    expect(
      (await openDatabase.canvasDao.getNodeById(editingId))?.editingId,
      isNotEmpty,
    );

    Future<List> list(String command) async =>
        (await connection.call('Run', {
              'work_id': work['id'],
              'command': command,
              'subcommand': 'list',
            }))['entries']
            as List;
    expect(await list('editing'), contains(containsPair('title', 'Sequence')));
    expect(await list('styles'), isNotEmpty);
    final stage = await connection.call('Run', {
      'work_id': work['id'],
      'command': 'stagings',
      'subcommand': 'create',
      'options': {'title': 'On set'},
    });
    expect(await list('stagings'), contains(containsPair('id', stage['id'])));
    Future<Map<String, dynamic>> readStage(
      String action, [
      String? collection,
    ]) => connection.call('Run', {
      'work_id': work['id'],
      'command': 'stagings',
      'subcommand': action,
      'options': {'id': stage['id'], 'collection': ?collection},
    });
    final overview = await readStage('read');
    expect(overview, isNot(contains('document')));
    expect(overview['default_camera_id'], stage['default_camera_id']);
    final cameras = await readStage('read-collection', 'cameras');
    expect(cameras['entries'], overview['cameras']);
    final light = await readStage('read-object', 'light');
    expect(light['data'], contains('ambient_intensity'));

    final contentPath = '$nodesPath/$textId/content';
    await connection.call('Edit', {
      'path': contentPath,
      'old_text': 'Before',
      'new_text': 'After editing',
    });
    expect(
      (await openDatabase.canvasDao.getNodeById(textId))?.content,
      'After editing',
    );
    await connection.call('Write', {
      'path': contentPath,
      'value': 'After writing',
    });
    expect(
      (await connection.call('Read', {'path': contentPath}))['value'],
      'After writing',
    );
    final bytes = img.encodePng(img.Image(width: 12, height: 7));
    final external = await File(
      '${temporary.path}/外部素材.png',
    ).writeAsBytes(bytes);
    final media = await connection.call('Create', {
      'path': nodesPath,
      'fields': {'type': 'media', 'path': external.absolute.path},
    });
    final asset = (await app.assetDao.getAsset(media['ref_id'] as String))!;
    expect(asset.novelId, work['id']);
    expect(asset.path, startsWith('file_workspaces/${work['id']}/'));
    expect(await File('${temporary.path}/${asset.path}').readAsBytes(), bytes);
    expect(await external.readAsBytes(), bytes);
  });

  test(
    'stable SDK clients connect and call without a legacy session',
    () async {
      final client = sdk.McpClient(
        const sdk.Implementation(name: 'sdk-fixture', version: '1.0.0'),
      );
      addTearDown(client.close);
      await client.connect(sdk.StreamableHttpClientTransport(await start()));
      expect(server.state.activeSessionCount, 0);
      final listing = await client.listTools();
      expect(listing.tools.map((tool) => tool.name), contains('Read'));
      final read = await client.callTool(
        sdk.CallToolRequest(name: 'Read', arguments: {'path': '/works'}),
      );
      expect(read.isError, isFalse);
      expect(read.structuredContent?['entries'], isEmpty);
    },
  );

  test(
    'reports occupied ports, validates Host and Origin and clears sessions on rebind',
    () async {
      final occupied = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(occupied.close);
      await server.configure(
        McpServerSettings(enabled: true, port: occupied.port),
      );
      expect(server.state.status, McpServerStatus.error);
      expect(server.state.errorMessage, isNotEmpty);

      final connection = _Connection(http, await start());
      await connection.initialize();
      final blockedHost = await connection.request(
        'POST',
        headers: {'Host': 'unrelated.invalid:${connection.url.port}'},
      );
      expect(blockedHost.statusCode, HttpStatus.forbidden);
      final blockedOrigin = await connection.request(
        'POST',
        headers: {'Origin': 'https://unrelated.invalid'},
      );
      expect(blockedOrigin.statusCode, HttpStatus.forbidden);
      final blockedPort = await connection.request(
        'POST',
        headers: {'Origin': 'http://127.0.0.1:${connection.url.port + 1}'},
      );
      expect(blockedPort.statusCode, HttpStatus.forbidden);

      final ipv4 = await NetworkInterface.list(type: InternetAddressType.IPv4);
      final address = ipv4
          .expand((interface) => interface.addresses)
          .firstOrNull;
      await server.configure(
        McpServerSettings(
          enabled: true,
          port: connection.url.port,
          allowLanAccess: true,
        ),
      );
      expect(server.state.status, McpServerStatus.running);
      expect(server.state.activeSessionCount, 0);
      if (address != null) {
        final lan = _Connection(
          http,
          connection.url.replace(host: address.address),
        );
        await lan.initialize();
        expect(server.state.activeSessionCount, 1);
      }
      await server.configure(
        McpServerSettings(enabled: true, port: connection.url.port),
      );
      expect(server.state.activeSessionCount, 0);
      if (address != null) {
        final lan = _Connection(
          http,
          connection.url.replace(host: address.address),
        );
        await expectLater(lan.request('POST'), throwsA(isA<SocketException>()));
      }
      await server.configure(const McpServerSettings());
      expect(server.state.status, McpServerStatus.stopped);
    },
  );

  test('reconfiguration waits for already accepted requests', () async {
    final connection = _Connection(http, await start());
    await connection.initialize();
    final entered = Completer<void>();
    final release = Completer<void>();
    loadSkill = (_) async {
      entered.complete();
      await release.future;
      return null;
    };
    final request = connection.call('AgentSkill', {'name': 'continuity'});
    final completed = request.then<void>((_) {}, onError: (Object _) {});
    await entered.future.timeout(const Duration(seconds: 5));
    var stopped = false;
    final stop = server
        .configure(const McpServerSettings())
        .then((_) => stopped = true);
    await Future<void>.delayed(Duration.zero);
    expect(stopped, isFalse);
    release.complete();
    await stop;
    await completed;
    expect(server.state.status, McpServerStatus.stopped);
  });

  test('LAN access accepts a hostname and origin from the client', () async {
    final url = await start(allowLanAccess: true);
    final connection = _Connection(http, url);
    final response = await connection.request(
      'OPTIONS',
      headers: {
        'Host': 'reveric.local:${url.port}',
        'Origin': 'http://client.local',
      },
    );
    expect(response.statusCode, HttpStatus.ok);
  });

  test('LAN addresses refresh without closing existing sessions', () async {
    var addresses = ['192.0.2.10'];
    final lanServer = McpServerService(
      runBindings: bindings,
      workAccess: workAccess,
      novelWriteService: novelWriteService,
      skillLoader: (name) => loadSkill(name),
      availableSkills: () => const [],
      readLanAddresses: () async => addresses,
      lanRefreshInterval: const Duration(milliseconds: 20),
    );
    addTearDown(lanServer.close);
    final port = await _freePort();
    await lanServer.configure(
      McpServerSettings(enabled: true, port: port, allowLanAccess: true),
    );
    final initial = await lanServer.states
        .firstWhere((state) => state.lanAddresses.contains('192.0.2.10'))
        .timeout(const Duration(seconds: 2));
    expect(initial.lanEndpointUrls, ['http://192.0.2.10:$port/mcp']);
    final client = _Connection(http, Uri.parse(initial.endpointUrl!));
    await client.initialize();

    addresses = ['192.0.2.11', '198.51.100.20'];
    final refreshed = await lanServer.states
        .firstWhere((state) => state.lanAddresses.contains('192.0.2.11'))
        .timeout(const Duration(seconds: 2));
    expect(refreshed.lanEndpointUrls, [
      'http://192.0.2.11:$port/mcp',
      'http://198.51.100.20:$port/mcp',
    ]);
    expect(refreshed.activeSessionCount, 1);
    expect((await client.call('Read', {'path': '/works'}))['entries'], isEmpty);

    await lanServer.configure(McpServerSettings(enabled: true, port: port));
    expect(lanServer.state.lanEndpointUrls, isEmpty);
    expect(lanServer.state.activeSessionCount, 0);
  });

  test(
    'work closure waits for borrows and rejects new ones until complete',
    () async {
      final id = await novelWriteService.createNovel(
        title: 'Closing work',
        description: '',
      );
      final novel = (await app.novelDao.get(id))!;
      final lease = await workAccess.acquire(id);
      final closing = Completer<void>();
      final canFinish = Completer<void>();
      final pending = workAccess.whileWorkClosed(id, () async {
        closing.complete();
        await canFinish.future;
      });
      final blocked = throwsA(isA<CrossWorkAccessException>());
      await expectLater(workAccess.acquire(id), blocked);
      expect(closing.isCompleted, isFalse);
      await lease.release();
      await closing.future;
      expect(
        NovelContentDatabase.isCachedForTesting(novel.contentDatabasePath!),
        isFalse,
      );
      await expectLater(workAccess.acquire(id), blocked);
      canFinish.complete();
      await pending;
      await (await workAccess.acquire(id)).release();
    },
  );
}

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

class _Connection {
  _Connection(this.http, this.url, {this.requestHeaders = const {}});

  final HttpClient http;
  final Uri url;
  final Map<String, String> requestHeaders;
  int _requestId = 0;
  String? _sessionId;

  static const _protocol = '2025-11-25';

  Future<Map<String, dynamic>> initialize() => rpc('initialize', {
    'protocolVersion': _protocol,
    'capabilities': <String, dynamic>{},
    'clientInfo': {'name': 'reveric-test', 'version': '1.0.0'},
  });

  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> args, {
    bool isError = false,
  }) async {
    final result = await rpc('tools/call', {'name': name, 'arguments': args});
    expect(result['isError'] ?? false, isError, reason: '$name: $result');
    return result['structuredContent'] as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> rpc(
    String method, [
    Map<String, dynamic>? params,
  ]) async {
    final response = await request(
      'POST',
      body: {
        'jsonrpc': '2.0',
        'id': ++_requestId,
        'method': method,
        'params': ?params,
      },
    );
    final raw = await utf8.decoder.bind(response).join();
    expect(response.statusCode, HttpStatus.ok, reason: raw);
    _sessionId ??= response.headers.value('mcp-session-id');
    if (method == 'initialize') {
      expect(_sessionId, isNotEmpty);
      final initialized = await request(
        'POST',
        body: {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
      );
      expect(initialized.statusCode, HttpStatus.accepted);
      await initialized.drain<void>();
    }
    final payload = jsonDecode(raw) as Map<String, dynamic>;
    expect(payload['error'], isNull, reason: raw);
    return payload['result'] as Map<String, dynamic>;
  }

  Future<HttpClientResponse> request(
    String method, {
    Map<String, dynamic>? body,
    Map<String, String> headers = const {},
  }) async {
    final request = await http.openUrl(method, url);
    request.headers.set(
      HttpHeaders.acceptHeader,
      'application/json, text/event-stream',
    );
    request.headers.set('MCP-Protocol-Version', _protocol);
    if (_sessionId case final session?) {
      request.headers.set('MCP-Session-Id', session);
    }
    for (final entry in {...requestHeaders, ...headers}.entries) {
      request.headers.set(entry.key, entry.value);
    }
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close();
    if (body == null) {
      await response.drain<void>();
    }
    return response;
  }
}
