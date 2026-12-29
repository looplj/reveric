// 职责: 以隔离数据库和模拟上游验证视频生成并发防护、任务重启与下载恢复。
// 关联文件:
//   lib/shared/services/ai/media/production.dart
//   lib/shared/services/ai/video/task_service.dart
//   lib/shared/database/daos/generation_task_dao.dart
//   lib/shared/services/ai/video/reference_storage_service.dart

import 'package:reveric/shared/models/production/media.dart';
import 'dart:async';
import 'package:reveric/shared/database/novel_content_database.dart' as content;
import 'package:reveric/shared/agent/agent_tool_dispatcher.dart';
import 'package:reveric/shared/agent/tool_approval.dart';
import 'package:reveric/shared/models/tool_permission.dart';
import 'package:reveric/shared/services/ai/media/production.dart';
import 'package:reveric/shared/services/ai/tool_operations.dart';
import 'package:reveric/shared/services/production/audio_service.dart';
import 'package:reveric/shared/services/production/image_service.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/result_service.dart';
import 'package:reveric/shared/services/production/video_generation.dart';
import 'package:reveric/shared/services/production/generate_orchestrator.dart';
import 'package:reveric/shared/services/production/asset_queries.dart';
import 'package:reveric/shared/services/production/inputs.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/services/tool_permission_gate.dart';
import 'package:reveric/shared/services/tool_permissions.dart';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:reveric/shared/database/daos/generation_task_dao.dart';
import 'package:reveric/shared/database/daos/asset_dao.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/ai_provider_config.dart';
import 'package:reveric/shared/services/ai/comfy_graph.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:reveric/shared/models/provider_asset.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/models/video/channels.dart';
import 'package:reveric/shared/models/video/task_result.dart';
import 'package:reveric/shared/services/ai/video/task_service.dart';
import 'package:reveric/shared/services/ai/video/reference_storage_service.dart';
import 'package:reveric/shared/services/ai/trace_reporter_service.dart';
import 'package:reveric/shared/services/anonymous_outbox_service.dart';
import 'package:reveric/shared/services/device_id_service.dart';
import 'package:reveric/shared/services/object_storage/service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/apibar_models.dart';

const request = VideoRequest(
  modelId: 'doubao-seedance-2-5-260628',
  prompt: 'bird',
  mode: VideoMode.text,
  resolution: '720p',
  ratio: '16:9',
  audio: true,
);

