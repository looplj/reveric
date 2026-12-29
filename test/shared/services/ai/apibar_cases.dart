// 职责: 验证 APIBar 的模型分类、聊天路由、素材上传和媒体任务协议。
// 关联文件:
//   lib/shared/services/ai/apibar.dart
//   lib/shared/services/ai/image/apibar.dart
//   lib/shared/services/ai/video/apibar.dart
//   lib/shared/services/ai/uploads/apibar.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/agent/message.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/gateway_chat_protocol.dart';
import 'package:reveric/shared/models/image/channels.dart';
import 'package:reveric/shared/models/video/channels.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/services/ai/apibar.dart';
import 'package:reveric/shared/services/ai/media_catalog_cache.dart';
import 'package:reveric/shared/models/video/task_result.dart';
import 'package:reveric/shared/services/ai/image.dart';
import 'package:reveric/shared/services/ai/image/apibar.dart';
import 'package:reveric/shared/services/ai/image/client.dart';
import 'package:reveric/shared/services/ai/provider_initializer.dart';
import 'package:reveric/shared/services/ai/video/apibar.dart';
import 'package:reveric/shared/services/plugins/files.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import 'package:reveric/shared/widgets/settings/provider_config_panel.dart';
import 'package:reveric/shared/widgets/settings/providers/registry.dart';

import '../../../helpers/apibar_models.dart';

AiProvider _provider() =>
    aiProviderBuiltinById('apibar')!.copyWith(apiKey: 'test-key');

