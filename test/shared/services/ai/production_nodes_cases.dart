// 职责: 验证视频处理和转写的素材归属、审批、派生产物、取消与恢复。
// 关联文件:
//   lib/shared/services/ai/media/nodes.dart
//   lib/shared/services/production/video_tool_orchestrator.dart
//   lib/shared/services/ai/tools_run.dart
//   lib/shared/services/production/transcription_service.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/object_storage_config.dart';
import 'package:reveric/shared/services/object_storage/service.dart';
import 'package:reveric/shared/services/production/transcription_service.dart';
import 'package:reveric/shared/agent/tool_approval.dart';
import 'package:reveric/shared/database/app_database.dart' as app;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/models/transcription/result.dart';
import 'package:reveric/shared/models/tool_permission.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/services/production/video_tool_orchestrator.dart';
import 'package:reveric/shared/services/ai/media/production.dart';
import 'package:reveric/shared/services/ai/tool_operations.dart';
import 'package:reveric/shared/services/ai/tools.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/production/audio_service.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/image_service.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/result_service.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/services/tool_permission_gate.dart';
import 'package:reveric/shared/services/tool_permissions.dart';
import 'package:reveric/shared/services/working_overlay.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import '../../../helpers/novel_write_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NovelContentDatabase db;
  late app.AppDatabase appDb;
  late Directory root;
  late _Canvas canvas;
  late CanvasNode node;
  late String episode;
  late _Runner runner;
  late ToolOperationManager operations;
  late ToolOperationRegistry registry;
  late ToolPermissionService permissions;
  late AiToolApprovalController approvals;
  late AiToolManager tools;
  late http.Client Function(AiProvider) transcriptionTransport;
  late http.Client Function() storageTransport;
  late ObjectStorageService storage;
  late TranscriptionService transcription;
  final context = ToolExecutionContext(
    sessionId: 'owner',
    sourceTurnId: 'turn',
  );

  Future<void> asset(String id, {String work = 'work'}) async {
    final path = 'file_workspaces/$work/videos/$id.mp4';
    final file = File('${root.path}/$path');
    await file.parent.create(recursive: true);
    await file.writeAsString(id);
    await appDb.assetDao.insertAsset(
      app.AssetsCompanion.insert(
        id: id,
        type: 'video',
        name: Value(id),
        path: Value(path),
        novelId: Value(work),
        purpose: 'general',
        content: const Value(VideoAssetContent(mimeType: 'video/mp4')),
      ),
    );
  }

  /// 除截帧外的媒体处理固定后台执行；默认等待同一 run 结束，[wait] 为 false 时返回提交回执。
  Future<Map<String, dynamic>> run(
    String action, [
    Map<String, dynamic> options = const {},
    bool wait = true,
  ]) async {
    final response = await tools.executeTool(
      name: 'Run',
      callId: 'call-$action',
      context: context,
      input: {
        'command': 'production',
        'subcommand': action,
        'options': {'node_id': node.id, ...options},
      },
    );
    final runId = response['run_id'];
    if (!wait || runId is! String || response['background'] != true) {
      return response;
    }
    return operations.wait(runId, context);
  }

  Future<Map<String, dynamic>> createMedia(String path, {String? content}) =>
      tools.executeTool(
        name: 'Create',
        callId: 'call-import-media',
        context: context,
        input: {
          'path': 'episodes/$episode/production/canvas/nodes',
          'fields': {'type': 'media', 'path': path, 'content': ?content},
        },
      );

  setUp(() async {
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    appDb = app.AppDatabase.forTest(NativeDatabase.memory());
    root = await Directory.systemTemp.createTemp('production-nodes-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => root.path);
    await RevericPaths.initialize();
    episode = (await ScreenplayService(db).createInitialStructure()).episodeId;
    runner = _Runner();
    canvas = _Canvas(
      StoryboardService(db),
      MediaLibraryService(appDb, MediaService(runner), root),
      'work',
    );
    await asset('source');
    final entry = await canvas.ensureCanvas(episode);
    node = await canvas.addMedia(entry.id, 'source');
    await appDb
        .into(appDb.novels)
        .insert(
          app.NovelsCompanion.insert(
            id: 'work',
            title: 'Work',
            description: '',
          ),
        );
    await appDb
        .into(appDb.aiChatSessions)
        .insert(
          app.AiChatSessionsCompanion.insert(id: 'owner', novelId: 'work'),
        );
    permissions = ToolPermissionService(
      appDb,
      episodeExists: (work, id) async =>
          work == 'work' && await db.screenplayDao.getEpisode(id) != null,
    );
    await permissions.setRule(
      'files.read',
      const ToolPermissionScope.global(),
      ToolPermissionDecision.allow,
    );
    approvals = AiToolApprovalController();
    registry = ToolOperationRegistry();
    operations = ToolOperationManager(
      ownerSessionId: 'owner',
      registry: registry,
      gate: () => ToolPermissionGate(permissions, approvals, enabled: true),
      onChanged: (_) {},
      onRecord: (_) {},
    );
    transcriptionTransport = (_) =>
        throw StateError('Unexpected transcription');
    storageTransport = () => throw StateError('Unexpected storage request');
    storage = ObjectStorageService(
      database: appDb,
      client: () => storageTransport(),
    );
    transcription = TranscriptionService(
      database: appDb,
      library: canvas.library,
      storage: storage,
      canvasForWork: (_) async => canvas,
      pollDelay: Duration.zero,
      createClient: (provider) => transcriptionTransport(provider),
    );
    final content = NovelContentService(db);
    tools = AiToolManager(
      content,
      workingOverlayService: WorkingOverlayService(
        db,
        content,
        novelWriteService: buildNovelWriteService(appDb),
        readNovel: appDb.novelDao.get,
      ),
      contentKind: 'screenplay',
      sessionId: 'owner',
      workId: 'work',
      operationHost: ToolOperationHost(
        operations,
        production: () async => ProductionToolHost(
          canvas: canvas,
          images: _Images(),
          audio: _Audio(),
          transcription: transcription,
          video: () => throw StateError('No remote generation'),
          results: ProductionResultService(appDb, (_) async => canvas),
        ),
      ),
    )..registerAllTools();
  });

  tearDown(() async {
    transcription.dispose();
    tools.dispose();
    operations.dispose();
    registry.dispose();
    approvals.dispose();
    await db.close();
    await appDb.close();
    await root.delete(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
  });

  test(
    'Bob scene preflight preserves storage errors in the background result',
    () async {
      const channel = MethodChannel('ai.reveric.director/storage');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      for (final code in ['storage_full', 'storage_probe_failed']) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (code == 'storage_probe_failed') {
            throw PlatformException(code: code);
          }
          return 0;
        });
        final started = await tools.executeTool(
          name: 'Run',
          callId: 'scene-$code',
          context: context,
          input: {
            'command': 'stagings',
            'subcommand': 'scene-render',
            'options': {
              'name': 'Ball',
              'source': 'ball=sphere(1)',
              'episode_id': episode,
            },
          },
        );
        expect(started['run_id'], isA<String>(), reason: jsonEncode(started));
        final result = await operations.wait(
          started['run_id'] as String,
          context,
        );
        expect(result['status'], 'failed', reason: jsonEncode(result));
        expect(result['error_code'], code);
        expect(result['result']['error_code'], code);
        expect(result['progress']['stage'], 'preparing');
      }
    },
  );

  test(
    'canvas edits can commit while an external media import awaits approval',
    () async {
      await permissions.setRule(
        'files.read',
        const ToolPermissionScope.global(),
        ToolPermissionDecision.ask,
      );
      final file = File.fromUri(root.uri.resolve('external.mp4'));
      await file.writeAsString('external video');
      final waiting = approvals.stream
          .firstWhere((pending) => pending.isNotEmpty)
          .timeout(const Duration(seconds: 5));
      final importing = createMedia(file.path);
      final approval = (await waiting).single;
      final editing = canvas.addText(
        node.canvasId,
        title: 'While approval is pending',
      );
      try {
        final text = await editing.timeout(
          const Duration(seconds: 5),
          onTimeout: () => fail('Canvas edit is blocked by file approval'),
        );
        expect(await db.canvasDao.getNodeById(text.id), isNotNull);
        expect(approvals.pending, [approval]);
      } finally {
        await approvals.resolve(approval, allow: true);
        await importing;
        await editing;
      }
      final result = await importing;
      expect(result['ok'], true, reason: '$result');
      final media = await canvas.requireNode(result['id'] as String);
      expect(media.canvasId, node.canvasId);
      final imported = await canvas.requireAsset(media.mediaAssetId!);
      expect(
        await File(canvas.library.resolve(imported)).readAsString(),
        'external video',
      );
    },
  );

  test(
    'invalid media node fields are rejected before reading the file',
    () async {
      final result = await createMedia(
        'file_workspaces/work/videos/source.mp4',
        content: 'Only text nodes accept content',
      );
      expect(result['ok'], false, reason: '$result');
      expect(runner.probes, 0);
      expect(await db.canvasDao.getNodesByCanvas(node.canvasId), hasLength(1));
    },
  );

  test(
    'four video commands create persistent nodes and real derived edges without changing the source',
    () async {
      for (final entry in [
        ('capture-frame', {'position': 'first'}),
        ('capture-frame', {'position': 'last'}),
        ('capture-frame', {'position': 'at', 'at_ms': 1499}),
        ('separate-audio', <String, dynamic>{}),
        ('mute-video', <String, dynamic>{}),
        ('trim-video', {'start_ms': 0, 'end_ms': 1500}),
      ]) {
        final response = await run(entry.$1, entry.$2);
        expect(response['ok'], true, reason: '$response');
        final result = response['result'] as Map;
        expect(result['source_asset_id'], 'source');
        expect(result['source_node_id'], node.id);
        final output = (result['outputs'] as List).single as Map;
        expect(
          output['node_path'],
          '/episodes/$episode/production/canvas/nodes/${output['node_id']}',
        );
        final saved = await canvas.requireNode(output['node_id'] as String);
        expect(saved.canvasId, node.canvasId);
        expect(saved.mediaAssetId, output['asset_id']);
        expect(
          await File('${root.path}/${output['file_path']}').exists(),
          true,
        );
        final edges = await db.select(db.canvasEdges).get();
        expect(
          edges.where(
            (e) =>
                e.sourceNodeId == node.id &&
                e.targetNodeId == saved.id &&
                e.type == 'derived_output',
          ),
          hasLength(1),
        );
        expect((await canvas.requireNode(node.id)).mediaAssetId, 'source');
      }
      expect(
        await File(
          '${root.path}/file_workspaces/work/videos/source.mp4',
        ).readAsString(),
        'source',
      );
    },
  );

  group('work-scoped transcription', () {
    const model = 'sample/transcription';
    late TranscriptionAccess access;
    late TranscriptionPreview preview;
    Matcher failure(String code) => throwsA(
      isA<TranscriptionException>().having((e) => e.code, 'code', code),
    );

    setUp(() async {
      await appDb.aiProviderDao.upsert(
        aiProviderBuiltinById('openai')!.copyWith(
          type: 'openrouter',
          enabled: true,
          apiKey: 'fixture',
          asrModels: const [model],
        ),
      );
      access = transcription.forWork(localWorkRef('work'));
      preview = await access.queries.preview(
        node.id,
        nodeScope: true,
        providerId: 'openai',
        modelId: model,
      );
    });

    test(
      'same ids in another source or work cannot reuse an approval',
      () async {
        expect(
          () => transcription.forWork((
            source: (sourceId: 'remote'),
            workId: 'work',
          )),
          failure('work_mismatch'),
        );
        final other = transcription.forWork(localWorkRef('other'));
        await expectLater(
          other.queries.preview(
            node.id,
            nodeScope: true,
            providerId: 'openai',
            modelId: model,
          ),
          failure('work_mismatch'),
        );
        await expectLater(
          other.commands.submit(
            preview,
            cancellation: AgentCancellationController().token,
          ),
          failure('invalid_reference'),
        );
        expect(runner.probes, 0);
      },
    );

    test('missing files have a domain error before showing approval', () async {
      await (appDb.update(
        appDb.assets,
      )..where((row) => row.id.equals('source'))).write(
        const app.AssetsCompanion(
          path: Value('file_workspaces/work/videos/missing.mp4'),
        ),
      );
      await expectLater(
        access.queries.preview(
          node.id,
          nodeScope: true,
          providerId: 'openai',
          modelId: model,
        ),
        failure('file_unavailable'),
      );
      expect(runner.probes, 0);
    });

    test(
      'a replaced resource cannot reuse an approval for the same asset id',
      () async {
        await (appDb.update(appDb.assets)
              ..where((row) => row.id.equals('source')))
            .write(const app.AssetsCompanion(sha256: Value('changed-version')));
        await expectLater(
          access.commands.submit(
            preview,
            cancellation: AgentCancellationController().token,
          ),
          failure('conflict'),
        );
        expect(runner.probes, 0);
      },
    );

    test('a change of owner during preparation prevents any upload', () async {
      runner.encode = (args, _) async {
        await (appDb.update(appDb.assets)
              ..where((row) => row.id.equals('source')))
            .write(const app.AssetsCompanion(novelId: Value('other')));
        await File(args.last).writeAsString('prepared');
        return '';
      };
      await expectLater(
        access.commands.submit(
          preview,
          cancellation: AgentCancellationController().token,
        ),
        failure('invalid_asset'),
      );
      expect(await appDb.select(appDb.generationTasks).get(), isEmpty);
    });

    test(
      'cancellation after registration but before HTTP is not an unknown submission',
      () async {
        final controller = AgentCancellationController();
        late String taskId;
        await expectLater(
          access.commands.submit(
            preview,
            cancellation: controller.token,
            onTask: (id) {
              taskId = id;
              controller.cancel();
            },
          ),
          failure('cancelled'),
        );
        final task = await access.queries.task(taskId);
        expect(task?.status, app.GenerationTaskStatus.cancelled);
        final request = task!.requestJson as app.TranscriptionGenerationRequest;
        expect(request.canvasId, node.canvasId);
        expect(request.episodeId, episode);
        expect(request.assetVersion, preview.source.resource.version);
        final other = transcription.forWork(localWorkRef('other'));
        expect(await other.queries.task(taskId), isNull);
      },
    );

    test(
      'recovery ignores an active submission and only replays its original target',
      () async {
        final started = Completer<void>();
        final finish = Completer<void>();
        transcriptionTransport = (_) => MockClient((request) async {
          started.complete();
          await finish.future;
          return http.Response(
            '{"text":"hello","segments":[{"start":0.1,"end":0.4,"text":"hello"}]}',
            200,
          );
        });
        final pending = access.commands.submit(
          preview,
          cancellation: AgentCancellationController().token,
        );
        await started.future.timeout(const Duration(seconds: 5));
        try {
          await transcription.recover();
        } finally {
          finish.complete();
        }
        final output = await pending;
        final host = await tools.operationHost!.production!();
        final interrupted = <String, dynamic>{
          'kind': 'production.transcribe',
          'work_id': 'work',
          'task_id': output.taskId,
          'status': 'interrupted',
          'target_path':
              '/episodes/$episode/production/canvas/nodes/${node.id}',
        };
        final replay = await host.transcriptionOperation(interrupted);
        expect(replay['status'], 'completed');
        expect(replay['result']['node_id'], output.nodeId);
        for (final target in [
          '/episodes/other/production/canvas/nodes/${node.id}',
          '/episodes/$episode/production/canvas/nodes/other',
        ]) {
          final wrong = {...interrupted, 'target_path': target};
          expect(await host.transcriptionOperation(wrong), wrong);
        }
        expect(await db.select(db.canvasEdges).get(), hasLength(1));
      },
    );

    test(
      'a late result cannot attach to a node moved to another canvas',
      () async {
        final second = await ScreenplayService(db).createEpisode(
          seasonId: (await db.screenplayDao.getEpisode(episode))!.seasonId,
        );
        final other = await canvas.ensureCanvas(second);
        transcriptionTransport = (_) => MockClient((request) async {
          await db.canvasDao.updateActiveNodeFields(
            node.id,
            CanvasNodesCompanion(canvasId: Value(other.id)),
          );
          return http.Response(
            '{"text":"hello","segments":[{"start":0.1,"end":0.4,"text":"hello"}]}',
            200,
          );
        });
        await expectLater(
          access.commands.submit(
            preview,
            cancellation: AgentCancellationController().token,
          ),
          failure('request_conflict'),
        );
        expect(await db.select(db.canvasEdges).get(), isEmpty);
        final task = (await appDb.select(appDb.generationTasks).get()).single;
        expect(task.status, app.GenerationTaskStatus.failed);
        expect(await File('${root.path}/${task.path}').exists(), isTrue);
      },
    );

    for (final workId in ['work', 'other']) {
      test(
        'legacy saving receipt for $workId verifies the recovered canvas',
        () async {
          const id = 'legacy';
          final path = 'file_workspaces/$workId/transcriptions/$id.json';
          final file = File('${root.path}/$path');
          await file.parent.create(recursive: true);
          await file.writeAsString('{"text":"existing","segments":[]}');
          await appDb.generationTaskDao.create(
            app.GenerationTasksCompanion.insert(
              id: id,
              kind: app.GenerationKind.transcription,
              novelId: workId,
              sourceType: 'transcription',
              sourceId: node.id,
              providerId: 'openai',
              providerType: 'openrouter',
              modelId: model,
              path: Value(path),
              status: app.GenerationTaskStatus.saving,
              requestJson: app.TranscriptionGenerationRequest(
                modelId: model,
                nodeId: node.id,
                assetId: 'source',
                audioOffsetUs: 0,
                channelFingerprint: 'legacy',
              ),
            ),
          );
          await transcription.recover();
          final task = await appDb.generationTaskDao
              .watchTask(id)
              .firstWhere((row) => row?.status.isTerminal == true)
              .timeout(const Duration(seconds: 5));
          if (workId == 'work') {
            expect(task?.status, app.GenerationTaskStatus.completed);
            expect(await db.select(db.canvasEdges).get(), hasLength(1));
          } else {
            expect(task?.errorCode, 'work_mismatch');
            expect(await db.select(db.canvasEdges).get(), isEmpty);
          }
        },
      );
    }
  });

  test(
    'canvas transcription uses the requested model and restores its video offset',
    () async {
      await permissions.setRule(
        'media.transcribe',
        const ToolPermissionScope.global(),
        ToolPermissionDecision.allow,
      );
      const modelId = 'sample/transcribe-from-provider';
      await appDb.aiProviderDao.upsert(
        aiProviderBuiltinById('openai')!.copyWith(
          type: 'openrouter',
          enabled: true,
          apiKey: 'fixture',
          asrModels: const [modelId],
        ),
      );
      runner.audioOffsetSeconds = 0.25;
      final calls = <http.Request>[];
      transcriptionTransport = (_) => MockClient((request) async {
        calls.add(request);
        return http.Response(
          jsonEncode({
            'text': 'hello',
            'segments': [
              {'start': 0.1, 'end': 0.4, 'text': 'hello'},
            ],
          }),
          200,
        );
      });

      final invalid = await run('transcribe', {
        'provider_id': 'openai',
        'model_id': 'sample/unconfigured-asr',
      });
      expect(invalid['error_code'], 'invalid_config');
      expect(
        invalid['error'],
        contains('transcription model configured for it'),
      );
      expect(calls, isEmpty);

      final answer = await run('transcribe', {
        'provider_id': 'openai',
        'model_id': modelId,
      }).timeout(const Duration(seconds: 5));
      expect(answer['ok'], true, reason: '$answer');
      final result = answer['result'] as Map;
      expect(calls.single.url.path, '/api/v1/audio/transcriptions');
      expect(calls.single.body, contains('filename="result.mp3"'));
      expect(calls.single.body, contains(modelId));
      expect(calls.single.body, contains('verbose_json'));
      final document =
          jsonDecode(
                await File(
                  '${root.path}/${result['transcript_path']}',
                ).readAsString(),
              )
              as Map;
      expect(document['segments'], [
        {'start_us': 350000, 'end_us': 650000, 'text': 'hello'},
      ]);
      final output = await canvas.requireNode(result['node_id'] as String);
      expect(output.content, contains('00:00:00.350'));
      expect(output.type, canvasNodeTypeText);
      final edges = await db.canvasDao.getEdgesByCanvas(node.canvasId);
      expect(
        edges.where(
          (edge) =>
              edge.sourceNodeId == node.id &&
              edge.targetNodeId == output.id &&
              edge.type == canvasEdgeTypeDerivedOutput,
        ),
        hasLength(1),
      );
      expect(
        (await appDb.assetDao.watchAssets(novelId: 'work').first).map(
          (asset) => asset.id,
        ),
        ['source'],
      );
      final task = await appDb.generationTaskDao.getById(
        result['task_id'] as String,
      );
      expect(task?.status, app.GenerationTaskStatus.completed);
      expect(task?.providerId, 'openai');
      expect(task?.modelId, modelId);
    },
  );

  test(
    'Doubao standard ASR uploads extracted audio and submits its signed URL',
    () async {
      await permissions.setRule(
        'media.transcribe',
        const ToolPermissionScope.global(),
        ToolPermissionDecision.allow,
      );
      const modelId = 'volc.seedasr.auc';
      await appDb.aiProviderDao.upsert(
        aiProviderBuiltinById('openai')!.copyWith(
          id: 'speech',
          type: 'doubao_audio',
          enabled: true,
          apiKey: 'fixture-speech-key',
          asrModels: const [modelId],
        ),
      );
      await storage.save(
        const ObjectStorageConfig(
          endpoint: 'https://s3.example.test',
          bucket: 'media',
          accessKeyId: 'fixture-storage-id',
          secretAccessKey: 'fixture-storage-secret',
          pathStyle: true,
          publicBaseUrl: 'https://cdn.example.test',
        ),
      );
      Uri? uploaded;
      storageTransport = () => MockClient((request) async {
        if (request.method == 'HEAD') {
          return http.Response('', 404);
        }
        expect(request.method, 'PUT');
        expect(request.headers['content-type'], 'audio/mpeg');
        expect(request.bodyBytes, isNotEmpty);
        uploaded = request.url;
        return http.Response('', 200);
      });
      String? taskId;
      transcriptionTransport = (_) => MockClient((request) async {
        expect(request.headers['x-api-resource-id'], modelId);
        switch (request.url.path) {
          case '/api/v3/auc/bigmodel/submit':
            expect(uploaded, isNotNull);
            final audio = jsonDecode(request.body)['audio'] as Map;
            final source = Uri.parse(audio['url'] as String);
            expect(source.host, uploaded!.host);
            expect(source.path, uploaded!.path);
            expect(source.queryParameters['X-Amz-Signature'], isNotEmpty);
            expect(audio['format'], 'mp3');
            taskId = request.headers['x-api-request-id'];
            return http.Response(
              '',
              200,
              headers: {'x-api-status-code': '20000000'},
            );
          case '/api/v3/auc/bigmodel/query':
            expect(request.headers['x-api-request-id'], taskId);
            return http.Response(
              '{"result":{"text":"hello","utterances":[{"text":"hello","start_time":125,"end_time":600}]}}',
              200,
              headers: {'x-api-status-code': '20000000'},
            );
          default:
            fail('Unexpected request ${request.url}');
        }
      });

      final answer = await run('transcribe', {
        'provider_id': 'speech',
        'model_id': modelId,
      }).timeout(const Duration(seconds: 5));
      expect(answer['ok'], true, reason: '$answer');
      final result = answer['result'] as Map;
      expect(result['segment_count'], 1);
      final task = await appDb.generationTaskDao.getById(
        result['task_id'] as String,
      );
      expect(task?.providerTaskId, taskId);
      expect(task?.status, app.GenerationTaskStatus.completed);
    },
  );

  test(
    'asset transcription without a default resumes an Atlas prediction',
    () async {
      await permissions.setRule(
        'media.transcribe',
        const ToolPermissionScope.global(),
        ToolPermissionDecision.allow,
      );
      const modelId = 'bytedance/seed-asr-2.0';
      await appDb.aiProviderDao.upsert(
        aiProviderBuiltinById('openai')!.copyWith(
          type: 'atlascloud',
          enabled: true,
          apiKey: 'fixture',
          asrModels: const [modelId],
        ),
      );
      var submissions = 0;
      var queries = 0;
      var available = false;
      transcriptionTransport = (_) => MockClient((request) async {
        if (request.method == 'POST') {
          submissions++;
          expect(request.url.path, '/api/v1/model/generateAudio');
          final input = jsonDecode(request.body) as Map;
          expect(input['show_utterances'], true);
          return http.Response(
            '{"code":200,"data":{"id":"prediction-123","status":"processing"}}',
            200,
          );
        }
        queries++;
        expect(request.url.path, '/api/v1/model/prediction/prediction-123');
        if (!available) {
          return http.Response('{}', 503);
        }
        return http.Response(
          jsonEncode({
            'code': 200,
            'data': {
              'id': 'prediction-123',
              'status': 'completed',
              'stt_result': {
                'text': 'hello',
                'words': [
                  {
                    'type': 'utterance',
                    'text': 'hello',
                    'start': 0.1,
                    'end': 0.5,
                  },
                ],
              },
            },
          }),
          200,
        );
      });
      final submitted = await tools.executeTool(
        name: 'Run',
        callId: 'call-asset-transcription',
        context: context,
        input: {
          'command': 'assets',
          'subcommand': 'transcribe',
          'options': {
            'id': 'source',
            'provider_id': 'openai',
            'model_id': modelId,
          },
        },
      );
      expect(submitted['background'], true, reason: '$submitted');
      final runId = submitted['run_id'] as String;
      final interrupted = await operations.wait(runId, context);
      expect(interrupted['error_code'], 'polling_interrupted');
      final taskId = interrupted['task_id'] as String;
      final task = await appDb.generationTaskDao.getById(taskId);
      expect(task?.providerTaskId, 'prediction-123');
      expect(task?.providerId, 'openai');
      expect(task?.modelId, modelId);
      expect(queries, 4);

      available = true;
      await Future.wait([transcription.recover(), transcription.recover()]);
      await appDb.generationTaskDao
          .watchTask(taskId)
          .firstWhere(
            (task) => task?.status == app.GenerationTaskStatus.completed,
          )
          .timeout(const Duration(seconds: 5));
      final response = await tools.executeTool(
        name: 'Run',
        callId: 'call-asset-transcription-read',
        context: context,
        input: {
          'command': 'operations',
          'subcommand': 'read',
          'options': {'run_id': runId},
        },
      );
      expect(response['status'], 'completed', reason: '$response');
      final result = response['result'] as Map;
      expect(result['segment_count'], 1);
      expect(
        await File('${root.path}/${result['transcript_path']}').exists(),
        true,
      );
      expect(submissions, 1);
      expect(queries, 5);
      expect(await db.canvasDao.getNodesByCanvas(node.canvasId), hasLength(1));
    },
  );

  test('transcription requires a complete explicit model selection', () async {
    final missingBoth = await run('transcribe');
    expect(missingBoth['error_code'], 'invalid_argument');
    expect(missingBoth['error'], contains('both provider_id and model_id'));

    final missingModel = await run('transcribe', {'provider_id': 'openai'});
    expect(missingModel['error_code'], 'invalid_argument');
    expect(missingModel['error'], contains('both provider_id and model_id'));

    final missingProvider = await tools.executeTool(
      name: 'Run',
      callId: 'call-transcription-without-provider',
      context: context,
      input: {
        'command': 'assets',
        'subcommand': 'transcribe',
        'options': {'id': 'source', 'model_id': 'sample/asr'},
      },
    );
    expect(missingProvider['error_code'], 'invalid_argument');
    expect(missingProvider['error'], contains('both provider_id and model_id'));
  });

  test(
    'extracting at the asset layer saves audio without adding a canvas node',
    () async {
      final submitted = await tools.executeTool(
        name: 'Run',
        callId: 'call-asset-extraction',
        context: context,
        input: {
          'command': 'assets',
          'subcommand': 'separate-audio',
          'options': {'id': 'source'},
        },
      );
      expect(submitted['background'], true, reason: '$submitted');
      final done = await operations.wait(
        submitted['run_id'] as String,
        context,
      );
      expect(done['ok'], true, reason: '$done');
      final result = done['result'] as Map;
      expect(
        (await appDb.assetDao.getAsset(result['asset_id'] as String))?.type,
        'audio',
      );
      expect(await db.canvasDao.getNodesByCanvas(node.canvasId), hasLength(1));
    },
  );

  test(
    'rejects invalid options and measured boundaries without processing',
    () async {
      for (final entry in [
        ('capture-frame', {'position': 'first', 'at_ms': 0}),
        ('capture-frame', {'position': 'at', 'at_ms': 0.5}),
        ('capture-frame', {'position': 'at', 'at_ms': 1500}),
        ('capture-frame', {'position': 'at', 'at_ms': -1}),
        ('capture-frame', {'position': 'first', 'clip_id': 'fake'}),
        ('trim-video', {'start_ms': 100, 'end_ms': 100}),
        ('trim-video', {'start_ms': 0, 'end_ms': 1501}),
      ]) {
        final response = await run(entry.$1, entry.$2);
        expect(response['error_code'], 'invalid_argument', reason: '$response');
      }
      expect(runner.encodes, 0);
      runner.audio = false;
      for (final action in ['mute-video', 'separate-audio']) {
        expect((await run(action))['error_code'], 'no_audio');
      }
      expect(runner.encodes, 0);
    },
  );

  test('measured video boundaries retain actionable error messages', () async {
    for (final (action, options, message) in [
      (
        'capture-frame',
        {'position': 'at', 'at_ms': 1500},
        'at_ms must be strictly before the measured video duration',
      ),
      (
        'trim-video',
        {'start_ms': 0, 'end_ms': 1501},
        'end_ms exceeds the measured video duration',
      ),
    ]) {
      final response = await run(action, options);
      final diagnostic = 'invalid_argument: $message';
      expect(response['error_code'], 'invalid_argument');
      expect(response['error'], diagnostic);
      expect(response['result']['failures'][0]['error'], diagnostic);
    }
    expect(runner.encodes, 0);
  });

  test('missing video node retains the original business error code', () async {
    final response = await run('mute-video', {'node_id': 'missing-node'});
    expect(response['error_code'], 'not_found');
    expect(
      response['error'],
      'StoryboardException(source_missing: Canvas node missing-node was not found.)',
    );
    expect(runner.probes, 0);
  });

  test('video processing retains business failure diagnostics', () async {
    runner.encode = (_, _) async =>
        throw const StoryboardException('request_conflict');
    final response = await run('mute-video');
    expect(response['error_code'], 'failed_precondition');
    expect(response['error'], 'StoryboardException(request_conflict)');
    expect(response['result']['failures'][0]['stage'], 'process');
    expect(
      response['result']['failures'][0]['error'],
      'StoryboardException(request_conflict)',
    );
  });

  test(
    'generation nodes use their currently adopted video without file approval',
    () async {
      node = await canvas.addFree(
        node.canvasId,
        overlay: tools.workingOverlayService,
      );
      await canvas.adopt(node.id, 'source');
      expect((await run('capture-frame', {'position': 'first'}))['ok'], true);
      expect(
        (await canvas.shots.getShot(node.clipId!))!.adoptedAssetId,
        'source',
      );
      await permissions.setRule(
        'files.read',
        const ToolPermissionScope.global(),
        ToolPermissionDecision.deny,
      );
      await asset('next');
      await canvas.adopt(node.id, 'next');
      final response = await run('mute-video');
      expect(response['ok'], true, reason: '$response');
      expect(response['result']['source_asset_id'], 'next');
      expect(approvals.pending, isEmpty);
    },
  );

  test(
    'video tools reject another source, work and canvas before probing',
    () async {
      for (final work in [
        (source: (sourceId: 'remote'), workId: 'work'),
        localWorkRef('other'),
      ]) {
        expect(() => LocalVideoTools(canvas, work), throwsStateError);
        await expectLater(
          canvas.videoToolQueries.source((
            work: work,
            canvasId: node.canvasId,
          ), node.id),
          throwsStateError,
        );
      }
      await expectLater(
        canvas.videoToolQueries.source((
          work: localWorkRef('work'),
          canvasId: 'other',
        ), node.id),
        throwsA(isA<StoryboardException>()),
      );
      expect(runner.probes, 0);
    },
  );

  test(
    'a trim selection and audio extraction cannot follow a replaced video version',
    () async {
      final source = await canvas.videoToolQueries.source((
        work: localWorkRef('work'),
        canvasId: node.canvasId,
      ), node.id);
      await (appDb.update(
        appDb.assets,
      )..where((row) => row.id.equals('source'))).write(
        const app.AssetsCompanion(sha256: Value('replacement-version')),
      );
      await expectLater(
        canvas.videoToolCommands.process(
          source,
          const TrimVideo(Duration.zero, Duration(seconds: 1)),
        ),
        throwsA(isA<StoryboardException>()),
      );
      await expectLater(
        canvas.videoToolCommands.separateAudioAsset(
          source.resource,
          cancellation: MediaCancellation(),
        ),
        throwsA(isA<StoryboardException>()),
      );
      expect(runner.probes, 0);
      expect(runner.encodes, 0);
    },
  );

  test(
    'a video moved to another work during encoding cannot produce a new asset',
    () async {
      runner.encode = (args, _) async {
        await (appDb.update(appDb.assets)
              ..where((row) => row.id.equals('source')))
            .write(const app.AssetsCompanion(novelId: Value('other')));
        await File(args.last).writeAsString('processed original');
        return '';
      };
      final response = await run('mute-video');
      expect(response['error_code'], 'failed_precondition');
      expect(await appDb.select(appDb.assets).get(), hasLength(1));
      expect(await db.select(db.canvasEdges).get(), isEmpty);
    },
  );

  test(
    'moving a source node to another valid canvas never redirects its output',
    () async {
      final second = await ScreenplayService(db).createEpisode(
        seasonId: (await db.screenplayDao.getEpisode(episode))!.seasonId,
      );
      final other = await canvas.ensureCanvas(second);
      runner.encode = (args, _) async {
        await db.canvasDao.updateActiveNodeFields(
          node.id,
          CanvasNodesCompanion(canvasId: Value(other.id)),
        );
        await File(args.last).writeAsString('processed original');
        return '';
      };
      final response = await run('mute-video');
      expect(response['error_code'], 'failed_precondition');
      expect(response['result']['failures'][0]['stage'], 'attach_output');
      expect(response['result']['registered_assets'], hasLength(1));
      expect(await db.select(db.canvasEdges).get(), isEmpty);
      expect(await db.canvasDao.getNodesByCanvas(other.id), hasLength(1));
    },
  );

  test('late cancellation retains the committed output and source', () async {
    canvas.onDerived = () {
      final active = operations.state.runs.singleWhere((r) => !r.terminal);
      operations.cancel(active.runId, context);
    };
    final response = await run('mute-video');
    expect(response['status'], 'cancelled');
    final output = (response['result']['outputs'] as List).single;
    expect(
      (await canvas.requireNode(output['node_id'] as String)).mediaAssetId,
      output['asset_id'],
    );
    expect((await canvas.requireNode(node.id)).mediaAssetId, 'source');
  });

  test(
    'source changes during processing do not discard the completed derived output',
    () async {
      await asset('replacement');
      runner.encode = (args, token) async {
        await db.canvasDao.updateActiveNodeFields(
          node.id,
          const CanvasNodesCompanion(refId: Value('replacement')),
        );
        await File(args.last).writeAsString('processed original');
        return '';
      };
      final response = await run('mute-video');
      expect(response['ok'], true, reason: '$response');
      expect(response['result']['source_asset_id'], 'source');
      final output = (response['result']['outputs'] as List).single;
      expect(
        await File('${root.path}/${output['file_path']}').readAsString(),
        'processed original',
      );
      expect((await canvas.requireNode(node.id)).mediaAssetId, 'replacement');
      expect(await db.select(db.canvasEdges).get(), hasLength(1));
    },
  );

  test(
    'local video node commands ignore external file permission rules',
    () async {
      await permissions.setRule(
        'files.read',
        const ToolPermissionScope.global(),
        ToolPermissionDecision.deny,
      );
      for (final (action, options) in [
        ('capture-frame', {'position': 'first'}),
        ('separate-audio', <String, dynamic>{}),
        ('mute-video', <String, dynamic>{}),
        ('trim-video', {'start_ms': 0, 'end_ms': 1000}),
      ]) {
        expect((await run(action, options))['ok'], true);
      }
      expect(runner.encodes, 4);
      expect(approvals.pending, isEmpty);
    },
  );

  for (final change in ['asset', 'file', 'node', 'invalid-path']) {
    test(
      'video commands resolve current $change state without approval',
      () async {
        await permissions.setRule(
          'files.read',
          const ToolPermissionScope.global(),
          ToolPermissionDecision.ask,
        );
        if (change == 'asset') {
          await asset('replacement');
          await db.canvasDao.updateActiveNodeFields(
            node.id,
            const CanvasNodesCompanion(refId: Value('replacement')),
          );
        } else if (change == 'file') {
          await File(
            '${root.path}/file_workspaces/work/videos/source.mp4',
          ).writeAsString('changed bytes');
        } else if (change == 'invalid-path') {
          await (appDb.update(appDb.assets)
                ..where((t) => t.id.equals('source')))
              .write(const app.AssetsCompanion(path: Value('invalid-source')));
        } else {
          await db.canvasDao.updateActiveNodeFields(
            node.id,
            CanvasNodesCompanion(deletedAt: Value(DateTime.now())),
          );
        }
        final response = await run(
          'mute-video',
        ).timeout(const Duration(seconds: 5));
        expect(
          response['ok'],
          change == 'asset' || change == 'file',
          reason: '$response',
        );
        expect(approvals.pending, isEmpty);
        if (change == 'asset') {
          expect(response['result']['source_asset_id'], 'replacement');
        }
        if (change == 'node' || change == 'invalid-path') {
          expect(runner.probes, 0);
        }
      },
    );
  }

  test(
    'foreign work assets and nodes from invalid canvases cannot be processed',
    () async {
      await asset('foreign', work: 'other');
      await db.canvasDao.updateActiveNodeFields(
        node.id,
        const CanvasNodesCompanion(refId: Value('foreign')),
      );
      expect((await run('mute-video'))['ok'], false);
      await db.canvasDao.updateActiveNodeFields(
        node.id,
        const CanvasNodesCompanion(
          refId: Value('source'),
          canvasId: Value('other'),
        ),
      );
      expect((await run('mute-video'))['ok'], false);
      expect(runner.probes, 0);
    },
  );

  test(
    'probe timeout keeps operation running until native completion and reports timeout',
    () async {
      final stopped = Completer<void>();
      final native = Completer<String>();
      runner.probing = (args, token) async {
        await token.bind(() async {
          stopped.complete();
        });
        return native.future;
      };
      final started = await runZoned(
        () => run('mute-video', const {}, false),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) =>
              parent.createTimer(
                zone,
                duration == const Duration(seconds: 30)
                    ? const Duration(milliseconds: 1)
                    : duration,
                callback,
              ),
        ),
      );
      final id = started['run_id'] as String;
      await stopped.future;
      await Future<void>.delayed(Duration.zero);
      final beforeNative = operations.read(id, context)['status'];
      native.completeError(const MediaException(MediaFailure.cancelled));
      final done = await operations.wait(id, context);
      expect(beforeNative, 'running');
      expect(done['status'], 'failed');
      expect(done['error_code'], 'timeout');
      expect(done['result']['cancelled'], isNull);
      expect(done['result']['outputs'], isEmpty);
    },
  );

  test(
    'cancel waits for native callback and preserves native diagnostics',
    () async {
      final started = Completer<void>();
      final native = Completer<String>();
      var cancellationRequested = false;
      runner.encode = (args, token) async {
        await token.bind(() async {
          cancellationRequested = true;
        });
        started.complete();
        return native.future;
      };
      final response = await run('mute-video', const {}, false);
      final id = response['run_id'] as String;
      await started.future;
      operations.cancel(id, context);
      expect(cancellationRequested, true);
      expect(operations.read(id, context)['status'], 'cancelling');
      native.completeError(const MediaException(MediaFailure.cancelled));
      final done = await operations.wait(id, context);
      expect(done['status'], 'cancelled');
      expect(done['result']['outputs'], isEmpty);
      expect(await db.select(db.canvasNodes).get(), hasLength(1));
      runner.encode = (_, _) async => throw const MediaException(
        MediaFailure.encoding_failed,
        nativeSessionId: 42,
        nativeExitCode: 7,
        nativeLog: 'encoder diagnostic',
        message: 'encoder refused',
      );
      final failed = await run('mute-video');
      expect(failed['error_code'], 'encoding_failed');
      expect(failed['result']['log'], 'encoder diagnostic');
      expect(failed['result']['exit_code'], 7);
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

class _Runner extends FfmpegRunner {
  int probes = 0, encodes = 0;
  bool audio = true;
  double audioOffsetSeconds = 0;
  Future<String> Function(List<String>, MediaCancellation)? probing;
  Future<String> Function(List<String>, MediaCancellation)? encode;
  @override
  Future<String> execute(
    List<String> args, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    if (cancellation.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    if (probe) {
      probes++;
      if (probing != null) {
        return probing!(args, cancellation);
      }
      final audioOnly = args.last.endsWith('.m4a');
      return jsonEncode({
        'format': {
          'duration': '1.5',
          'format_name': 'mov,mp4,m4a',
          'start_time': '0',
        },
        'streams': [
          if (!audioOnly)
            {
              'codec_type': 'video',
              'codec_name': 'h264',
              'width': 2,
              'height': 2,
              'avg_frame_rate': '24/1',
            },
          if (audio)
            {
              'codec_type': 'audio',
              'codec_name': 'aac',
              'start_time': args.last.endsWith('.mp4')
                  ? '$audioOffsetSeconds'
                  : '0',
            },
        ],
      });
    }
    encodes++;
    if (encode != null) {
      return encode!(args, cancellation);
    }
    final file = File(args.last);
    await file.writeAsBytes(
      args.last.endsWith('.png')
          ? img.encodePng(img.Image(width: 2, height: 2))
          : utf8.encode('encoded $encodes'),
    );
    return '';
  }
}

class _Canvas extends ProductionCanvasService {
  _Canvas(super.shots, super.library, super.novelId);
  void Function()? onDerived;
  @override
  Future<CanvasNode> addDerivedOutput(
    String sourceNodeId,
    String assetId, {
    ProductionNodePlacement? placement,
    String? title,
    String? expectedCanvasId,
    String? expectedEditingId,
  }) async {
    final node = await super.addDerivedOutput(
      sourceNodeId,
      assetId,
      placement: placement,
      title: title,
      expectedCanvasId: expectedCanvasId,
      expectedEditingId: expectedEditingId,
    );
    onDerived?.call();
    return node;
  }
}