void main() {
  late Directory root;
  late _RecoveryDatabase db;
  late AiProvider provider;
  final services = <VideoTaskService>[];
  var posts = 0;
  var queries = 0;
  final uploads = <http.BaseRequest>[];
  var probeFails = false;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('video-recovery-');
    db = _RecoveryDatabase(NativeDatabase(File('${root.path}/app.sqlite')));
    provider = aiProviderBuiltinById(
      'doubao',
    )!.copyWith(enabled: true, apiKey: 'key', videoModels: [request.modelId]);
    await db.aiProviderDao.upsert(provider);
    posts = 0;
    queries = 0;
    uploads.clear();
    probeFails = false;
  });
  tearDown(() async {
    for (final service in services) {
      service.dispose();
    }
    services.clear();
    await db.close();
    await root.delete(recursive: true);
  });
  VideoTaskService make({
    Future<http.Response> Function(http.Request)? respond,
    Future<http.Response> Function(http.Request)? download,
    Future<void> Function(String, String, String)? beforeCreate,
    Future<void> Function(GenerationTask)? beforeSubmit,
    MediaGenerationReporter? onGenerationEvent,
    Future<void> Function()? recoverSources,
    DateTime Function()? now,
    bool useDefaultDownloadTransport = false,
  }) {
    final service = VideoTaskService(
      beforeCreate: beforeCreate,
      beforeSubmit: beforeSubmit,
      onGenerationEvent: onGenerationEvent,
      now: now,
      recoverSources: recoverSources,
      probeResult: (_) async {
        if (probeFails) {
          throw const MediaException(MediaFailure.invalid_media);
        }
        return const MediaInfo(
          duration: Duration(seconds: 5),
          hasAudio: true,
          hasVideo: true,
          width: 1280,
          height: 720,
        );
      },

      database: db,
      rootDirectory: root,
      references: ReferenceStorageService(
        database: db,
        storage: ObjectStorageService(database: db),
        probe: (_, {cancellation}) =>
            throw StateError('no references expected'),
        uploadClient: (_) => MockClient((r) async {
          uploads.add(r);
          return http.Response('', 401);
        }),
      ),
      providerTransport: (_) => MockClient((r) async {
        if (r.method == 'POST') {
          posts++;
        } else {
          queries++;
        }
        if (respond != null) {
          return respond(r);
        }
        return http.Response(
          jsonEncode(
            r.method == 'POST'
                ? {'id': 'original'}
                : {
                    'status': 'succeeded',
                    'content': {'video_url': 'https://results.test/result.mp4'},
                  },
          ),
          200,
        );
      }),
      downloadTransport: useDefaultDownloadTransport
          ? null
          : (_) => MockClient(
              download ?? ((_) async => http.Response.bytes([1, 2, 3, 4], 200)),
            ),
    );
    services.add(service);
    return service;
  }

  test(
    'ComfyUI persists frame bindings, uploads directly and resumes by prompt ID',
    () async {
      const name = 'wan.json';
      final raw = <String, dynamic>{
        '1': {
          'class_type': 'LoadImage',
          'inputs': {'image': 'old.png'},
        },
        '2': {
          'class_type': 'CLIPTextEncode',
          'inputs': {'text': 'hello'},
        },
        '3': {
          'class_type': 'WanImageToVideo',
          'inputs': {
            'start_image': ['1', 0],
            'positive': ['2', 0],
            'width': 640,
            'height': 640,
            'length': 41,
          },
        },
        '4': {
          'class_type': 'KSampler',
          'inputs': {
            'latent_image': ['3', 0],
            'noise_seed': 12,
          },
        },
        '5': {
          'class_type': 'VHS_VideoCombine',
          'inputs': {
            'frame_rate': 16,
            'images': ['4', 0],
          },
        },
      };
      final graph = ComfyGraph(raw, {});
      provider = provider.copyWith(
        type: 'comfyui',
        apiKey: '',
        baseUrl: 'http://local.test:8188',
        videoModels: [name],
        config: Value(AiProviderConfig(workflows: {name: graph.inferred})),
      );
      await db.aiProviderDao.upsert(provider);
      final file = File('${root.path}/media/hero.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3, 4]);
      await db
          .into(db.assets)
          .insert(
            AssetsCompanion.insert(
              id: 'hero',
              type: 'image',
              purpose: 'production_output',
              path: const Value('media/hero.png'),
              deletedAt: Value(notDeletedSentinel),
            ),
          );
      final calls = <String>[];
      Map? graphSent;
      final tasks = make(
        respond: (r) async {
          calls.add(r.url.path);
          expect(r.headers.containsKey('Authorization'), isFalse);
          if (r.url.path.startsWith('/api/userdata/')) {
            return http.Response(jsonEncode(raw), 200);
          }
          if (r.url.path == '/api/object_info') {
            return http.Response('{}', 200);
          }
          if (r.url.path == '/api/upload/image') {
            expect(r.headers['content-type'], contains('multipart/form-data'));
            return http.Response(
              '{"name":"server.png","subfolder":"reveric"}',
              200,
            );
          }
          graphSent = jsonDecode(r.body)['prompt'] as Map;
          return http.Response('{"prompt_id":"job"}', 200);
        },
      );
      final id = await tasks.create(
        providerId: provider.id,
        novelId: 'work',
        sourceType: 'production_clip',
        sourceId: 'clip',
        request: const VideoRequest(
          modelId: name,
          prompt: 'bird',
          mode: VideoMode.first_frame,
          resolution: '720p',
          ratio: '16:9',
        ),
        inputs: [
          VideoSourceInput(
            file: file,
            assetId: 'hero',
            role: VideoInputRole.first_frame,
            mimeType: 'image/png',
          ),
        ],
      );
      final before = (await tasks.getTask(id))!;
      final seed = before.requestJson
          .toJson()['requestDefaults']['comfySeeds']['4.noise_seed'];
      await tasks.submit(id, acknowledgeReferenceUpload: true);
      expect(uploads, isEmpty);
      expect(calls.last, '/api/prompt');
      expect(graphSent!['1']['inputs']['image'], 'reveric/server.png');
      expect(graphSent!['2']['inputs']['text'], 'bird');
      expect(graphSent!['3']['inputs']['length'], 81);
      expect(graphSent!['3']['inputs']['width'], 1280);
      expect(graphSent!['4']['inputs']['noise_seed'], seed);
      tasks.dispose();
      final recovered = make(
        respond: (r) async {
          expect(r.url.path, '/api/history/job');
          return http.Response(
            '{"job":{"outputs":{"5":{"gifs":[{"filename":"out.mp4"}]}}}}',
            200,
          );
        },
        download: (r) async {
          expect(r.url.path, '/api/view');
          expect(r.url.queryParameters['filename'], 'out.mp4');
          return http.Response.bytes([1, 2, 3, 4], 200);
        },
      );
      await recovered.refresh(id);
      expect(
        (await recovered.getTask(id))!.status,
        GenerationTaskStatus.completed,
      );
      expect(posts, 2);
    },
  );

  test(
    'video rejection reports an issue without a second attempt after resume',
    () async {
      SharedPreferences.setMockInitialValues({'device_id': 'test-device'});
      final sent = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        sent.addAll((body['events'] as List).cast<Map<String, dynamic>>());
        return http.Response('', 204);
      });
      final outbox = AnonymousOutboxService(
        database: db,
        httpClient: client,
        getBaseUrl: () => 'https://anonymous.example',
        getEnabled: () => true,
        autoFlush: false,
      );
      addTearDown(client.close);
      addTearDown(outbox.dispose);
      final reporter = TraceReporterService(
        deviceIdService: DeviceIdService(),
        outbox: outbox,
      );
      final tasks = make(
        respond: (_) async =>
            http.Response('{"error":{"message":"Rejected"}}', 400),
        onGenerationEvent: reporter.onMediaGenerationEvent,
      );
      final id = await tasks.create(
        providerId: provider.id,
        novelId: 'work',
        sourceType: 'production_clip',
        sourceId: 'clip',
        request: request,
      );
      expect(await db.select(db.anonymousOutboxEvents).get(), isEmpty);

      final rejection = throwsA(
        isA<VideoException>().having(
          (error) => error.code,
          'code',
          VideoErrorCode.rejected,
        ),
      );
      await expectLater(tasks.submit(id), rejection);
      expect((await tasks.getTask(id))!.status, GenerationTaskStatus.failed);
      await outbox.flush();
      expect(sent, hasLength(2));
      final event = sent.firstWhere(
        (event) => event['event_type'] == 'media_generation_attempted',
      );
      expect(event['event_type'], 'media_generation_attempted');
      expect(event['model'], request.modelId);
      expect(event['event_id'], event['session_id']);
      expect(jsonDecode(event['message'] as String), {
        'media_kind': 'video',
        'provider_type': provider.type,
      });
      final issue = sent.firstWhere(
        (event) => event['event_type'] == 'media_generation_issue',
      );
      expect(issue['session_id'], event['session_id']);
      expect(jsonDecode(issue['message'] as String), {
        'media_kind': 'video',
        'provider_type': provider.type,
        'outcome': 'submit_rejected',
      });

      final pausedId = await tasks.create(
        providerId: provider.id,
        novelId: 'work',
        sourceType: 'production_clip',
        sourceId: 'clip',
        request: request,
      );
      db.generationTaskDao.afterUploading = () async {
        await db.aiProviderDao.upsert(provider.copyWith(apiKey: 'replacement'));
      };
      await tasks.submit(pausedId);
      db.generationTaskDao.afterUploading = null;
      await outbox.flush();
      expect(sent, hasLength(3));

      await expectLater(
        tasks.resumeAfterConfigurationFixed(pausedId),
        rejection,
      );
      expect(posts, 2);
      await outbox.flush();
      expect(sent, hasLength(4));
      expect(sent.last['event_type'], 'media_generation_issue');

      final comfy = (await tasks.getTask(id))!.copyWith(
        id: 'other',
        providerType: 'comfyui',
        modelId: 'private/project.json',
      );
      for (final event in [
        MediaGenerationEvent.attempted,
        MediaGenerationEvent.submit_unknown,
        MediaGenerationEvent.submit_unknown,
        MediaGenerationEvent.query_interrupted,
      ]) {
        await reporter.onMediaGenerationEvent(comfy, event);
      }
      await outbox.flush();
      final comfyEvents = sent.where((event) => event['model'] == 'comfyui');
      expect(comfyEvents, hasLength(3));
      expect(
        comfyEvents.map((event) => event['session_id']).toSet(),
        hasLength(1),
      );
      expect(
        jsonEncode(comfyEvents.toList()),
        isNot(contains('private/project')),
      );
    },
  );

  test(
    'video polling after restart records the confirmed supplier failure',
    () async {
      final events = <MediaGenerationEvent>[];
      Future<void> report(GenerationTask _, MediaGenerationEvent event) async =>
          events.add(event);
      final first = make(onGenerationEvent: report);
      final id = await first.create(
        providerId: provider.id,
        novelId: 'work',
        sourceType: 'production_clip',
        sourceId: 'clip',
        request: request,
      );
      await first.submit(id);
      first.dispose();
      final recovered = make(
        onGenerationEvent: report,
        respond: (_) async => http.Response('{"status":"failed"}', 200),
      );
      await recovered.refresh(id);
      expect(
        (await recovered.getTask(id))!.status,
        GenerationTaskStatus.failed,
      );
      expect(posts, 1);
      expect(events, [
        MediaGenerationEvent.attempted,
        MediaGenerationEvent.accepted,
        MediaGenerationEvent.failed,
      ]);
    },
  );

  test(
    'video downloads use current provider proxy and authentication',
    () async {
      final requests = <(int, String?, String?)>[];
      final servers = <HttpServer>[];
      for (var index = 0; index < 3; index++) {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        servers.add(server);
        addTearDown(() => server.close(force: true));
        server.listen((r) async {
          requests.add((
            index,
            r.headers.value(HttpHeaders.proxyAuthorizationHeader),
            r.headers.value(HttpHeaders.authorizationHeader),
          ));
          r.response.add([index, 2, 3, 4]);
          await r.response.close();
        });
      }
      final service = make(
        useDefaultDownloadTransport: true,
        respond: (r) async => http.Response(
          jsonEncode(
            r.method == 'POST'
                ? {'id': 'original'}
                : {
                    'status': 'succeeded',
                    'content': {
                      'video_url':
                          'http://127.0.0.1:${servers[2].port}/result.mp4',
                    },
                  },
          ),
          200,
        ),
      );
      for (var index = 0; index < 2; index++) {
        await db.aiProviderDao.upsert(
          provider.copyWith(
            proxyUrl: 'http://127.0.0.1:${servers[index].port}',
            proxyUsername: 'user',
            proxyPassword: 'secret$index',
          ),
        );
        final id = await service.create(
          providerId: provider.id,
          novelId: 'work',
          sourceType: 'production_clip',
          sourceId: 'proxy$index',
          request: request,
        );
        await service.submit(id);
        await service.refresh(id);
        final task = (await service.getTask(id))!;
        expect(task.status, GenerationTaskStatus.completed);
        expect(await File('${root.path}/${task.path}').readAsBytes(), [
          index,
          2,
          3,
          4,
        ]);
      }
      expect(requests, [
        for (var i = 0; i < 2; i++)
          (i, 'Basic ${base64Encode(utf8.encode('user:secret$i'))}', null),
      ]);
    },
  );

  test(
    'stop waiting frees the clip before a pending query returns and survives restart',
    () async {
      final entered = Completer<void>();
      final pending = Completer<http.Response>();
      final issues = <MediaGenerationEvent>[];
      final service = make(
        respond: (r) async {
          if (r.method == 'POST') {
            return http.Response('{"id":"original"}', 200);
          }
          entered.complete();
          return pending.future;
        },
      );
      final id = await service.create(
        providerId: provider.id,
        novelId: 'work',
        sourceType: 'production_clip',
        sourceId: 'clip',
        request: request,
      );
      final results = ProductionResultService(
        db,
        (_) async => null,
        onGenerationEvent: (_, event) async => issues.add(event),
      );
      await service.submit(id);
      final polling = service.refresh(id);
      await entered.future;
      try {
        expect(await results.stopVideoWait(id), isTrue);
        expect(await results.stopVideoWait(id), isFalse);
        expect(issues, [MediaGenerationEvent.query_interrupted]);
        final stopped = (await service.getTask(id))!;
        expect(GenerationTaskDao.blocksSource(stopped), isFalse);
        expect(stopped.cancelRequestedAt, isNotNull);
        expect(stopped.nextPollAt, isNull);
      } finally {
        pending.complete(http.Response('{"status":"running"}', 200));
        await polling;
      }
      service.dispose();
      final restarted = make();
      await restarted.start();
      final stopped = (await restarted.getTask(id))!;
      expect(stopped.status, GenerationTaskStatus.action_required);
      expect(stopped.errorCode, 'local_wait_cancelled');
      expect(stopped.providerTaskId, 'original');
      expect(queries, 1);
      await restarted.resumeAfterConfigurationFixed(id);
      final completed = (await restarted.getTask(id))!;
      expect(completed.status, GenerationTaskStatus.completed);
      expect(completed.cancelRequestedAt, isNull);
      expect(posts, 1);
    },
  );

  test(
    'video download rejects cancellation and still registers its result',
    () async {
      final entered = Completer<void>();
      final downloaded = Completer<http.Response>();
      final service = make(
        download: (_) {
          entered.complete();
          return downloaded.future;
        },
      );
      final id = await service.create(
        providerId: provider.id,
        novelId: 'work',
        sourceType: 'production_clip',
        sourceId: 'clip',
        request: request,
      );
      await service.submit(id);
      final pending = service.refresh(id);
      await entered.future;
      try {
        expect(
          (await service.getTask(id))!.status,
          GenerationTaskStatus.saving,
        );
        final results = ProductionResultService(db, (_) async => null);
        expect(await results.stopVideoWait(id), isFalse);
        expect(await db.generationTaskDao.requestCancellation(id), isFalse);
        expect((await service.getTask(id))!.cancelRequestedAt, isNull);
      } finally {
        downloaded.complete(http.Response.bytes([1, 2, 3, 4], 200));
      }
      await pending;
      final task = (await service.getTask(id))!;
      expect(task.status, GenerationTaskStatus.completed);
      expect(task.resultAssetId, isNotNull);
    },
  );

  test('Volcengine draft survives restart and completes through Ark', () async {
    provider = provider.copyWith(type: 'volcengine');
    await db.aiProviderDao.upsert(provider);
    final bodies = <Map<String, dynamic>>[];
    Future<http.Response> respond(http.Request r) async {
      expect(r.url.host, 'ark.cn-beijing.volces.com');
      if (r.method == 'POST') {
        bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
        return http.Response('{"id":"remote-${bodies.length}"}', 200);
      }
      return http.Response(
        jsonEncode({
          'status': 'succeeded',
          'content': {
            'video_url': 'https://results.test/${r.url.pathSegments.last}.mp4',
          },
        }),
        200,
      );
    }

    final first = make(respond: respond);
    final draftId = await first.create(
      providerId: provider.id,
      novelId: 'work',
      sourceType: 'production_clip',
      sourceId: 'clip',
      request: request.withResolution('480p'),
      draft: true,
    );
    await first.submit(draftId);
    await first.refresh(draftId);
    final draft = (await first.getTask(draftId))!;
    expect(draft.status, GenerationTaskStatus.completed);
    expect(draft.draft, true);
    expect(bodies.single['draft'], true);
    expect(bodies.single['resolution'], '480p');
    await first.shutdown();

    final restarted = make(respond: respond);
    await restarted.start();
    final hdId = await restarted.createDraftCompletion(draftId);
    await Future.wait([restarted.submit(hdId), restarted.submit(hdId)]);
    expect(bodies, hasLength(2));
    expect(bodies.last, {
      'model': request.modelId,
      'content': [
        {
          'type': 'draft_task',
          'draft_task': {'id': 'remote-1'},
        },
      ],
      'resolution': '1080p',
      'output_format': 'mp4',
    });
    await restarted.refresh(hdId);
    final hd = (await restarted.getTask(hdId))!;
    expect(hd.status, GenerationTaskStatus.completed);
    expect(hd.draft, false);
    expect(hd.draftTaskId, draftId);
    expect(hd.providerType, 'volcengine');
    expect(hd.videoRequest.prompt, draft.videoRequest.prompt);
    expect(hd.resultAssetId, isNot(draft.resultAssetId));
    expect(await db.assetDao.getAsset(draft.resultAssetId!), isNotNull);
    expect(await db.assetDao.getAsset(hd.resultAssetId!), isNotNull);
  });

  test('certified references are sent as asset URIs without upload', () async {
    provider = provider.copyWith(type: 'volcengine');
    await db.aiProviderDao.upsert(provider);
    final file = File('${root.path}/media/hero.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3, 4]);
    await db
        .into(db.assets)
        .insert(
          AssetsCompanion.insert(
            id: 'hero',
            type: 'image',
            purpose: 'production_output',
            path: const Value('media/hero.png'),
            deletedAt: Value(notDeletedSentinel),
          ),
        );
    final certified = await db.providerAssetDao.start('hero', provider.id);
    await db.providerAssetDao.write(
      certified.id,
      const ProviderAssetsCompanion(
        remoteId: Value('asset-20260224185115-hnjhb'),
        status: Value(ProviderAssetStatus.active),
      ),
    );
    final bodies = <Map<String, dynamic>>[];
    final tasks = make(
      respond: (r) async {
        if (r.method == 'POST') {
          bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
          return http.Response('{"id":"remote"}', 200);
        }
        return http.Response('{"status":"running"}', 200);
      },
    );
    final id = await tasks.create(
      providerId: provider.id,
      novelId: 'work',
      sourceType: 'production_clip',
      sourceId: 'clip',
      request: const VideoRequest(
        modelId: 'doubao-seedance-2-5-260628',
        prompt: '图片1 里的女孩',
        mode: VideoMode.reference,
        resolution: '720p',
        ratio: '16:9',
        audio: true,
      ),
      inputs: [
        VideoSourceInput(
          file: file,
          assetId: 'hero',
          role: VideoInputRole.reference_image,
          mimeType: 'image/png',
        ),
      ],
    );
    await tasks.submit(id, acknowledgeReferenceUpload: true);
    expect(bodies.single['content'], [
      {'type': 'text', 'text': '图片1 里的女孩'},
      {
        'type': 'image_url',
        'image_url': {'url': 'asset://asset-20260224185115-hnjhb'},
        'role': 'reference_image',
      },
    ]);
  });

  Future<File> certifiedHero() async {
    final file = File('${root.path}/media/hero.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3, 4]);
    await db
        .into(db.assets)
        .insert(
          AssetsCompanion.insert(
            id: 'hero',
            type: 'image',
            purpose: 'production_output',
            path: const Value('media/hero.png'),
            deletedAt: Value(notDeletedSentinel),
          ),
        );
    final certified = await db.providerAssetDao.start('hero', provider.id);
    await db.providerAssetDao.write(
      certified.id,
      const ProviderAssetsCompanion(
        remoteId: Value('asset-20261022-atlas'),
        remoteTaskId: Value('42'),
        status: Value(ProviderAssetStatus.active),
      ),
    );
    return file;
  }

  test('AtlasCloud Seedance sends certified assets as URIs', () async {
    const atlasRequest = VideoRequest(
      modelId: 'bytedance/seedance-2.5',
      prompt: '图片1 里的女孩',
      mode: VideoMode.reference,
      resolution: '720p',
      ratio: '16:9',
      audio: true,
    );
    provider = provider.copyWith(
      type: 'atlascloud',
      videoModels: [atlasRequest.modelId],
    );
    await db.aiProviderDao.upsert(provider);
    final file = await certifiedHero();
    final bodies = <Map<String, dynamic>>[];
    final tasks = make(
      respond: (r) async {
        if (r.method == 'POST') {
          bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
          return http.Response('{"code":200,"data":{"id":"remote"}}', 200);
        }
        return http.Response(
          '{"code":200,"data":{"status":"processing"}}',
          200,
        );
      },
    );
    final id = await tasks.create(
      providerId: provider.id,
      novelId: 'work',
      sourceType: 'production_clip',
      sourceId: 'clip',
      request: atlasRequest,
      inputs: [
        VideoSourceInput(
          file: file,
          assetId: 'hero',
          role: VideoInputRole.reference_image,
          mimeType: 'image/png',
        ),
      ],
    );
    await tasks.submit(id, acknowledgeReferenceUpload: true);
    expect(bodies.single['reference_images'], ['asset://asset-20261022-atlas']);
  });

  test(
    'video rejects a changed reference version before creating a task',
    () async {
      final contentDb = content.NovelContentDatabase.forTest(
        NativeDatabase.memory(),
      );
      addTearDown(contentDb.close);
      final canvas = ProductionCanvasService(
        StoryboardService(contentDb),
        MediaLibraryService(db, MediaService(FfmpegRunner()), root),
        'work',
      );
      final episode = (await ScreenplayService(
        contentDb,
      ).createInitialStructure()).episodeId;
      final clip = await canvas.shots.createVideo(
        episode,
        values: {'prompt': 'bird'},
      );
      final node = await canvas.ensureShotNode(clip.id);
      await certifiedHero();
      final original = (await db.assetDao.getAsset('hero'))!;
      final preview = ProductionPreview(
        canvas.inputTarget(node),
        provider.id,
        request,
        const [
          VideoInput(
            role: VideoInputRole.first_frame,
            assetId: 'hero',
            mimeType: 'image/png',
          ),
        ],
        {'hero': libraryAssetFromRow(original, localSource).resource.version},
      );
      const replacement = 'file_workspaces/work/images/hero.png';
      File('${root.path}/$replacement')
        ..createSync(recursive: true)
        ..writeAsBytesSync([5, 6, 7]);
      await (db.update(db.assets)..where((row) => row.id.equals('hero'))).write(
        const AssetsCompanion(path: Value(replacement)),
      );
      final commands = canvas.videoGenerationCommands(
        () async => make(),
        ProductionResultService(db, (_) async => canvas),
      );
      await expectLater(
        commands.submit(clip.id, preview, acknowledgeReferenceUpload: true),
        throwsA(
          isA<StoryboardException>().having(
            (e) => e.code,
            'code',
            'invalid_reference',
          ),
        ),
      );
      expect(
        await canvas.videoGenerationQueries.watchSource(clip.id).first,
        isEmpty,
      );
      expect(posts, 0);
    },
  );

  test(
    'prepared video cannot upload a reference reassigned to another work',
    () async {
      final file = await certifiedHero();
      final tasks = make();
      final id = await tasks.create(
        providerId: provider.id,
        novelId: 'work',
        sourceType: 'production_clip',
        sourceId: 'clip',
        request: const VideoRequest(
          modelId: 'doubao-seedance-2-5-260628',
          prompt: 'bird',
          mode: VideoMode.first_frame,
          resolution: '720p',
          ratio: '16:9',
        ),
        inputs: [
          VideoSourceInput(
            file: file,
            assetId: 'hero',
            role: VideoInputRole.first_frame,
            mimeType: 'image/png',
          ),
        ],
      );
      await (db.update(db.assets)..where((row) => row.id.equals('hero'))).write(
        const AssetsCompanion(novelId: Value('other')),
      );
      await expectLater(
        tasks.submit(id, acknowledgeReferenceUpload: true),
        throwsA(
          isA<VideoException>().having(
            (error) => error.field,
            'field',
            'reference',
          ),
        ),
      );
      expect(posts, 0);
      expect(uploads, isEmpty);
    },
  );

  test(
    'non-Seedance models on the same provider still upload certified assets',
    () async {
      const vanRequest = VideoRequest(
        modelId: 'atlascloud/van-2.5',
        prompt: 'girl',
        mode: VideoMode.first_frame,
        resolution: '720p',
        ratio: '16:9',
        promptExtend: false,
      );
      provider = provider.copyWith(
        type: 'atlascloud',
        videoModels: [vanRequest.modelId],
      );
      await db.aiProviderDao.upsert(provider);
      final file = await certifiedHero();
      final tasks = make();
      final id = await tasks.create(
        providerId: provider.id,
        novelId: 'work',
        sourceType: 'production_clip',
        sourceId: 'clip',
        request: vanRequest,
        inputs: [
          VideoSourceInput(
            file: file,
            assetId: 'hero',
            role: VideoInputRole.first_frame,
            mimeType: 'image/png',
          ),
        ],
      );
      // 未配置云存储时走渠道上传，说明没有换成 asset://。
      await expectLater(
        tasks.submit(id, acknowledgeReferenceUpload: true),
        throwsA(
          isA<VideoException>()
              .having((e) => e.code, 'code', VideoErrorCode.authentication)
              .having((e) => e.field, 'field', 'reference_upload'),
        ),
      );
      expect(uploads.single.url.path, '/api/v1/model/uploadMedia');
      expect(posts, 0);
    },
  );

  group('Seedance draft completion', () {
    const draftRequest = VideoRequest(
      modelId: 'bytedance/seedance-2.5',
      prompt: 'original scene',
      mode: VideoMode.text,
      resolution: '480p',
      ratio: '16:9',
      audio: true,
    );
    late DateTime time;
    final bodies = <Map<String, dynamic>>[];
    setUp(() async {
      time = DateTime(2026, 10, 20);
      bodies.clear();
      provider = provider.copyWith(
        type: 'atlascloud',
        videoModels: [draftRequest.modelId],
      );
      await db.aiProviderDao.upsert(provider);
    });
    Future<http.Response> respond(http.Request r) async {
      if (r.method == 'POST') {
        bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode({
            'code': 200,
            'data': {'id': 'remote-${bodies.length}'},
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'code': 200,
          'data': {
            'status': 'completed',
            'outputs': ['https://results.test/${r.url.pathSegments.last}.mp4'],
          },
        }),
        200,
      );
    }

    VideoTaskService service() => make(respond: respond, now: () => time);
    Future<String> completePreview(VideoTaskService tasks) async {
      final id = await tasks.create(
        providerId: provider.id,
        novelId: 'work',
        sourceType: 'production_clip',
        sourceId: 'clip',
        request: draftRequest,
        draft: true,
      );
      await tasks.submit(id);
      await tasks.refresh(id);
      expect((await tasks.getTask(id))!.status, GenerationTaskStatus.completed);
      return id;
    }

    test(
      'production preview is one-shot and HD adopts automatically without losing the draft',
      () async {
        final contentDb = content.NovelContentDatabase.forTest(
          NativeDatabase.memory(),
        );
        final canvas = ProductionCanvasService(
          StoryboardService(contentDb),
          MediaLibraryService(db, MediaService(FfmpegRunner()), root),
          'work',
        );
        final results = ProductionResultService(db, (_) async => canvas);
        final tasks = make(
          now: () => time,
          respond: respond,
          beforeCreate: results.beforeCreate,
          beforeSubmit: results.beforeSubmit,
          recoverSources: results.recover,
        );
        try {
          final episode = (await ScreenplayService(
            contentDb,
          ).createInitialStructure()).episodeId;
          final clip = await canvas.shots.createVideo(
            episode,
            values: {
              'provider_id': provider.id,
              'model_id': draftRequest.modelId,
              'prompt': 'original scene',
              'resolution': '720p',
              'ratio': '16:9',
              'duration_ms': 5000,
            },
          );
          final node = await canvas.ensureShotNode(clip.id);
          final videoQueries = canvas.videoGenerationQueries;
          final commands = canvas.videoGenerationCommands(
            () async => tasks,
            results,
          );
          final preview = await videoQueries.preview(node.id, draft: true);
          expect(preview.draft, isTrue);
          expect(preview.request.resolution, '480p');
          final normal = await videoQueries.preview(node.id);
          expect(normal.draft, isFalse);
          expect(normal.request.resolution, '720p');
          expect((await canvas.shots.getShot(clip.id))!.resolution, '720p');
          const remote = (source: (sourceId: 'remote'), workId: 'work');
          expect(
            () => LocalVideoGenerationQueries(canvas, remote),
            throwsStateError,
          );
          final other = ProductionCanvasService(
            canvas.shots,
            canvas.library,
            'other',
          );
          final foreign = other.videoGenerationCommands(
            () async => tasks,
            results,
          );
          await expectLater(
            foreign.submit(clip.id, preview, acknowledgeReferenceUpload: false),
            throwsStateError,
          );
          await expectLater(
            commands.submit(
              'different',
              preview,
              acknowledgeReferenceUpload: false,
            ),
            throwsA(isA<StoryboardException>()),
          );
          expect(bodies, isEmpty);
          final prepared = <String>[];
          final draftId = await commands.submit(
            clip.id,
            preview,
            acknowledgeReferenceUpload: false,
            onPrepared: (id) async {
              expect(bodies, isEmpty);
              prepared.add(id);
            },
          );
          expect(prepared, [draftId]);
          expect(
            (await videoQueries.watchSource(clip.id).first).single.id,
            draftId,
          );
          expect(
            await other.videoGenerationQueries.watchSource(clip.id).first,
            isEmpty,
          );
          await expectLater(
            foreign.stopWaiting(clip.id, draftId),
            throwsA(isA<StoryboardException>()),
          );
          await expectLater(
            commands.retry('different', draftId),
            throwsA(isA<StoryboardException>()),
          );
          expect(
            (await tasks.getTask(draftId))!.status,
            GenerationTaskStatus.running,
          );
          await tasks.refresh(draftId);
          await results.recover();
          final draft = (await tasks.getTask(draftId))!;
          expect(
            (await canvas.shots.getShot(clip.id))!.adoptedAssetId,
            draft.resultAssetId,
          );
          await (contentDb.update(
            contentDb.productionClips,
          )..where((t) => t.id.equals(clip.id))).write(
            const content.ProductionClipsCompanion(
              prompt: Value('edited later'),
              modelId: Value('different-model'),
            ),
          );
          await expectLater(
            commands.completeDraft('different', draftId),
            throwsA(isA<StoryboardException>()),
          );
          await expectLater(
            foreign.completeDraft(clip.id, draftId),
            throwsA(isA<StoryboardException>()),
          );
          expect(bodies, hasLength(1));
          final hdId = await commands.completeDraft(clip.id, draftId);
          expect(
            (await canvas.shots.getShot(clip.id))!.adoptedAssetId,
            draft.resultAssetId,
          );
          final hd = (await tasks.getTask(hdId))!;
          expect(hd.videoRequest.prompt, draft.videoRequest.prompt);
          expect(hd.modelId, draft.modelId);
          await tasks.refresh(hdId);
          await results.recover();
          expect(
            (await canvas.shots.getShot(clip.id))!.adoptedAssetId,
            (await tasks.getTask(hdId))!.resultAssetId,
          );
          await expectLater(
            foreign.adopt(preview.target, draftId),
            throwsStateError,
          );
          await commands.adopt(preview.target, draftId);
          await results.recover();
          expect(
            (await canvas.shots.getShot(clip.id))!.adoptedAssetId,
            draft.resultAssetId,
          );
          expect(bodies, hasLength(2));
        } finally {
          await tasks.shutdown();
          await contentDb.close();
        }
      },
    );

    test(
      'draft and HD survive restart with separate assets and exactly one HD POST',
      () async {
        final first = service();
        final draftId = await completePreview(first);
        final draft = (await first.getTask(draftId))!;
        expect(draft.draft, isTrue);
        expect(bodies.single['draft'], isTrue);
        expect(bodies.single['resolution'], '480p');
        final hdId = await first.createDraftCompletion(draftId);
        final hd = (await first.getTask(hdId))!;
        expect(hd.draftTaskId, draftId);
        expect(hd.draft, isFalse);
        expect(hd.videoRequest.prompt, draftRequest.prompt);
        expect(hd.videoRequest.resolution, '1080p');
        await first.shutdown();
        final restarted = service();
        await restarted.start();
        expect(bodies, hasLength(1));
        await Future.wait([restarted.submit(hdId), restarted.submit(hdId)]);
        expect(bodies, hasLength(2));
        expect(bodies.last, {
          'model': 'bytedance/seedance-2.5/draft-complete',
          'draft_id': 'remote-1',
          'output_format': 'mp4',
        });
        await restarted.refresh(hdId);
        final completed = (await restarted.getTask(hdId))!;
        expect(completed.status, GenerationTaskStatus.completed);
        expect(completed.resultAssetId, isNot(draft.resultAssetId));
        expect(
          (await restarted.getTask(draftId))!.resultAssetId,
          draft.resultAssetId,
        );
        expect(await db.assetDao.getAsset(draft.resultAssetId!), isNotNull);
        expect(await db.assetDao.getAsset(completed.resultAssetId!), isNotNull);
      },
    );

    test(
      'two services cannot create competing HD tasks, including unknown submissions',
      () async {
        final first = service();
        final draftId = await completePreview(first);
        final second = service();
        Future<Object> attempt(VideoTaskService tasks) async {
          try {
            return await tasks.createDraftCompletion(draftId);
          } catch (error) {
            return error;
          }
        }

        final attempts = await Future.wait([attempt(first), attempt(second)]);
        expect(attempts.whereType<String>(), hasLength(1));
        expect(attempts.whereType<VideoException>(), hasLength(1));
        final hdId = attempts.whereType<String>().single;
        final uncertain = make(
          now: () => time,
          respond: (_) async => throw const SocketException('lost receipt'),
        );
        await expectLater(
          uncertain.submit(hdId),
          throwsA(isA<VideoException>()),
        );
        expect(
          (await first.getTask(hdId))!.status,
          GenerationTaskStatus.submission_unknown,
        );
        await expectLater(
          first.createDraftCompletion(draftId),
          throwsA(isA<VideoException>()),
        );
        expect(posts, 2);
      },
    );

    test(
      'expiry is checked both at creation and again before paid submission',
      () async {
        final tasks = service();
        final draftId = await completePreview(tasks);
        time = time
            .add(const Duration(days: 7))
            .subtract(const Duration(seconds: 1));
        final hdId = await tasks.createDraftCompletion(draftId);
        time = time.add(const Duration(seconds: 1));
        await expectLater(
          tasks.submit(hdId),
          throwsA(
            isA<VideoException>().having(
              (e) => e.field,
              'field',
              'draft_expired',
            ),
          ),
        );
        expect(
          (await tasks.getTask(hdId))!.status,
          GenerationTaskStatus.expired,
        );
        await expectLater(
          tasks.createDraftCompletion(draftId),
          throwsA(
            isA<VideoException>().having(
              (e) => e.field,
              'field',
              'draft_expired',
            ),
          ),
        );
        expect(bodies, hasLength(1));
        expect(
          (await tasks.getTask(draftId))!.status,
          GenerationTaskStatus.completed,
        );
      },
    );

    test('HD does not read or upload the original reference files', () async {
      await db
          .into(db.generationTasks)
          .insert(
            GenerationTasksCompanion.insert(
              id: 'draft-with-reference',
              kind: GenerationKind.video,
              novelId: 'work',
              sourceType: 'production_clip',
              sourceId: 'clip',
              providerId: provider.id,
              providerType: provider.type,
              modelId: draftRequest.modelId,
              draft: const Value(true),
              status: GenerationTaskStatus.completed,
              providerTaskId: const Value('original-remote-draft'),
              submittedAt: Value(time),
              requestJson: VideoGenerationRequest(
                VideoRequest(
                  modelId: draftRequest.modelId,
                  prompt: 'original @Image1',
                  originalPrompt: 'original input',
                  mode: VideoMode.reference,
                  resolution: '480p',
                  ratio: '16:9',
                  audio: true,
                  referenceSlots: const [
                    VideoReferenceSlot(
                      'missing-file',
                      VideoInputRole.reference_image,
                      '@Image1',
                    ),
                  ],
                ),
                capabilities: lookupVideoChannelModel(
                  provider.type,
                  draftRequest.modelId,
                )!.capabilities,
                inputs: const [
                  VideoInput(
                    role: VideoInputRole.reference_image,
                    assetId: 'missing-file',
                    mimeType: 'image/png',
                  ),
                ],
              ),
            ),
          );
      final tasks = service();
      final id = await tasks.createDraftCompletion('draft-with-reference');
      await tasks.submit(id);
      expect(bodies.single, {
        'model': 'bytedance/seedance-2.5/draft-complete',
        'draft_id': 'original-remote-draft',
        'output_format': 'mp4',
      });
      final saved = (await tasks.getTask(id))!;
      expect(saved.videoInputs.single.assetId, 'missing-file');
      expect(saved.videoRequest.referenceSlots.single.slot, '@Image1');
      expect(saved.videoRequest.originalPrompt, 'original input');
    });

    test(
      'unsupported channels and changed provider types fail before creating a paid task',
      () async {
        final tasks = service();
        final draftId = await completePreview(tasks);
        provider = provider.copyWith(type: 'openrouter');
        await db.aiProviderDao.upsert(provider);
        await expectLater(
          tasks.createDraftCompletion(draftId),
          throwsA(isA<VideoException>()),
        );
        await expectLater(
          tasks.create(
            providerId: provider.id,
            novelId: 'work',
            sourceType: 'production_clip',
            sourceId: 'other',
            request: draftRequest,
            draft: true,
          ),
          throwsA(isA<VideoException>()),
        );
        expect(await db.select(db.generationTasks).get(), hasLength(1));
      },
    );
  });

  test(
    'production video generates task IDs and blocks concurrent submissions',
    () async {
      final contentDb = content.NovelContentDatabase.forTest(
        NativeDatabase.memory(),
      );
      final approvals = AiToolApprovalController();
      final registry = ToolOperationRegistry();
      final submitted = Completer<void>();
      final response = Completer<http.Response>();
      final failedRun = Completer<void>();
      final video = make(
        respond: (_) async {
          if (!submitted.isCompleted) {
            submitted.complete();
          }
          return response.future;
        },
      );
      final operations = ToolOperationManager(
        ownerSessionId: 'session',
        registry: registry,
        gate: () => ToolPermissionGate(
          ToolPermissionService(db, episodeExists: (_, _) async => true),
          approvals,
          enabled: false,
        ),
        onChanged: (state) {
          if (!failedRun.isCompleted && state.runs.any((run) => run.terminal)) {
            failedRun.complete();
          }
        },
        onRecord: (_) {},
      );
      try {
        final episode = (await ScreenplayService(
          contentDb,
        ).createInitialStructure()).episodeId;
        final canvas = ProductionCanvasService(
          StoryboardService(contentDb),
          MediaLibraryService(db, MediaService(FfmpegRunner()), root),
          'work',
        );
        await canvas.ensureCanvas(episode);
        final clip = await canvas.shots.createVideo(
          episode,
          values: {
            'provider_id': provider.id,
            'model_id': request.modelId,
            'prompt': request.prompt,
            'ratio': request.ratio,
            'resolution': request.resolution,
            'duration_ms': 5000,
          },
        );
        await canvas.ensureShotNode(clip.id);
        final host = ProductionToolHost(
          canvas: canvas,
          images: _UnusedImages(),
          audio: _UnusedAudio(),
          video: () async => video,
          results: ProductionResultService(db, (_) async => canvas),
        );
        final context = ToolExecutionContext(
          sessionId: 'session',
          sourceTurnId: 'turn',
        );
        Future<Map<String, dynamic>> generate(String callId) => host.run(
          const RunCommandSpec(
            'production',
            'generate-video',
            RunPermission.required('generation.video'),
          ),
          {'clip_id': clip.id},
          context,
          operations,
          callId,
        );
        final receipts = await Future.wait([generate('one'), generate('two')]);
        await Future.wait([
          submitted.future,
          failedRun.future,
        ]).timeout(const Duration(seconds: 10));
        expect(receipts[0]['run_id'], isNot(receipts[1]['run_id']));
        expect(posts, 1);
        final tasks = await db.select(db.generationTasks).get();
        expect(tasks, hasLength(1));
        expect(tasks.single.id, matches(r'^gen_[A-Z0-9]{12}$'));
        expect(
          operations.state.runs.singleWhere((run) => !run.terminal).taskId,
          tasks.single.id,
        );
        expect(tasks.single.sourceId, clip.id);
        expect(tasks.single.status, GenerationTaskStatus.submitting);
        expect(
          operations.state.runs.where(
            (run) => run.status == ToolOperationStatus.failed,
          ),
          hasLength(1),
        );
        response.complete(
          http.Response(
            '{"error":{"code":"InvalidParameter","message":"test rejection"}}',
            400,
          ),
        );
        await Future.wait([
          for (final receipt in receipts)
            operations.wait(receipt['run_id'] as String, context),
        ]).timeout(const Duration(seconds: 10));
        final retry = await generate('retry-after-failure');
        await operations
            .wait(retry['run_id'] as String, context)
            .timeout(const Duration(seconds: 10));
        expect(posts, 2);
        final history = await db.select(db.generationTasks).get();
        expect(history, hasLength(2));
        expect(history.map((task) => task.id).toSet(), hasLength(2));
        expect(
          history.map((task) => task.id),
          everyElement(matches(r'^gen_[A-Z0-9]{12}$')),
        );
      } finally {
        if (!response.isCompleted) {
          response.complete(http.Response('{}', 400));
        }
        await video.shutdown();
        operations.dispose();
        registry.dispose();
        approvals.dispose();
        await contentDb.close();
      }
    },
  );

  test(
    'terminal output review failure is persisted without resubmission',
    () async {
      final service = make(
        respond: (r) async => http.Response(
          jsonEncode(
            r.method == 'POST'
                ? {'id': 'original'}
                : {
                    'status': 'failed',
                    'error': {
                      'code':
                          'OutputVideoSensitiveContentDetected.PolicyViolation',
                      'message': 'private diagnostic',
                    },
                  },
          ),
          200,
        ),
      );
      final id = await service.create(
        id: 'output-review',
        novelId: 'work',
        sourceType: 'production_clip',
        sourceId: 'clip',
        providerId: provider.id,
        request: request,
      );
      await service.submit(id);
      await service.refresh(id);
      final task = (await service.getTask(id))!;
      expect(task.status, GenerationTaskStatus.failed);
      expect(task.errorCode, 'upstream_failed');
      expect(task.errorMessage, LocaleKeys.aiOutputCopyrightRejected);
      expect(
        task.errorDetail,
        'OutputVideoSensitiveContentDetected.PolicyViolation: private diagnostic',
      );
      await service.refresh(id);
      expect(posts, 1);
      expect(queries, 1);
    },
  );

  test(
    'persisted cancellation prevents uploading task resubmission after database reopen',
    () async {
      final first = make();
      final id = await first.create(
        id: 'cancelled-request',
        novelId: 'work',
        sourceType: 'production_clip',
        sourceId: 'clip',
        providerId: provider.id,
        request: request,
      );
      await db.generationTaskDao.transition(
        id,
        {GenerationTaskStatus.prepared},
        GenerationTasksCompanion(
          status: const Value(GenerationTaskStatus.uploading),
          cancelRequestedAt: Value(DateTime.now()),
        ),
      );
      first.dispose();
      await db.close();
      db = _RecoveryDatabase(NativeDatabase(File('${root.path}/app.sqlite')));
      final restarted = make();
      await restarted.start();
      expect(
        (await restarted.getTask(id))!.status,
        GenerationTaskStatus.cancelled,
      );
      expect(
        await restarted.create(
          id: id,
          novelId: 'work',
          sourceType: 'production_clip',
          sourceId: 'clip',
          providerId: provider.id,
          request: request,
        ),
        id,
      );
      await expectLater(
        restarted.create(
          id: id,
          novelId: 'work',
          sourceType: 'production_clip',
          sourceId: 'clip',
          providerId: provider.id,
          request: VideoRequest.fromJson({
            ...request.toJson(),
            'prompt': 'changed after restart',
          }),
        ),
        throwsA(isA<VideoException>()),
      );
      await restarted.submit(id);
      expect(posts, 0);
      expect((await restarted.getTask(id))!.resultAssetId, isNull);
      expect((await restarted.getTask(id))!.cancelRequestedAt, isNotNull);
    },
  );
  test(
    'persisted cancellation between uploading and submit prevents POST',
    () async {
      final service = make();
      final id = await service.create(
        id: 'cancel-upload',
        novelId: 'work',
        sourceType: 'production_clip',
        sourceId: 'clip',
        providerId: provider.id,
        request: request,
      );
      db.generationTaskDao.afterUploading = () =>
          db.generationTaskDao.requestCancellation(id);
      await service.submit(id);
      expect(posts, 0);
      expect(
        (await service.getTask(id))!.status,
        GenerationTaskStatus.cancelled,
      );
    },
  );

  test(
    'OpenRouter resumes polling and authenticated download without resubmitting',
    () async {
      const openRouterRequest = VideoRequest(
        modelId: 'google/veo-3.1',
        prompt: 'bird',
        mode: VideoMode.text,
        resolution: '720p',
        ratio: '16:9',
        durationSeconds: 6,
        audio: true,
      );
      provider = provider.copyWith(
        type: 'openrouter',
        baseUrl: 'https://ignored.invalid',
        videoModels: [openRouterRequest.modelId],
      );
      await db.aiProviderDao.upsert(provider);
      final submitting = make(
        respond: (r) async {
          expect(r.url.toString(), 'https://openrouter.ai/api/v1/videos');
          return http.Response('{"id":"router-job","status":"pending"}', 202);
        },
      );
      final id = await submitting.create(
        novelId: 'work',
        sourceType: 'storyboard_shot',
        sourceId: 'shot',
        providerId: provider.id,
        request: openRouterRequest,
      );
      await submitting.submit(id);
      submitting.dispose();
      final restarted = make(
        respond: (r) async {
          expect(r.method, 'GET');
          expect(
            r.url.toString(),
            'https://openrouter.ai/api/v1/videos/router-job',
          );
          return http.Response('{"id":"router-job","status":"completed"}', 200);
        },
        download: (r) async {
          expect(
            r.url.toString(),
            'https://openrouter.ai/api/v1/videos/router-job/content',
          );
          expect(r.headers['Authorization'], 'Bearer key');
          expect(r.followRedirects, false);
          return http.Response.bytes([1, 2, 3, 4], 200);
        },
      );
      await restarted.refresh(id);
      expect(
        (await restarted.getTask(id))!.status,
        GenerationTaskStatus.completed,
      );
      expect(posts, 1);
      expect(queries, 1);
    },
  );

  test(
    'Volcengine submits and resumes video jobs through the fixed Ark route',
    () async {
      provider = provider.copyWith(
        type: 'volcengine',
        baseUrl: 'https://override.example/v1',
      );
      await db.aiProviderDao.upsert(provider);
      final service = make(
        respond: (r) async {
          expect(r.method, 'POST');
          expect(
            r.url.toString(),
            'https://ark.cn-beijing.volces.com/api/v3/contents/generations/tasks',
          );
          expect(r.headers['Authorization'], 'Bearer key');
          expect((jsonDecode(r.body) as Map)['model'], request.modelId);
          return http.Response('{"id":"domestic-task"}', 200);
        },
      );
      final id = await service.create(
        novelId: 'work',
        sourceType: 'storyboard_shot',
        sourceId: 'shot',
        providerId: provider.id,
        request: request,
      );
      await service.submit(id);
      service.dispose();
      final restarted = make(
        respond: (r) async {
          expect(r.method, 'GET');
          expect(
            r.url.toString(),
            'https://ark.cn-beijing.volces.com/api/v3/contents/generations/tasks/domestic-task',
          );
          expect(r.headers['Authorization'], 'Bearer key');
          return http.Response(
            '{"status":"succeeded","content":{"video_url":"https://results.test/result.mp4"}}',
            200,
          );
        },
      );
      await restarted.refresh(id);
      expect(
        (await restarted.getTask(id))!.status,
        GenerationTaskStatus.completed,
      );
      expect(posts, 1);
      expect(queries, 1);
    },
  );

  test(
    'AtlasCloud restores the original prediction and downloads without resubmitting',
    () async {
      const atlasRequest = VideoRequest(
        modelId: 'bytedance/seedance-2.5',
        prompt: 'bird',
        mode: VideoMode.text,
        resolution: '720p',
        ratio: '16:9',
        audio: true,
      );
      provider = provider.copyWith(
        type: 'atlascloud',
        videoModels: [atlasRequest.modelId],
      );
      await db.aiProviderDao.upsert(provider);
      final service = make(
        respond: (r) async {
          expect(r.method, 'POST');
          expect(
            r.url.toString(),
            'https://api.atlascloud.ai/api/v1/model/generateVideo',
          );
          expect(
            (jsonDecode(r.body) as Map)['model'],
            'bytedance/seedance-2.5/text-to-video',
          );
          return http.Response(
            '{"code":200,"data":{"id":"atlas-task","status":"processing"}}',
            200,
          );
        },
      );
      final id = await service.create(
        novelId: 'work',
        sourceType: 'storyboard_shot',
        sourceId: 'shot',
        providerId: provider.id,
        request: atlasRequest,
      );
      await service.submit(id);
      service.dispose();
      final restarted = make(
        respond: (r) async {
          expect(r.method, 'GET');
          expect(
            r.url.toString(),
            'https://api.atlascloud.ai/api/v1/model/prediction/atlas-task',
          );
          expect(r.headers['Authorization'], 'Bearer key');
          return http.Response(
            '{"code":200,"data":{"id":"atlas-task","status":"completed","outputs":["https://results.test/result.mp4"]}}',
            200,
          );
        },
        download: (r) async {
          expect(r.headers.containsKey('Authorization'), false);
          return http.Response.bytes([1, 2, 3, 4], 200);
        },
      );
      await restarted.refresh(id);
      final task = (await restarted.getTask(id))!;
      expect(task.status, GenerationTaskStatus.completed);
      expect(task.providerTaskId, 'atlas-task');
      expect(posts, 1);
      expect(queries, 1);
    },
  );

  test('Agnes China restores video polling after restart', () async {
    const agnesRequest = VideoRequest(
      modelId: 'agnes-video-2.5-flash',
      prompt: 'bird',
      mode: VideoMode.text,
      resolution: '720P',
      ratio: '16:9',
    );
    provider = provider.copyWith(
      type: 'agnes',
      baseUrl: agnesChinaBaseUrl,
      videoModels: [agnesRequest.modelId],
    );
    await db.aiProviderDao.upsert(provider);
    final service = make(
      respond: (r) async {
        expect(r.method, 'POST');
        expect(r.url.toString(), 'https://api.agnes-ai.cn/v1/videos');
        expect((jsonDecode(r.body) as Map)['model'], agnesRequest.modelId);
        return http.Response('{"id":"task-id","video_id":"video-id"}', 200);
      },
    );
    final id = await service.create(
      novelId: 'work',
      sourceType: 'storyboard_shot',
      sourceId: 'shot',
      providerId: provider.id,
      request: agnesRequest,
    );
    await service.submit(id);
    service.dispose();
    final restarted = make(
      respond: (r) async {
        expect(r.method, 'GET');
        expect(r.url.host, 'api.agnes-ai.cn');
        expect(r.url.path, '/agnesapi');
        expect(r.url.queryParameters, {
          'video_id': 'video-id',
          'model_name': agnesRequest.modelId,
        });
        return http.Response(
          '{"status":"completed","internal_status":"pending","url":"https://results.test/result.mp4"}',
          200,
        );
      },
    );
    await restarted.refresh(id);
    final task = (await restarted.getTask(id))!;
    expect(task.status, GenerationTaskStatus.completed);
    expect(task.providerTaskId, 'video-id');
    expect(posts, 1);
    expect(queries, 1);
  });

  test(
    'source state failure preserves prepared identity and requires explicit submission after restart',
    () async {
      final service = make(
        beforeSubmit: (_) async {
          throw StateError('content database offline');
        },
      );
      final id = await service.create(
        id: 'source-state',
        novelId: 'work',
        sourceType: 'storyboard_shot',
        sourceId: 'shot',
        providerId: provider.id,
        request: request,
      );
      await expectLater(service.submit(id), throwsStateError);
      expect(posts, 0);
      expect(
        (await service.getTask(id))!.status,
        GenerationTaskStatus.prepared,
      );
      expect((await service.getTask(id))!.errorCode, 'source_state_pending');
      var recovered = 0;
      final restarted = make(
        beforeSubmit: (_) async {},
        recoverSources: () async {
          recovered++;
        },
      );
      restarted.setOnline(false);
      await restarted.start();
      expect(recovered, 1);
      expect(posts, 0);
      expect((await restarted.getTask(id))!.errorCode, 'source_state_pending');
      restarted.setOnline(true);
      await restarted.submit(id);
      expect(posts, 1);
      expect((await restarted.getTask(id))!.providerTaskId, 'original');
    },
  );

  test(
    'configuration pause between uploading write and reread blocks POST',
    () async {
      final service = make();
      final id = await service.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'test-shot',
        id: 'upload-race',
        providerId: provider.id,
        request: request,
      );
      db.generationTaskDao.afterUploading = () async {
        await db.aiProviderDao.upsert(provider.copyWith(apiKey: 'replacement'));
      };
      await service.submit(id);
      expect(posts, 0);
      expect(
        (await service.getTask(id))!.status,
        GenerationTaskStatus.action_required,
      );
      await service.resumeAfterConfigurationFixed(id);
      expect((await service.getTask(id))!.status, GenerationTaskStatus.running);
      expect(posts, 1);
    },
  );

  for (final status in [400, 401, 409, 429]) {
    test(
      'HTTP $status rejection marks task failed and allows creating a new task',
      () async {
        var reject = true;
        final service = make(
          respond: (_) async => reject
              ? http.Response(
                  '{"error":{"message":"request rejected"}}',
                  status,
                )
              : http.Response('{"id":"retried"}', 200),
        );
        final id = await service.create(
          novelId: 'test-novel',
          sourceType: 'storyboard_shot',
          sourceId: 'test-shot',
          providerId: provider.id,
          request: request,
        );
        await expectLater(service.submit(id), throwsA(isA<VideoException>()));
        final failed = (await service.getTask(id))!;
        expect(failed.status, GenerationTaskStatus.failed);
        expect(failed.providerTaskId, isNull);
        expect(GenerationTaskDao.blocksSource(failed), isFalse);
        expect(posts, 1);

        reject = false;
        final nextId = await service.create(
          novelId: 'test-novel',
          sourceType: 'storyboard_shot',
          sourceId: 'test-shot',
          providerId: provider.id,
          request: request,
        );
        await service.submit(nextId);
        final task = (await service.getTask(nextId))!;
        expect(task.status, GenerationTaskStatus.running);
        expect(task.providerTaskId, 'retried');
        expect(task.errorCode, isNull);
        expect(posts, 2);
      },
    );
  }

  for (final hasSubmissionTime in [false, true]) {
    test(
      'retry preserves unknown submission with timestamp=$hasSubmissionTime',
      () async {
        final service = make();
        final id = await service.create(
          novelId: 'test-novel',
          sourceType: 'storyboard_shot',
          sourceId: 'test-shot',
          providerId: provider.id,
          request: request,
        );
        await db.generationTaskDao.transition(
          id,
          {GenerationTaskStatus.prepared},
          GenerationTasksCompanion(
            status: const Value(GenerationTaskStatus.action_required),
            submittedAt: Value(hasSubmissionTime ? DateTime.now() : null),
            errorCode: Value(
              hasSubmissionTime
                  ? 'unavailable'
                  : 'provider_configuration_changed',
            ),
          ),
        );
        await service.resumeAfterConfigurationFixed(id);
        expect(
          (await service.getTask(id))!.status,
          GenerationTaskStatus.submission_unknown,
        );
        expect(posts, 0);
      },
    );
  }

  for (final anomaly in ['{"status":"succeeded"}', '{"status":"UNKNOWN"}']) {
    test('explicit refresh reconciles original ID after $anomaly', () async {
      var anomalous = true;
      final events = <MediaGenerationEvent>[];
      final service = make(
        onGenerationEvent: (_, event) async => events.add(event),
        respond: (r) async {
          if (r.method == 'POST') {
            return http.Response('{"id":"original"}', 200);
          }
          expect(r.url.path, endsWith('/original'));
          return http.Response(
            anomalous
                ? anomaly
                : '{"status":"succeeded","content":{"video_url":"https://results.test/result.mp4"}}',
            200,
          );
        },
      );
      final id = await service.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'test-shot',
        id: 'reconcile',
        providerId: provider.id,
        request: request,
      );
      await service.submit(id);
      await service.refresh(id);
      expect(
        (await service.getTask(id))!.status,
        anomaly.contains('UNKNOWN')
            ? GenerationTaskStatus.reconciliation_required
            : GenerationTaskStatus.running,
      );
      anomalous = false;
      await service.refresh(id);
      expect(
        (await service.getTask(id))!.status,
        GenerationTaskStatus.completed,
      );
      expect((await service.getTask(id))!.providerTaskId, 'original');
      expect(posts, 1);
      expect(queries, 2);
      expect(events, [
        MediaGenerationEvent.attempted,
        MediaGenerationEvent.accepted,
        MediaGenerationEvent.query_interrupted,
        MediaGenerationEvent.succeeded,
        MediaGenerationEvent.saved,
      ]);
    });
  }

  test(
    'resume while POST pending preserves pause and accepted receipt',
    () async {
      final pending = Completer<http.Response>();
      final started = Completer<void>();
      final service = make(
        respond: (r) async {
          if (r.method == 'POST') {
            started.complete();
            return pending.future;
          }
          expect(r.url.path, endsWith('/original'));
          return http.Response(
            '{"status":"succeeded","content":{"video_url":"https://results.test/result.mp4"}}',
            200,
          );
        },
      );
      final id = await service.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'test-shot',
        id: 'resume-race',
        providerId: provider.id,
        request: request,
      );
      final submission = service.submit(id);
      await started.future;
      await db.aiProviderDao.upsert(provider.copyWith(apiKey: 'replacement'));
      await db.aiProviderDao.upsert(provider);
      await service.resumeAfterConfigurationFixed(id);
      pending.complete(http.Response('{"id":"original"}', 200));
      await submission;
      final task = (await service.getTask(id))!;
      expect(task.providerTaskId, 'original');
      expect(task.status, GenerationTaskStatus.action_required);
      expect(task.nextPollAt, isNull);
      await service.resumeAfterConfigurationFixed(id);
      expect(
        (await service.getTask(id))!.status,
        GenerationTaskStatus.completed,
      );
      expect(posts, 1);
      expect(queries, 1);
    },
  );

  test(
    'query missing result fields retains the receipt and schedules a GET retry',
    () async {
      final service = make(
        respond: (r) async => http.Response(
          r.method == 'POST' ? '{"id":"original"}' : '{"status":"succeeded"}',
          200,
        ),
      );
      final id = await service.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'test-shot',
        id: 'missing-fields',
        providerId: provider.id,
        request: request,
      );
      await service.submit(id);
      await service.refresh(id);
      final task = (await service.getTask(id))!;
      expect(task.status, GenerationTaskStatus.running);
      expect(task.nextPollAt, isNotNull);
      expect(task.errorCode, 'invalid_response');
      expect(posts, 1);
    },
  );

  test(
    'Wan UNKNOWN after its query window expires without resubmission',
    () async {
      final qwen = provider.copyWith(
        id: 'qwen-test',
        type: 'qwen',
        baseUrl: qwenDefaultBaseUrl,
        videoModels: ['wan3.0-video'],
      );
      await db.aiProviderDao.upsert(qwen);
      const wanRequest = VideoRequest(
        modelId: 'wan3.0-video',
        prompt: 'bird',
        mode: VideoMode.text,
        resolution: '720P',
        ratio: '16:9',
        audio: true,
        promptExtend: true,
      );
      await db.generationTaskDao.create(
        GenerationTasksCompanion.insert(
          novelId: 'test-novel',
          sourceType: 'storyboard_shot',
          sourceId: 'test-shot',
          id: 'expired',
          providerId: qwen.id,
          providerType: 'qwen',
          modelId: wanRequest.modelId,
          status: GenerationTaskStatus.running,
          requestJson: VideoGenerationRequest(wanRequest, inputs: []),
          providerTaskId: const Value('original'),
          pollingUrl: const Value(
            'https://maas.qianwenaiapi.com/api/v1/tasks/original',
          ),
          submittedAt: Value(DateTime.now().subtract(const Duration(days: 2))),
          kind: GenerationKind.video,
        ),
      );
      final service = make(
        respond: (_) async => http.Response(
          '{"output":{"task_id":"original","task_status":"UNKNOWN"}}',
          200,
        ),
      );
      await service.refresh('expired');
      expect(
        (await service.getTask('expired'))!.status,
        GenerationTaskStatus.expired,
      );
      expect(posts, 0);
    },
  );

  test('APIBar recovers by local ID and resumes polling by remote ID', () async {
    registerApiBarFixture();
    provider = aiProviderBuiltinById(
      'apibar',
    )!.copyWith(enabled: true, apiKey: 'key', videoModels: ['seedance-2.6']);
    await db.aiProviderDao.upsert(provider);
    late final String id;
    final service = make(
      respond: (r) async {
        expect(r.headers['Authorization'], 'Bearer key');
        expect(r.headers['Idempotency-Key'], id);
        if (r.method == 'POST') {
          expect(r.url.path, '/v1/videos');
          throw http.ClientException('lost receipt');
        }
        expect(r.method, 'GET');
        expect(r.url.path, '/v1/tasks/lookup');
        expect(r.body, isEmpty);
        return http.Response(
          '{"type":"video","model":"seedance-2.6","task_id":"remote","status":"submitting"}',
          202,
        );
      },
    );
    id = await service.create(
      novelId: 'work',
      sourceType: 'production_clip',
      sourceId: 'clip',
      providerId: provider.id,
      request: const VideoRequest(
        modelId: 'seedance-2.6',
        prompt: 'Bird',
        mode: VideoMode.text,
        resolution: '720p',
        ratio: '16:9',
        audio: true,
      ),
    );
    await service.submit(id);
    expect((await service.getTask(id))!.providerTaskId, 'remote');
    service.dispose();
    final restarted = make(
      respond: (r) async {
        expect(r.method, 'GET');
        expect(r.url.path, '/v1/videos/remote');
        expect(r.headers['Idempotency-Key'], isNull);
        return http.Response('{"task_id":"remote","status":"submitting"}', 202);
      },
    );
    await restarted.submit(id);
    await restarted.refresh(id);
    expect((await restarted.getTask(id))!.status, GenerationTaskStatus.running);
    expect(posts, 1);
    expect(queries, 2);
  });

  test(
    'two service starts query same ID and complete local result without a second POST',
    () async {
      final first = make();
      final id = await first.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'test-shot',
        id: 'restart',
        providerId: provider.id,
        request: request,
      );
      await first.submit(id);
      first.dispose();
      await db.close();
      db = _RecoveryDatabase(NativeDatabase(File('${root.path}/app.sqlite')));
      final second = make();
      await second.start();
      await second.refresh(id);
      final task = (await second.getTask(id))!;
      expect(task.status, GenerationTaskStatus.completed);
      expect(task.providerTaskId, 'original');
      expect(posts, 1);
      expect(queries, 1);
      expect(await File('${root.path}/${task.path}').readAsBytes(), [
        1,
        2,
        3,
        4,
      ]);
    },
  );
  test(
    'HTTP 503 fails the submission and never resubmits after restart',
    () async {
      final lines = <String>[];
      final originalDebugPrint = debugPrint;
      debugPrint = (message, {wrapWidth}) {
        if (message != null) {
          lines.add(message);
        }
      };
      addTearDown(() => debugPrint = originalDebugPrint);
      final events = <MediaGenerationEvent>[];
      final service = make(
        respond: (_) async =>
            http.Response('{"error":{"message":"No available channel"}}', 503),
        onGenerationEvent: (_, event) async => events.add(event),
      );
      final id = await service.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'test-shot',
        providerId: provider.id,
        request: request,
      );
      await expectLater(service.submit(id), throwsA(isA<VideoException>()));
      final task = (await service.getTask(id))!;
      expect(task.status, GenerationTaskStatus.failed);
      expect(task.errorCode, 'unavailable');
      expect(events, [
        MediaGenerationEvent.attempted,
        MediaGenerationEvent.submit_unknown,
      ]);
      expect(
        lines.where(
          (line) =>
              line.contains('[VideoClient]') &&
              line.contains('type=VideoException'),
        ),
        hasLength(1),
      );
      final taskLogs = lines
          .where((line) => line.contains('[VideoTasks]'))
          .toList();
      expect(taskLogs, hasLength(1));
      expect(taskLogs.single, contains('id=$id'));
      expect(taskLogs.single, contains('status=503'));
      expect(taskLogs.single, contains('detail=No available channel'));

      expect(task.errorMessage, LocaleKeys.aiProviderChannelUnavailable);
      expect(task.errorDetail, contains('No available channel'));
      expect(task.providerTaskId, isNull);
      expect(GenerationTaskDao.blocksSource(task), false);
      service.dispose();
      final restarted = make();
      await restarted.start();
      await restarted.submit(id);
      await restarted.refresh(id);
      expect(
        (await restarted.getTask(id))!.status,
        GenerationTaskStatus.failed,
      );
      expect(posts, 1);
      expect(queries, 0);
    },
  );
  test(
    'malformed query retries automatically and recovers the same task after restart',
    () async {
      var time = DateTime(2026, 11, 14);
      var broken = true;
      final service = make(
        now: () => time,
        respond: (r) async => http.Response(
          r.method == 'POST'
              ? '{"id":"original"}'
              : broken
              ? '{"base_resp":{"status_code":1000}}'
              : '{"status":"running"}',
          200,
        ),
      );
      final id = await service.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'test-shot',
        providerId: provider.id,
        request: request,
      );
      await service.submit(id);
      await service.refresh(id);
      final failed = (await service.getTask(id))!;
      expect(failed.status, GenerationTaskStatus.running);
      expect(failed.errorCode, 'invalid_response');
      expect(failed.providerTaskId, 'original');
      broken = false;
      time = failed.nextPollAt!.add(const Duration(seconds: 1));
      await service.refreshDue();
      expect((await service.getTask(id))!.errorCode, isNull);
      expect(posts, 1);
      expect(queries, 2);
      service.dispose();
      await db.generationTaskDao.transition(
        id,
        {GenerationTaskStatus.running},
        const GenerationTasksCompanion(
          status: Value(GenerationTaskStatus.reconciliation_required),
          errorCode: Value('invalid_response'),
          nextPollAt: Value(null),
        ),
      );
      final resumed = make(now: () => time);
      await resumed.start();
      expect(
        (await resumed.getTask(id))!.status,
        GenerationTaskStatus.completed,
      );
      expect((await resumed.getTask(id))!.providerTaskId, 'original');
      expect(posts, 1);
    },
  );

  test('video polling uses requested duration and elapsed time', () async {
    var time = DateTime(2026, 12, 29);
    final service = make(
      now: () => time,
      respond: (r) async => http.Response(
        r.method == 'POST' ? '{"id":"original"}' : '{"status":"running"}',
        200,
      ),
    );
    final id = await service.create(
      novelId: 'test-novel',
      sourceType: 'storyboard_shot',
      sourceId: 'test-shot',
      providerId: provider.id,
      request: VideoRequest(
        modelId: request.modelId,
        prompt: request.prompt,
        mode: request.mode,
        resolution: request.resolution,
        ratio: request.ratio,
        durationSeconds: 15,
        audio: request.audio,
      ),
    );
    await service.submit(id);
    for (final delay in [200, 100, 67, 33, 33]) {
      final next = (await service.getTask(id))!.nextPollAt!;
      expect(next.difference(time).inSeconds, delay);
      time = next;
      await service.refreshDue();
    }
    expect(posts, 1);
    expect(queries, 5);
  });

  test(
    'only restored videos bypass the initial wait and retain server backoff',
    () async {
      var time = DateTime(2026, 12, 29);
      final first = make(now: () => time);
      final id = await first.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'test-shot',
        providerId: provider.id,
        request: request,
      );
      await first.submit(id);
      await first.start();
      expect(queries, 0);
      await first.shutdown();
      final restored = make(
        now: () => time,
        respond: (_) async =>
            http.Response('{}', 408, headers: {'retry-after': '120'}),
      );
      await restored.start();
      expect(queries, 1);
      expect(
        (await restored.getTask(id))!.nextPollAt,
        time.add(const Duration(seconds: 120)),
      );
      await restored.shutdown();
      final resumed = make(now: () => time);
      await resumed.start();
      expect(queries, 1);
      time = time.add(const Duration(seconds: 120));
      await resumed.refreshDue();
      expect(
        (await resumed.getTask(id))!.status,
        GenerationTaskStatus.completed,
      );
      expect(queries, 2);
      expect(posts, 1);
    },
  );

  test(
    'polling HTTP 503 retains the receipt and clears the error after recovery',
    () async {
      var unavailable = true;
      final service = make(
        respond: (r) async {
          if (r.method == 'POST') {
            return http.Response('{"id":"original"}', 200);
          }
          return unavailable
              ? http.Response(
                  '{"error":{"message":"No available channel"}}',
                  503,
                  headers: {'retry-after': '120'},
                )
              : http.Response('{"status":"running"}', 200);
        },
      );
      final id = await service.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'test-shot',
        providerId: provider.id,
        request: request,
      );
      await service.submit(id);
      final before = DateTime.now();
      await service.refresh(id);
      final task = (await service.getTask(id))!;
      expect(task.status, GenerationTaskStatus.running);
      expect(task.providerTaskId, 'original');
      expect(task.errorMessage, LocaleKeys.aiProviderChannelUnavailable);
      expect(task.errorDetail, contains('No available channel'));
      expect(
        task.nextPollAt!.difference(before).inSeconds,
        greaterThanOrEqualTo(119),
      );
      unavailable = false;
      await service.refresh(id);
      final recovered = (await service.getTask(id))!;
      expect(recovered.errorCode, isNull);
      expect(recovered.errorMessage, isNull);
      expect(posts, 1);
      expect(queries, 2);
    },
  );
  test(
    'uncertain submission stays unknown after restart but allows a new generation',
    () async {
      final service = make(
        respond: (_) => throw TimeoutException('lost response'),
      );
      final id = await service.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'test-shot',
        id: 'unknown',
        providerId: provider.id,
        request: request,
      );
      await expectLater(service.submit(id), throwsA(isA<VideoException>()));
      expect(
        (await service.getTask(id))!.status,
        GenerationTaskStatus.submission_unknown,
      );
      service.dispose();
      final restored = make();
      await restored.start();
      await restored.submit(id);
      await restored.refresh(id);
      expect(posts, 1);
      expect(queries, 0);
      final redo = await restored.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'test-shot',
        providerId: provider.id,
        request: request,
      );
      await restored.submit(redo);
      expect(posts, 2);
      expect(
        (await restored.getTask(redo))!.status,
        GenerationTaskStatus.running,
      );
      expect(
        (await restored.getTask(id))!.status,
        GenerationTaskStatus.submission_unknown,
      );
    },
  );
  test('crash in submitting before receipt never regenerates', () async {
    final service = make();
    final id = await service.create(
      novelId: 'test-novel',
      sourceType: 'storyboard_shot',
      sourceId: 'test-shot',
      id: 'crash',
      providerId: provider.id,
      request: request,
    );
    await db.generationTaskDao.transition(
      id,
      {GenerationTaskStatus.prepared},
      const GenerationTasksCompanion(
        status: Value(GenerationTaskStatus.submitting),
      ),
    );
    await service.start();
    expect(
      (await service.getTask(id))!.status,
      GenerationTaskStatus.submission_unknown,
    );
    expect(posts, 0);
  });
  test(
    'final file after atomic rename is registered without any HTTP',
    () async {
      final service = make();
      final id = await service.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'test-shot',
        id: 'rename',
        providerId: provider.id,
        request: request,
      );
      await service.submit(id);
      await db.generationTaskDao.transition(
        id,
        {GenerationTaskStatus.running},
        const GenerationTasksCompanion(
          status: Value(GenerationTaskStatus.saving),
          outputHash: Value('obsolete-output-hash'),
        ),
      );
      final result = File(
        '${root.path}/file_workspaces/test-novel/videos/$id.mp4',
      );
      await result.parent.create(recursive: true);
      await result.writeAsBytes([4, 3, 2, 1]);
      await service.start();
      expect(
        (await service.getTask(id))!.status,
        GenerationTaskStatus.completed,
      );
      expect(queries, 0);
    },
  );
  test(
    'changed models preserve tasks; key change pauses; explicit resume queries original',
    () async {
      final service = make();
      final id = await service.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'test-shot',
        id: 'config',
        providerId: provider.id,
        request: request,
      );
      await service.submit(id);
      await db.aiProviderDao.upsert(
        provider.copyWith(models: ['another'], videoModels: []),
      );
      expect((await service.getTask(id))!.status, GenerationTaskStatus.running);
      await db.aiProviderDao.upsert(provider.copyWith(apiKey: 'replacement'));
      expect(
        (await service.getTask(id))!.status,
        GenerationTaskStatus.action_required,
      );
      await service.refresh(id);
      expect(queries, 0);
      await service.resumeAfterConfigurationFixed(id);
      expect(queries, 1);
      expect(posts, 1);
      expect((await service.getTask(id))!.providerTaskId, 'original');
    },
  );

  test(
    'normalizing a legacy Qwen default does not pause an unchanged endpoint',
    () async {
      final qwen = provider.copyWith(
        id: 'legacy-qwen',
        type: 'qwen',
        baseUrl: 'https://dashscope.aliyuncs.com/apps/anthropic',
      );
      await db.aiProviderDao.upsert(qwen);
      await db.generationTaskDao.create(
        GenerationTasksCompanion.insert(
          novelId: 'test-novel',
          sourceType: 'storyboard_shot',
          sourceId: 'test-shot',
          id: 'legacy-url',
          providerId: qwen.id,
          providerType: qwen.type,
          modelId: request.modelId,
          status: GenerationTaskStatus.running,
          requestJson: VideoGenerationRequest(request, inputs: []),
          kind: GenerationKind.video,
        ),
      );
      await db.aiProviderDao.upsert(
        qwen.copyWith(baseUrl: qwenDefaultBaseUrl, models: ['new-default']),
      );
      expect(
        (await db.generationTaskDao.getById('legacy-url'))!.status,
        GenerationTaskStatus.running,
      );
    },
  );
  test(
    'paused and unconfirmed video tasks never block new generation on the same source',
    () async {
      Future<bool> blocks(
        String id, {
        GenerationTaskStatus status = GenerationTaskStatus.action_required,
        String? providerTaskId,
        String? errorCode,
      }) async {
        await db.generationTaskDao.create(
          GenerationTasksCompanion.insert(
            novelId: 'test-novel',
            sourceType: 'storyboard_shot',
            sourceId: id,
            id: id,
            providerId: provider.id,
            providerType: provider.type,
            modelId: request.modelId,
            status: status,
            requestJson: VideoGenerationRequest(request, inputs: []),
            kind: GenerationKind.video,
            providerTaskId: Value(providerTaskId),
            errorCode: Value(errorCode),
          ),
        );
        return GenerationTaskDao.blocksSource(
          (await db.generationTaskDao.getById(id))!,
        );
      }

      expect(await blocks('unsent', errorCode: 'unavailable'), isFalse);
      expect(
        await blocks('in-flight', errorCode: 'provider_configuration_changed'),
        isFalse,
      );
      expect(
        await blocks(
          'stopped-wait',
          providerTaskId: 'original',
          errorCode: 'local_wait_cancelled',
        ),
        isFalse,
      );
      expect(
        await blocks(
          'reconcile',
          status: GenerationTaskStatus.reconciliation_required,
          providerTaskId: 'original',
          errorCode: 'upstream_unknown',
        ),
        isFalse,
      );
      expect(
        await blocks('running-task', status: GenerationTaskStatus.running),
        isTrue,
      );

      final service = make();
      final replacement = await service.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'stopped-wait',
        id: 'replacement',
        providerId: provider.id,
        request: request,
      );
      expect(
        (await service.getTask(replacement))!.status,
        GenerationTaskStatus.prepared,
      );
      expect(
        (await service.getTask('stopped-wait'))!.status,
        GenerationTaskStatus.action_required,
      );
    },
  );
  test(
    'in-flight receipt records identity but cannot overwrite configuration pause',
    () async {
      final pending = Completer<http.Response>();
      final started = Completer<void>();
      final service = make(
        respond: (r) {
          started.complete();
          return pending.future;
        },
      );
      final id = await service.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'test-shot',
        id: 'race',
        providerId: provider.id,
        request: request,
      );
      final submission = service.submit(id);
      await started.future;
      await db.aiProviderDao.upsert(
        provider.copyWith(baseUrl: 'https://another.example/api/v3'),
      );
      pending.complete(http.Response('{"id":"original"}', 200));
      await submission;
      final task = (await service.getTask(id))!;
      expect(task.status, GenerationTaskStatus.action_required);
      expect(task.providerTaskId, 'original');
      expect(task.nextPollAt, isNull);
      expect(task.pollingUrl, isNull);
      expect(
        task.providerState?['queryUrl'],
        contains('ark.cn-beijing.volces.com'),
      );
    },
  );
  test(
    'overlapping refreshes are single flight and rate limits retain nextPollAt',
    () async {
      final gate = Completer<http.Response>();
      final started = Completer<void>();
      final service = make(
        respond: (r) async {
          if (r.method == 'POST') {
            return http.Response('{"id":"original"}', 200);
          }
          started.complete();
          return gate.future;
        },
      );
      final id = await service.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'test-shot',
        id: 'poll',
        providerId: provider.id,
        request: request,
      );
      await service.submit(id);
      final first = service.refresh(id);
      await started.future;
      await service.refresh(id);
      gate.complete(http.Response('{}', 429, headers: {'retry-after': '120'}));
      await first;
      expect(queries, 1);
      final task = (await service.getTask(id))!;
      expect(
        task.nextPollAt!.difference(DateTime.now()).inSeconds,
        greaterThanOrEqualTo(118),
      );
      expect(posts, 1);
    },
  );
  test(
    'polling and downloads refill independently while slow tasks are active',
    () async {
      var time = DateTime(2026, 12, 20);
      const limit = Duration(seconds: 5);
      final queryGates = List.generate(8, (_) => Completer<void>());
      final downloadGates = List.generate(8, (_) => Completer<void>());
      final sixQueries = Completer<void>();
      final seventhQuery = Completer<void>();
      final fourDownloads = Completer<void>();
      final fifthDownload = Completer<void>();
      var activeQueries = 0;
      var activeDownloads = 0;
      var peakQueries = 0;
      var peakDownloads = 0;
      var downloads = 0;
      final service = make(
        now: () => time,
        respond: (r) async {
          if (r.method == 'POST') {
            return http.Response('{"id":"remote-$posts"}', 200);
          }
          final index = queries - 1;
          if (index >= queryGates.length) {
            return http.Response('{"status":"running"}', 200);
          }
          activeQueries++;
          if (activeQueries > peakQueries) {
            peakQueries = activeQueries;
          }
          if (queries == 6) {
            sixQueries.complete();
          }
          if (queries == 7) {
            seventhQuery.complete();
          }
          await queryGates[index].future;
          activeQueries--;
          return http.Response(
            '{"status":"succeeded","content":{"video_url":"https://results.test/$index.mp4"}}',
            200,
          );
        },
        download: (_) async {
          final index = downloads++;
          activeDownloads++;
          if (activeDownloads > peakDownloads) {
            peakDownloads = activeDownloads;
          }
          if (downloads == 4) {
            fourDownloads.complete();
          }
          if (downloads == 5) {
            fifthDownload.complete();
          }
          await downloadGates[index].future;
          activeDownloads--;
          return http.Response.bytes([1, 2, 3, 4], 200);
        },
      );
      Future<String> submit(int index) async {
        final id = await service.create(
          novelId: 'work',
          sourceType: 'production_clip',
          sourceId: 'clip-$index',
          providerId: provider.id,
          request: request,
        );
        await service.submit(id);
        return id;
      }

      final ids = [for (var i = 0; i < 8; i++) await submit(i)];
      time = time.add(const Duration(seconds: 68));
      final first = service.refreshDue();
      try {
        await sixQueries.future.timeout(limit);
        queryGates[1].complete();
        await seventhQuery.future.timeout(limit);
        expect(activeQueries, 6);
        for (final gate in queryGates) {
          if (!gate.isCompleted) {
            gate.complete();
          }
        }
        await fourDownloads.future.timeout(limit);
        final lateId = await submit(8);
        time = time.add(const Duration(seconds: 68));
        await service.refreshDue().timeout(limit);
        expect(queries, 9);
        expect(
          (await service.getTask(lateId))!.nextPollAt!.isAfter(time),
          isTrue,
        );
        expect(downloads, 4);
        downloadGates[1].complete();
        await fifthDownload.future.timeout(limit);
        expect(activeDownloads, 4);
        expect(downloadGates.first.isCompleted, isFalse);
      } finally {
        for (final gate in [...queryGates, ...downloadGates]) {
          if (!gate.isCompleted) {
            gate.complete();
          }
        }
        await first.timeout(limit);
      }
      expect(peakQueries, 6);
      expect(peakDownloads, 4);
      expect(downloads, ids.length);
      for (final id in ids) {
        expect(
          (await service.getTask(id))!.status,
          GenerationTaskStatus.completed,
        );
      }
    },
  );

  test(
    'manual downloads wait for shared capacity and leave the queue when offline',
    () async {
      final release = Completer<void>();
      final full = Completer<void>();
      var downloads = 0;
      final service = make(
        download: (_) async {
          if (++downloads == 4) {
            full.complete();
          }
          await release.future;
          return http.Response.bytes([1, 2, 3, 4], 200);
        },
      );
      for (var i = 0; i < 5; i++) {
        final id = await service.create(
          id: 'download-$i',
          novelId: 'work',
          sourceType: 'production_clip',
          sourceId: 'clip-$i',
          providerId: provider.id,
          request: request,
        );
        await service.submit(id);
      }
      const limit = Duration(seconds: 5);
      final active = Future.wait([
        for (var i = 0; i < 4; i++) service.refresh('download-$i'),
      ]);
      const id = 'download-4';
      try {
        await full.future.timeout(limit);
        await db.generationTaskDao.transition(
          id,
          {GenerationTaskStatus.running},
          const GenerationTasksCompanion(
            status: Value(GenerationTaskStatus.action_required),
          ),
        );
        final queued = service.retryDownload(id);
        await service
            .watchTask(id)
            .firstWhere((t) => t?.outputUrl != null)
            .timeout(limit);
        await service.refresh(id).timeout(limit);
        expect(queries, 5);
        service.setOnline(false);
        await queued.timeout(limit);
        expect(downloads, 4);
        expect(
          (await service.getTask(id))!.status,
          GenerationTaskStatus.saving,
        );
      } finally {
        release.complete();
        await active.timeout(limit);
      }
      service.setOnline(true);
      await service.refreshDue().timeout(limit);
      expect(
        (await service.getTask(id))!.status,
        GenerationTaskStatus.completed,
      );
      expect(downloads, 5);
      expect(posts, 5);
    },
  );

  test(
    'interrupted download leaves saving; explicit retry never submits',
    () async {
      final events = <MediaGenerationEvent>[];
      final service = make(
        onGenerationEvent: (_, event) async => events.add(event),
        download: (_) => throw const SocketException('interrupted'),
      );
      final id = await service.create(
        novelId: 'test-novel',
        sourceType: 'storyboard_shot',
        sourceId: 'test-shot',
        id: 'download',
        providerId: provider.id,
        request: request,
      );
      await service.submit(id);
      await service.refresh(id);
      expect(events.last, MediaGenerationEvent.download_network);
      expect((await service.getTask(id))!.status, GenerationTaskStatus.saving);
      expect(
        await File(
          '${root.path}/file_workspaces/test-novel/videos/$id.mp4.part',
        ).exists(),
        false,
      );
      expect(
        await File(
          '${root.path}/file_workspaces/test-novel/videos/$id.mp4',
        ).exists(),
        false,
      );
      service.dispose();
      final restored = make();
      await restored.retryDownload(id);
      expect(
        (await restored.getTask(id))!.status,
        GenerationTaskStatus.completed,
      );
      expect(posts, 1);
    },
  );
  test(
    'stalled download times out and remains retrievable without a new submission',
    () async {
      final events = <MediaGenerationEvent>[];
      final stalled = Completer<http.Response>();
      final service = make(
        onGenerationEvent: (_, event) async => events.add(event),
        download: (_) => stalled.future,
      );
      final id = await service.create(
        novelId: 'work',
        sourceType: 'production_clip',
        sourceId: 'clip',
        providerId: provider.id,
        request: request,
      );
      await service.submit(id);
      // 只加速等待响应的两分钟计时器，保留真实文件和数据库 I/O。
      await runZoned(
        () => service.refresh(id),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) =>
              parent.createTimer(
                zone,
                duration == const Duration(minutes: 2)
                    ? Duration.zero
                    : duration,
                callback,
              ),
        ),
      ).timeout(const Duration(seconds: 5));
      expect(events.last, MediaGenerationEvent.download_idle);
      expect((await service.getTask(id))!.status, GenerationTaskStatus.saving);
      stalled.complete(http.Response('late', 200));
      service.dispose();
      final restored = make();
      await restored.retryDownload(id);
      expect(
        (await restored.getTask(id))!.status,
        GenerationTaskStatus.completed,
      );
      expect(posts, 1);
    },
  );

  test(
    'invalid stored requests do not block startup or video polling',
    () async {
      final results = ProductionResultService(db, (_) async => null);
      final service = make(recoverSources: results.recover);
      for (final id in ['bad-version', 'bad-slot', 'healthy']) {
        await service.create(
          id: id,
          novelId: 'work',
          sourceType: 'production_clip',
          sourceId: id,
          providerId: provider.id,
          request: request,
        );
      }
      await db.customStatement(r"""UPDATE generation_tasks SET request_json =
            json_set(request_json, '$.request.version', 99),
            error_code = 'source_state_pending' WHERE id = 'bad-version'""");
      await db.customStatement(
        r"""UPDATE generation_tasks SET request_json = json_set(request_json,
            '$.request.reference_slots',
            json('[{"asset_id":"a","role":"reference_image","slot":null}]'))
          WHERE id = 'bad-slot'""",
      );
      await service.start();
      expect(
        (await service.getTask('healthy'))!.errorCode,
        'awaiting_submission_confirmation',
      );
      await service.submit('healthy');
      await db.generationTaskDao.transition('healthy', {
        GenerationTaskStatus.running,
      }, const GenerationTasksCompanion(nextPollAt: Value(null)));
      await service.refreshDue();
      expect(
        (await service.getTask('healthy'))!.status,
        GenerationTaskStatus.completed,
      );
      expect(posts, 1);
      expect(queries, 1);
      await expectLater(service.getTask('bad-version'), throwsFormatException);
      await expectLater(service.getTask('bad-slot'), throwsA(isA<TypeError>()));
    },
  );

  test(
    'startup skips a failed local result and recovers the next video',
    () async {
      final events = <MediaGenerationEvent>[];
      final service = make(
        onGenerationEvent: (_, event) async => events.add(event),
      );
      for (final id in ['broken', 'healthy']) {
        await service.create(
          id: id,
          novelId: 'work',
          sourceType: 'production_clip',
          sourceId: id,
          providerId: provider.id,
          request: request,
        );
        await db.generationTaskDao.transition(
          id,
          {GenerationTaskStatus.prepared},
          const GenerationTasksCompanion(
            status: Value(GenerationTaskStatus.saving),
            providerTaskId: Value('remote'),
          ),
        );
        final file = File('${root.path}/file_workspaces/work/videos/$id.mp4');
        await file.parent.create(recursive: true);
        await file.writeAsBytes([1, 2, 3, 4]);
      }
      db.generationTaskDao.failResultStateOnce = 'broken';
      await service.start();
      expect(
        (await service.getTask('broken'))!.status,
        GenerationTaskStatus.saving,
      );
      expect(
        (await service.getTask('healthy'))!.status,
        GenerationTaskStatus.completed,
      );
      expect(events, contains(MediaGenerationEvent.result_state_failed));
      await service.refreshDue();
      expect(
        (await service.getTask('broken'))!.status,
        GenerationTaskStatus.completed,
      );
      expect(posts, 0);
      expect(queries, 0);
    },
  );

  test('database failure during creation leaves nothing to recover', () async {
    final service = make();
    db.generationTaskDao.failCreateOnce = true;
    await expectLater(
      service.create(
        id: 'receipt-source',
        providerId: provider.id,
        novelId: 'work',
        sourceType: 'canvas_node',
        sourceId: 'original-node',
        request: request,
      ),
      throwsStateError,
    );
    expect(await service.getTask('receipt-source'), isNull);
    await service.shutdown();
    final restored = make();
    await restored.start();
    expect(await restored.getTask('receipt-source'), isNull);
    expect(posts, 0);
  });

  test(
    'source identity is mandatory and the same task ID cannot change source',
    () async {
      final service = make();
      for (final missing in ['novel', 'type', 'id']) {
        await expectLater(
          service.create(
            id: 'invalid-$missing',
            providerId: provider.id,
            novelId: missing == 'novel' ? '' : 'work',
            sourceType: missing == 'type' ? ' ' : 'storyboard_shot',
            sourceId: missing == 'id' ? '' : 'shot',
            request: request,
          ),
          throwsA(isA<VideoException>()),
        );
      }
      await service.create(
        id: 'fixed',
        providerId: provider.id,
        novelId: 'work',
        sourceType: 'storyboard_shot',
        sourceId: 'shot',
        request: request,
      );
      await expectLater(
        service.create(
          id: 'fixed',
          providerId: provider.id,
          novelId: 'other',
          sourceType: 'storyboard_shot',
          sourceId: 'shot',
          request: request,
        ),
        throwsA(isA<VideoException>()),
      );
      expect((await db.select(db.generationTasks).get()).length, 1);
      expect(posts, 0);
    },
  );

  test(
    'concurrent same-source creation keeps one task and independent sources stay isolated',
    () async {
      final service = make();
      final otherService = make();
      Future<Object> create(
        String id,
        String novel,
        String type,
        String source,
      ) async {
        try {
          return await (id == 'two' ? otherService : service).create(
            id: id,
            providerId: provider.id,
            novelId: novel,
            sourceType: type,
            sourceId: source,
            request: request,
          );
        } catch (error) {
          return error;
        }
      }

      final results = await Future.wait([
        create('one', 'work', 'storyboard_shot', 'shot'),
        create('two', 'work', 'storyboard_shot', 'shot'),
      ]);
      expect(results.whereType<String>(), hasLength(1));
      expect(results.whereType<VideoException>(), hasLength(1));
      await create('other-work', 'other', 'storyboard_shot', 'shot');
      await create('other-type', 'work', 'canvas_node', 'shot');
      await create('other-source', 'work', 'storyboard_shot', 'other');
      final history = await service
          .watchSource(
            novelId: 'work',
            sourceType: 'storyboard_shot',
            sourceId: 'shot',
          )
          .first;
      expect(history.single.id, results.whereType<String>().single);
      expect(await db.select(db.generationTasks).get(), hasLength(4));
      final rejected = results.whereType<String>().single == 'one'
          ? 'two'
          : 'one';
      expect(
        await File(
          '${root.path}/video/tasks/$rejected/preparation.json',
        ).exists(),
        false,
      );
      expect(posts, 0);
    },
  );

  test(
    'probe failure retains downloaded result and retries registration offline',
    () async {
      SharedPreferences.setMockInitialValues({'device_id': 'test-device'});
      final client = MockClient(
        (_) async => throw StateError('Unexpected flush'),
      );
      final outbox = AnonymousOutboxService(
        database: db,
        httpClient: client,
        getBaseUrl: () => null,
        getEnabled: () => true,
        autoFlush: false,
      );
      addTearDown(client.close);
      addTearDown(outbox.dispose);
      final reporter = TraceReporterService(
        deviceIdService: DeviceIdService(),
        outbox: outbox,
      );
      final service = make(onGenerationEvent: reporter.onMediaGenerationEvent);
      final id = await service.create(
        id: 'probe-retry',
        providerId: provider.id,
        novelId: 'work',
        sourceType: 'canvas_node',
        sourceId: 'node',
        request: request,
      );
      probeFails = true;
      await service.submit(id);
      await service.refresh(id);
      final pending = (await service.getTask(id))!;
      expect(pending.status, GenerationTaskStatus.action_required);
      expect(pending.resultAssetId, isNull);
      expect(pending.errorCode, 'asset_registration_failed');
      expect(await File('${root.path}/${pending.path}').length(), 4);
      probeFails = false;
      service.setOnline(false);
      await service.retryDownload(id);
      final completed = (await service.getTask(id))!;
      final asset = (await db.assetDao.getAsset(completed.resultAssetId!))!;
      expect(asset.id, matches(r'^ast_[A-Za-z0-9]{12}$'));
      expect(asset.durationMs, 5000);
      expect(posts, 1);
      expect(queries, 1);
      final rows = await db.select(db.anonymousOutboxEvents).get();
      final payloads = rows
          .map((row) => jsonDecode(row.payloadJson) as Map<String, dynamic>)
          .toList();
      expect(payloads.map((event) => event['event_type']), [
        'media_generation_attempted',
        'media_generation_accepted',
        'media_generation_finished',
        'media_generation_save_failed',
        'media_generation_saved',
      ]);
      expect(
        payloads.map((event) => event['session_id']).toSet(),
        hasLength(1),
      );
      expect(rows.map((row) => row.eventId).toSet(), hasLength(5));
      expect(jsonDecode(payloads[2]['message'] as String), {
        'media_kind': 'video',
        'provider_type': provider.type,
        'outcome': 'succeeded',
      });
      expect(jsonDecode(payloads[3]['message'] as String), {
        'media_kind': 'video',
        'provider_type': provider.type,
        'outcome': 'probe_failed',
      });
    },
  );

  test(
    'result registration rolls back atomically and recovers offline after restart',
    () async {
      final events = <MediaGenerationEvent>[];
      final service = make(
        onGenerationEvent: (_, event) async => events.add(event),
      );
      final id = await service.create(
        id: 'registration',
        providerId: provider.id,
        novelId: 'work',
        sourceType: 'storyboard_shot',
        sourceId: 'shot',
        request: request,
      );
      db.assetDao.failAfterInsert = true;
      await service.submit(id);
      await service.refresh(id);
      expect(events.last, MediaGenerationEvent.asset_registration_failed);
      final pending = (await service.getTask(id))!;
      expect(pending.status, GenerationTaskStatus.action_required);
      expect(pending.path, isNotNull);
      expect(pending.resultAssetId, isNull);
      expect(pending.errorCode, 'asset_registration_failed');
      expect(await db.select(db.assets).get(), isEmpty);
      expect(await File('${root.path}/${pending.path}').readAsBytes(), [
        1,
        2,
        3,
        4,
      ]);
      expect(GenerationTaskDao.blocksSource(pending), isFalse);
      await service.shutdown();
      await db.close();
      db = _RecoveryDatabase(NativeDatabase(File('${root.path}/app.sqlite')));
      final restored = make()..setOnline(false);
      await restored.start();
      final result = (await restored.getTask(id))!;
      final asset = (await db.assetDao.getAsset(result.resultAssetId!))!;
      expect(asset.id, matches(r'^ast_[A-Za-z0-9]{12}$'));
      expect(asset.type, 'video');
      expect(asset.width, 1280);
      expect(asset.height, 720);
      expect(asset.durationMs, 5000);
      expect(asset.novelId, 'work');
      expect(asset.path, result.path);
      expect(asset.batchId, isNull);
      expect(asset.prompt, isNull);
      expect(result.errorCode, isNull);
      await Future.wait([
        restored.retryResultRegistration(id),
        restored.retryResultRegistration(id),
      ]);
      expect(await db.select(db.assets).get(), hasLength(1));
      expect(posts, 1);
      expect(queries, 1);
    },
  );

  test(
    'success failure redo retain independent assets and immutable source history',
    () async {
      final service = make();
      Future<String> create(String id) => service.create(
        id: id,
        providerId: provider.id,
        novelId: 'work',
        sourceType: 'storyboard_shot',
        sourceId: 'shot',
        request: request,
      );
      final first = await create('t1');
      await service.submit(first);
      await service.refresh(first);
      final failed = await create('t2');
      await db.generationTaskDao.transition(
        failed,
        {GenerationTaskStatus.prepared},
        const GenerationTasksCompanion(
          status: Value(GenerationTaskStatus.failed),
        ),
      );
      final third = await create('t3');
      await service.submit(third);
      await service.refresh(third);
      final history = await service
          .watchSource(
            novelId: 'work',
            sourceType: 'storyboard_shot',
            sourceId: 'shot',
          )
          .first;
      expect(history, hasLength(3));
      expect(history.singleWhere((t) => t.id == failed).resultAssetId, isNull);
      final assets = await db.select(db.assets).get();
      expect(assets, hasLength(2));
      expect(assets.map((a) => a.id).toSet(), hasLength(2));
      for (final asset in assets) {
        expect(await File('${root.path}/${asset.path}').readAsBytes(), [
          1,
          2,
          3,
          4,
        ]);
      }
      expect(history.every((t) => t.videoRequest.prompt == 'bird'), true);
      expect(posts, 2);
    },
  );
}