http.Response _json(Object value, [int status = 200]) => http.Response(
  jsonEncode(value),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    apiBarImageModels.clear();
    apiBarVideoModels.clear();
  });
  test(
    'model discovery sends the configured key and registers all media by kind',
    () async {
      final provider = _provider();
      expect(providerShowcases, contains('apibar'));
      expect(provider.supportedModelKinds, {
        AiModelKind.chat,
        AiModelKind.image,
        AiModelKind.video,
      });
      await http.runWithClient(
        () async {
          expect(await fetchProviderModels(provider), ['glm-5.3']);
          expect(await fetchProviderModels(provider, kind: AiModelKind.image), [
            'future-image',
            'gpt-image-2.6-sunburst',
            'seedream-5.5',
          ]);
          expect(await fetchProviderModels(provider, kind: AiModelKind.video), [
            'future-video',
            'seedance-2.5',
            'seedance-2.6',
            'seedance-2.6-per-call',
          ]);
        },
        () => MockClient((request) async {
          expect(request.url.toString(), 'https://apibar.net/v1/models');
          expect(request.headers['Authorization'], 'Bearer test-key');
          return _json({
            'object': 'list',
            'data': [
              ...apiBarRows,
              {'id': 'future-image', 'kind': 'image'},
              {'id': 'unknown-kind', 'kind': 'future'},
            ],
          });
        }),
      );
      expect(
        lookupProviderImageChannel(
          provider,
          'seedream-5.5',
        )!.capabilities.maxReferences,
        10,
      );
      final image = lookupProviderImageChannel(
        provider,
        'gpt-image-2.6-sunburst',
      )!;
      expect(image.catalogId, 'gpt-image-2.6');
      expect(image.capabilities.allowsReferenceCount(1), isFalse);
      expect(
        apiBarVideoModels[provider.id]!['future-video']!.minDurationSeconds,
        6,
      );
      expect(
        apiBarVideoModels[provider.id]!['future-video']!.capabilities.references
            .containsKey(VideoMediaKind.video),
        isFalse,
      );
    },
  );

  test(
    'cache restores offline and refresh replaces only the selected provider',
    () async {
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      final cache = MediaCatalogCache(db.cacheRecordDao);
      final provider = _provider().copyWith(videoModels: ['future-video']);
      final client = MockClient((_) async => _json({'data': apiBarRows}));
      addTearDown(client.close);
      await fetchApiBarModels(provider, cache: cache, httpClient: client);
      apiBarImageModels.clear();
      apiBarVideoModels.clear();
      final offline = MockClient((_) async => fail('unexpected network call'));
      addTearDown(offline.close);
      await ensureApiBarModelsRegistered(
        [provider],
        cache: cache,
        httpClient: offline,
      );
      expect(
        apiBarVideoModels[provider.id]!['future-video']!.minDurationSeconds,
        6,
      );
      expect(lookupProviderImageChannel(provider, 'seedream-5.5'), isNotNull);
      await fetchApiBarModels(
        provider.copyWith(id: 'second'),
        httpClient: client,
      );
      final bad = MockClient(
        (_) async => _json({
          'data': [apiBarVideo('invalid', min: 31)],
        }),
      );
      addTearDown(bad.close);
      await expectLater(
        fetchApiBarModels(provider, cache: cache, httpClient: bad),
        throwsFormatException,
      );
      expect(apiBarVideoModels[provider.id], contains('future-video'));
      final next = MockClient(
        (_) async => _json({
          'data': [apiBarVideo('new-model')],
        }),
      );
      addTearDown(next.close);
      await fetchApiBarModels(provider, cache: cache, httpClient: next);
      expect(apiBarVideoModels[provider.id]!.keys, ['new-model']);
      expect(lookupProviderImageChannel(provider, 'seedream-5.5'), isNull);
      expect(apiBarVideoModels['second'], contains('future-video'));
    },
  );

  test('chat uses the model family protocol and the APIBar endpoint', () async {
    final provider = _provider();
    expect(
      provider.gatewayChatProtocol('gpt-6-astra'),
      GatewayChatProtocol.responses,
    );
    expect(
      provider.gatewayChatProtocol('gemini-4-neon'),
      GatewayChatProtocol.gemini,
    );
    final initializer = AiProviderInitializer(
      config: provider,
      chatModel: 'glm-5.3',
      httpClient: MockClient((request) async {
        expect(
          request.url.toString(),
          'https://apibar.net/v1/chat/completions',
        );
        expect(request.headers['Authorization'], 'Bearer test-key');
        expect(jsonDecode(request.body)['model'], 'glm-5.3');
        return _json({
          'choices': [
            {
              'index': 0,
              'message': {'role': 'assistant', 'content': 'ok'},
              'finish_reason': 'stop',
            },
          ],
        });
      }),
    );
    addTearDown(initializer.dispose);
    final client = await initializer.initialize();
    await client.chat(
      messages: [AgentMessage.user(id: 'user', content: 'hello')],
    );
  });

  test(
    'video sends top-level references and downloads without credentials',
    () async {
      registerApiBarFixture();
      const video = 'https://apibar.net/v1/videos/task_1/content?sig=sample';
      const frame = 'http://127.0.0.1:9000/bucket/frame?sig=read';
      final transport = MockClient((request) async {
        expect(
          request.headers['Idempotency-Key'],
          request.method == 'POST' ? 'local-video' : isNull,
        );
        if (request.url.toString() == video) {
          expect(request.headers['Authorization'], isNull);
          return http.Response.bytes([1, 2], 200);
        }
        expect(request.headers['Authorization'], 'Bearer test-key');
        if (request.method == 'POST') {
          expect(request.url.toString(), 'https://apibar.net/v1/videos');
          expect(jsonDecode(request.body), {
            'model': 'seedance-2.6',
            'prompt': 'Bird',
            'seconds': 5,
            'generate_audio': true,
            'resolution': '720p',
            'aspect_ratio': '16:9',
            'references': [
              {'role': 'first_frame', 'url': frame},
            ],
          });
          return _json({'task_id': 'task_1', 'status': 'queued'});
        }
        expect(request.url.toString(), 'https://apibar.net/v1/videos/task_1');
        return _json({
          'task_id': 'task_1',
          'status': 'completed',
          'video_url': video,
        });
      });
      addTearDown(transport.close);
      final client = ApiBarVideoClient(
        _provider(),
        transport,
        taskId: 'local-video',
      );
      final task = await client.submitNative(
        const VideoRequest(
          modelId: 'seedance-2.6',
          prompt: 'Bird',
          mode: VideoMode.first_frame,
          audio: true,
          resolution: '720p',
          ratio: '16:9',
        ),
        const [
          VideoReference(
            role: VideoInputRole.first_frame,
            url: frame,
            mimeType: 'image/png',
            fileSize: 100,
            mediaInfo: VideoMediaInfo(width: 1280, height: 720),
          ),
        ],
      );
      expect(task.taskId, 'task_1');
      final result = await client.queryNative(task);
      expect(result.status, VideoRemoteStatus.succeeded);
      expect(result.videoUrl.toString(), video);
      final response = await client.download(transport, result.videoUrl!, task);
      expect(await response.stream.toBytes(), [1, 2]);
    },
  );

  group('video idempotency', () {
    const input = SubmitVideoInput(
      request: VideoRequest(
        modelId: 'seedance-2.6',
        prompt: 'Bird',
        mode: VideoMode.text,
        resolution: '720p',
        ratio: '16:9',
        audio: true,
      ),
      references: [],
    );
    setUp(registerApiBarFixture);

    Future<ProviderSubmitResult> submit(ApiBarVideoClient api) {
      final scope = PluginFileScope(
        pluginId: 'builtin:apibar',
        providerId: 'apibar',
        taskId: 'local-video',
      );
      addTearDown(scope.revoke);
      return api.submit(input, scope);
    }

    test(
      'looks up uncertain responses but never adopts a missing or mismatched task',
      () async {
        const receipt = {
          'type': 'video',
          'model': 'seedance-2.6',
          'task_id': 'remote',
          'status': 'completed',
        };
        for (final (lookup, failure) in [
          (_json(receipt), null),
          (_json({...receipt, 'status': 'failed'}), null),
          (_json({}, 404), VideoErrorCode.rejected),
          (_json({}, 503), VideoErrorCode.submission_unknown),
          (
            _json({...receipt, 'type': 'image'}),
            VideoErrorCode.submission_unknown,
          ),
          (
            _json({...receipt, 'model': 'different'}),
            VideoErrorCode.submission_unknown,
          ),
          (
            _json({...receipt, 'task_id': ''}),
            VideoErrorCode.submission_unknown,
          ),
        ]) {
          final calls = <String>[];
          final transport = MockClient((r) async {
            calls.add('${r.method} ${r.url.path}');
            expect(r.headers['Idempotency-Key'], 'local-video');
            if (r.method == 'GET') {
              return lookup;
            }
            return _json({
              'error': {'message': 'Service unavailable'},
            }, 503);
          });
          addTearDown(transport.close);
          final submission = submit(
            ApiBarVideoClient(_provider(), transport, taskId: 'local-video'),
          );
          if (failure == null) {
            expect(
              (await submission as ProviderSubmitted).remoteTaskId,
              'remote',
            );
          } else {
            await expectLater(
              submission,
              throwsA(
                isA<VideoException>().having((e) => e.code, 'code', failure),
              ),
            );
          }
          expect(calls, ['POST /v1/videos', 'GET /v1/tasks/lookup']);
        }
      },
    );

    test(
      'preserves explicit rejection and key conflict without lookup or replay',
      () async {
        for (final (status, message) in [
          (422, 'Invalid input'),
          (429, 'Rate limited'),
          (409, 'Previous request failed'),
          (409, 'Idempotency-Key already used for another request'),
        ]) {
          final calls = <String>[];
          final transport = MockClient((r) async {
            calls.add(r.method);
            return _json({
              'error': {'message': message},
            }, status);
          });
          addTearDown(transport.close);
          await expectLater(
            submit(
              ApiBarVideoClient(_provider(), transport, taskId: 'local-video'),
            ),
            throwsA(
              isA<VideoException>().having(
                (e) => e.statusCode,
                'status',
                status,
              ),
            ),
          );
          expect(calls, ['POST']);
        }
      },
    );
  });

  test(
    'image polling retries a timed out GET and respects terminal failure',
    () {
      registerApiBarFixture();
      fakeAsync((clock) {
        final events = <String>[];
        Object? failure;
        http.runWithClient(
          () => AiImageGenerationService(_provider(), model: 'seedream-5.5')
              .generateImage('scene')
              .then<void>(
                (_) => fail('Unexpected output'),
                onError: (Object error) {
                  failure = error;
                },
              ),
          () => MockClient((request) async {
            events.add(
              '${request.method} ${request.url.path} ${clock.elapsed.inSeconds}',
            );
            if (events.length == 4) {
              return Completer<http.Response>().future;
            }
            return _json({
              'task_id': 'original',
              'status': events.length == 1
                  ? 'submitting'
                  : events.length < 5
                  ? 'in_progress'
                  : 'failed',
            }, events.length < 5 ? 202 : 200);
          }),
        );
        clock.elapse(const Duration(seconds: 94));
        expect(failure, isNull);
        clock.elapse(const Duration(minutes: 1));
        expect(failure, isA<AiImageTerminalException>());
        expect(events, [
          'POST /v1/images/generations 0',
          'GET /v1/tasks/original 30',
          'GET /v1/tasks/original 45',
          'GET /v1/tasks/original 55',
          matches(r'^GET /v1/tasks/original 9[5-7]$'),
        ]);
      });
    },
  );

  test('image recovery queries immediately and honors Retry-After', () {
    registerApiBarFixture();
    fakeAsync((clock) {
      final calls = <int>[];
      Object? failure;
      http.runWithClient(
        () => AiImageGenerationService(_provider(), model: 'seedream-5.5')
            .resumeResult('original')
            .then<void>(
              (_) => fail('Unexpected output'),
              onError: (Object error) {
                failure = error;
              },
            ),
        () => MockClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.path, '/v1/tasks/original');
          calls.add(clock.elapsed.inSeconds);
          return switch (calls.length) {
            1 => http.Response('{}', 503, headers: {'retry-after': '75'}),
            2 => _json({'task_id': 'original', 'status': 'in_progress'}, 202),
            _ => http.Response('{}', 403),
          };
        }),
      );
      clock.elapse(const Duration(minutes: 2));
      expect(calls, [0, 75, 80]);
      expect(failure, isA<AiImageFetchException>());
    });
  });

  test('image polling timeouts share one ten minute deadline', () {
    registerApiBarFixture();
    fakeAsync((clock) {
      var queries = 0;
      Object? failure;
      http.runWithClient(
        () => AiImageGenerationService(_provider(), model: 'seedream-5.5')
            .resumeResult('original')
            .then<void>(
              (_) => fail('Unexpected output'),
              onError: (Object error) {
                failure = error;
              },
            ),
        () => MockClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.path, '/v1/tasks/original');
          queries++;
          return Completer<http.Response>().future;
        }),
      );
      clock.elapse(const Duration(seconds: 599));
      expect(failure, isNull);
      expect(queries, greaterThan(1));
      clock.elapse(const Duration(seconds: 1));
      expect(
        failure,
        isA<AiImageFetchException>().having(
          (error) => error.providerTaskId,
          'task',
          'original',
        ),
      );
      final total = queries;
      clock.elapse(const Duration(minutes: 1));
      expect(queries, total);
    });
  });

  test(
    'image generation recovers a lost receipt without a second POST',
    () async {
      registerApiBarFixture();
      const model = 'gpt-image-2.6-sunburst';
      final events = <String>[];
      String? key;
      await http.runWithClient(
        () async {
          final provider = _provider();
          final receipt = await ApiBarImageClient(provider).submit(
            const SubmitImageInput(prompt: 'scene', modelId: model),
            ImageOutputContext(provider),
          );
          expect(receipt.remoteTaskId, 'task_recovered');
        },
        () => MockClient((request) async {
          events.add('${request.method} ${request.url.path}');
          expect(request.headers['Authorization'], 'Bearer test-key');
          switch (request.url.path) {
            case '/v1/images/generations':
              expect(jsonDecode(request.body)['response_format'], 'url');
              expect(request.headers['Prefer'], isNull);
              key = request.headers['Idempotency-Key'];
              expect(key, isNotEmpty);
              throw http.ClientException(
                'Connection closed before full header',
              );
            case '/v1/tasks/lookup':
              expect(request.headers['Idempotency-Key'], key);
              return _json({
                'task_id': 'task_recovered',
                'type': 'image',
                'model': model,
                'status': 'submitting',
              }, 202);
            default:
              fail('Unexpected request');
          }
        }),
      );
      expect(events, ['POST /v1/images/generations', 'GET /v1/tasks/lookup']);
    },
  );

  test('a missing image lookup fails without another POST', () async {
    registerApiBarFixture();
    final paths = <String>[];
    await http.runWithClient(
      () async {
        final service = AiImageGenerationService(
          _provider(),
          model: 'gpt-image-2.6-sunburst',
        );
        await expectLater(
          service.generateImage('scene'),
          throwsA(
            isA<AiImageSubmissionException>().having(
              (error) => error.failureCode,
              'code',
              'rejected',
            ),
          ),
        );
      },
      () => MockClient((request) async {
        paths.add('${request.method} ${request.url.path}');
        if (request.method == 'POST') {
          throw http.ClientException('Connection closed before full header');
        }
        return _json({
          'error': {'message': 'Task not found'},
        }, 404);
      }),
    );
    expect(paths, ['POST /v1/images/generations', 'GET /v1/tasks/lookup']);
  });

  test(
    'image submission requires a task receipt and never resubmits',
    () async {
      registerApiBarFixture();
      final service = AiImageGenerationService(
        _provider(),
        model: 'gpt-image-2.6-sunburst',
      );
      for (final (reply, code) in [
        (_json({'status': 'completed', 'data': []}), 'submission_unknown'),
        (
          _json({'status': 'in_progress', 'task_id': ''}, 202),
          'submission_unknown',
        ),
        (
          _json({
            'error': {'message': 'Invalid request'},
          }, 400),
          'rejected',
        ),
      ]) {
        final calls = <String>[];
        await http.runWithClient(
          () => expectLater(
            service.generateImage('scene'),
            throwsA(
              isA<AiImageSubmissionException>().having(
                (error) => error.failureCode,
                'code',
                code,
              ),
            ),
          ),
          () => MockClient((request) async {
            calls.add('${request.method} ${request.url.path}');
            return reply;
          }),
        );
        expect(calls, ['POST /v1/images/generations']);
      }
    },
  );

  test('image completion requires a download URL', () async {
    registerApiBarFixture();
    await http.runWithClient(
      () => expectLater(
        AiImageGenerationService(
          _provider(),
          model: 'seedream-5.5',
        ).resumeResult('original'),
        throwsA(
          isA<AiImageFetchException>()
              .having((e) => e.providerTaskId, 'task', 'original')
              .having(
                (e) => e.debugMessage,
                'detail',
                contains('download URL'),
              ),
        ),
      ),
      () => MockClient(
        (request) async => _json({
          'task_id': 'original',
          'status': 'completed',
          'data': [
            {'b64_json': 'AQID'},
          ],
        }),
      ),
    );
  });

  test(
    'image download outlives polling timeout and redacts the signature on failure',
    () {
      registerApiBarFixture();
      fakeAsync((clock) {
        const path = '/v1/tasks/original/files/0';
        const url = 'https://apibar.net$path?sig=test-signature';
        final calls = <String>[];
        Object? failure;
        http.runWithClient(
          () => AiImageGenerationService(_provider(), model: 'seedream-5.5')
              .resumeResult('original')
              .then<void>(
                (_) => fail('Unexpected output'),
                onError: (Object error) {
                  failure = error;
                },
              ),
          () => MockClient((request) async {
            calls.add('${request.method} ${request.url.path}');
            if (request.url.path == path) {
              await Future<void>.delayed(const Duration(seconds: 45));
              throw http.ClientException('Connection closed', request.url);
            }
            return _json({
              'task_id': 'original',
              'status': 'completed',
              'data': [
                {'url': url},
              ],
            });
          }),
        );
        clock.elapse(const Duration(seconds: 31));
        expect(failure, isNull);
        clock.elapse(const Duration(seconds: 14));
        expect(
          failure,
          isA<AiImageFetchException>()
              .having((e) => e.providerTaskId, 'task', 'original')
              .having((e) => e.url, 'download', url)
              .having(
                (e) => e.debugMessage,
                'detail',
                isNot(contains('test-signature')),
              ),
        );
        expect(calls, ['GET /v1/tasks/original', 'GET $path']);
      });
    },
  );

  test(
    'image edits use uploaded references and download without credentials',
    () async {
      registerApiBarFixture();
      const png =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==';
      const url = 'http://127.0.0.1:9000/bucket/frame?sig=read';
      const downloadPath = '/v1/tasks/task_1/files/0';
      const downloadUrl = 'https://apibar.net$downloadPath?sig=download';
      final dir = await Directory.systemTemp.createTemp('reveric-apibar-');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => dir.path);
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await dir.delete(recursive: true);
      });
      await RevericPaths.initialize();
      final paths = <String>[];
      await http.runWithClient(
        () async {
          final provider = _provider();
          final receipt = await ApiBarImageClient(provider).submit(
            const SubmitImageInput(
              prompt: 'edit',
              modelId: 'seedream-5.5',
              size: '2048x2048',
              references: [
                PreparedImageReference(
                  assetId: 'frame',
                  mimeType: 'image/png',
                  source: ImageUploadedReference(url),
                ),
              ],
            ),
            ImageOutputContext(provider),
          );
          final result = await AiImageGenerationService(
            provider,
            model: 'seedream-5.5',
          ).resumeResult(receipt.remoteTaskId);
          expect(result.imageUrl, downloadUrl);
          expect(result.imageBase64, isNull);
          expect(
            await File(result.localFilePath!).readAsBytes(),
            base64Decode(png),
          );
        },
        () => MockClient((request) async {
          paths.add(request.url.path);
          expect(request.url.origin, 'https://apibar.net');
          if (request.url.path == downloadPath) {
            expect(request.method, 'GET');
            expect(request.url.toString(), downloadUrl);
            expect(request.headers['Authorization'], isNull);
            expect(request.headers['Idempotency-Key'], isNull);
            return http.Response.bytes(base64Decode(png), 200);
          }
          expect(request.headers['Authorization'], 'Bearer test-key');
          switch (request.url.path) {
            case '/v1/images/edits':
              expect(request.method, 'POST');
              expect(jsonDecode(request.body)['response_format'], 'url');
              expect(request.headers['Prefer'], isNull);
              expect(request.headers['Idempotency-Key'], isNotEmpty);
              expect(jsonDecode(request.body)['model'], 'seedream-5.5');
              expect(jsonDecode(request.body)['images'], [
                {'image_url': url},
              ]);
              return _json({'task_id': 'task_1', 'status': 'submitting'}, 202);
            case '/v1/tasks/task_1':
              expect(request.method, 'GET');
              return _json({
                'task_id': 'task_1',
                'status': 'completed',
                'data': [
                  {'url': downloadUrl},
                ],
              });
            default:
              fail('Unexpected request');
          }
        }),
      );
      expect(paths, ['/v1/images/edits', '/v1/tasks/task_1', downloadPath]);
    },
  );
}