class _RecoveryDatabase extends AppDatabase {
  _RecoveryDatabase(super.executor) : super.forTest();

  late final _RecoveryDao _recoveryDao = _RecoveryDao(this);

  late final _FailingAssetDao _assetDao = _FailingAssetDao(this);

  @override
  _FailingAssetDao get assetDao => _assetDao;

  @override
  _RecoveryDao get generationTaskDao => _recoveryDao;
}

class _RecoveryDao extends GenerationTaskDao {
  _RecoveryDao(super.db);
  Future<void> Function()? afterUploading;
  String? failResultStateOnce;
  bool failRecoveryOnce = false;
  bool failCreateOnce = false;

  @override
  Future<void> create(GenerationTasksCompanion task) async {
    if (failCreateOnce) {
      failCreateOnce = false;
      throw StateError('simulated task insert failure');
    }
    return super.create(task);
  }

  @override
  Future<List<GenerationTask>> recoverable({
    required GenerationKind kind,
  }) async {
    if (failRecoveryOnce) {
      failRecoveryOnce = false;
      throw StateError('transient recovery read failure');
    }
    return super.recoverable(kind: kind);
  }

  @override
  Future<bool> transition(
    String id,
    Set<GenerationTaskStatus> expected,
    GenerationTasksCompanion values,
  ) async {
    if (id == failResultStateOnce && values.outputHash.present) {
      failResultStateOnce = null;
      throw StateError('simulated local result state failure');
    }
    final changed = await super.transition(id, expected, values);
    if (changed &&
        values.status.present &&
        values.status.value == GenerationTaskStatus.uploading) {
      final callback = afterUploading;
      afterUploading = null;
      await callback?.call();
    }
    return changed;
  }
}

class _FailingAssetDao extends AssetDao {
  _FailingAssetDao(super.db);
  bool failAfterInsert = false;

  @override
  Future<void> insertAsset(AssetsCompanion asset) async {
    await super.insertAsset(asset);
    if (failAfterInsert) {
      failAfterInsert = false;
      throw StateError(
        'simulated interruption between asset and result pointer',
      );
    }
  }
}

class _UnusedImages implements ImageTaskService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnusedAudio implements AudioTaskService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
