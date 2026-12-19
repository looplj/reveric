// 职责: 验证 New API 供应商共用视频协议、模型字段与已有原生任务的恢复。
// 关联文件:
//   lib/shared/services/ai/new_api.dart
//   lib/shared/services/ai/video/new_api.dart
//   lib/shared/models/video/channels.dart
import 'dart:convert';
import 'dart:async';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/provider_model.dart';
import 'package:reveric/shared/models/video/capabilities.dart';
import 'package:reveric/shared/models/video/channels.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/models/video/task_result.dart';
import 'package:reveric/shared/services/ai/new_api.dart';

AiProvider provider(String type) => aiProviderBuiltinById('openai')!.copyWith(
  type: type,
  apiKey: 'test-key',
  baseUrl: 'https://future.test/proxy/v1',
);
http.Response jsonResponse(Object data) => http.Response(
  jsonEncode(data),
  200,
  headers: {'content-type': 'application/json'},
);

void main() {
  test(
    'unmapped New API IDs are unavailable before preview and never submitted',
    () async {
      for (final id in [
        'vendor/custom-video',
        'wan3.future',
        'viduq5-future',
      ]) {
        final config = provider('api88').copyWith(videoModels: [id]);
        expect(videoModelOptions(config, id), isNull);
        final transport = MockClient((_) async => fail('unexpected POST'));
        addTearDown(transport.close);
        final client = NewApiClient(config).video(transport);
        final invalid = throwsA(
          isA<VideoException>()
              .having(
                (e) => e.code,
                'code',
                VideoErrorCode.configuration_required,
              )
              .having((e) => e.field, 'field', 'model'),
        );
        for (final mode in VideoMode.generationModes) {
          final request = VideoRequest(
            modelId: id,
            prompt: 'Train',
            mode: mode,
            ratio: '16:9',
            resolution: '720p',
          );
          expect(
            () => VideoCapabilities.forProvider(
              config,
            ).validateParameters(request, []),
            invalid,
          );
          await expectLater(client.submitNative(request, []), invalid);
        }
      }
    },
  );

  test(
    '88API MAGI-2 sends mixed references and polls for the public URL',
    () async {
      final config = provider('api88');
      final base = config.effectiveBaseUrl;
      final refs = [
        for (final (role, mime) in const [
          (VideoInputRole.reference_image, 'image/png'),
          (VideoInputRole.reference_video, 'video/mp4'),
          (VideoInputRole.reference_audio, 'audio/mpeg'),
        ])
          VideoReference(
            role: role,
            url: 'https://reference.test/${role.name}',
            mimeType: mime,
            fileSize: 100,
            mediaInfo: const VideoMediaInfo(durationMs: 4000),
          ),
      ];
      const mediaUrl = 'https://result.test/magi.mp4?signature=sample';
      final transport = MockClient((request) async {
        switch (request.method) {
          case 'POST':
            expect(request.url.toString(), '$base/videos');
            expect(request.headers['Authorization'], 'Bearer test-key');
            expect(jsonDecode(request.body), {
              'model': 'magi-2',
              'prompt': 'Continue the scene',
              'seconds': 4,
              'aspect_ratio': '9:16',
              'generate_audio': false,
              'images': [refs[0].url],
              'videos': [refs[1].url],
              'audios': [refs[2].url],
            });
            return jsonResponse({'id': 'magi-task', 'status': 'queued'});
          case 'GET' when request.url.toString() == '$base/videos/magi-task':
            expect(request.headers['Authorization'], 'Bearer test-key');
            return jsonResponse({
              'id': 'magi-task',
              'status': 'completed',
              'url': mediaUrl,
            });
          default:
            expect(request.url.toString(), mediaUrl);
            expect(request.headers['Authorization'], isNull);
            return http.Response.bytes([1, 2, 3], 200);
        }
      });
      addTearDown(transport.close);
      final client = NewApiClient(config).video(transport);
      const request = VideoRequest(
        modelId: 'magi-2',
        prompt: 'Continue the scene',
        mode: VideoMode.reference,
        resolution: '1080p',
        ratio: '9:16',
        durationSeconds: 4,
        audio: false,
      );
      expect(
        () => client.encodeSubmission(request, const [
          VideoReference(
            role: VideoInputRole.reference_image,
            url: 'http://reference.test/frame.png',
            mimeType: 'image/png',
            fileSize: 100,
            mediaInfo: VideoMediaInfo(),
          ),
        ]),
        throwsA(
          isA<VideoException>().having(
            (error) => error.field,
            'field',
            'reference_url',
          ),
        ),
      );
      final task = await client.submitNative(request, refs);
      final result = await client.queryNative(task);
      expect(result.status, VideoRemoteStatus.succeeded);
      expect(result.videoUrl.toString(), mediaUrl);
      final download = await client.download(transport, result.videoUrl!, task);
      expect(await download.stream.toBytes(), [1, 2, 3]);
    },
  );

  for (final (mode, taskType, roles, resultField) in const [
    (VideoMode.text, 'auto', <VideoInputRole>[], 'url'),
    (VideoMode.first_frame, 'auto', [VideoInputRole.first_frame], 'url'),
    (VideoMode.first_last_frame, 'auto', [VideoInputRole.last_frame], 'url'),
    (
      VideoMode.reference,
      'reference',
      [VideoInputRole.reference_image],
      'video_url',
    ),
    (VideoMode.video_edit, 'edit', [VideoInputRole.reference_video], 'url'),
    (
      VideoMode.video_extend,
      'extend',
      [VideoInputRole.reference_video],
      'result_url',
    ),
  ]) {
    test('88API HappyWan ${mode.name} uses the public result URL', () async {
      final config = provider('api88');
      final base = config.effectiveBaseUrl;
      final refs = [
        for (final role in roles)
          VideoReference(
            role: role,
            url: 'https://reference.test/${role.name}',
            mimeType: role.kind == VideoMediaKind.video
                ? 'video/mp4'
                : 'image/png',
            fileSize: 100,
            mediaInfo: const VideoMediaInfo(durationMs: 4000),
          ),
      ];
      final ratio = mode.usesSourceVideo ? 'adaptive' : '21:9';
      final duration = mode == VideoMode.video_edit ? -1 : 12;
      const mediaUrl = 'https://result.test/video.mp4?signature=sample';
      final methods = <String>[];
      final transport = MockClient((request) async {
        methods.add(request.method);
        if (request.method == 'POST') {
          expect(request.url.toString(), '$base/videos');
          expect(request.headers['Authorization'], 'Bearer test-key');
          expect(jsonDecode(request.body), {
            'model': 'happywan',
            'prompt': 'Continue the scene',
            'resolution': '720P',
            'ratio': ratio,
            'duration': duration,
            'audio': false,
            'reference_task_type': taskType,
            if (refs.isNotEmpty)
              'media': [
                for (final ref in refs) {'type': ref.role.name, 'url': ref.url},
              ],
          });
          return jsonResponse({'id': 'task-1', 'status': 'queued'});
        }
        if (request.url.toString() == '$base/videos/task-1') {
          expect(request.headers['Authorization'], 'Bearer test-key');
          return jsonResponse({
            'id': 'task-1',
            'status': 'completed',
            resultField: mediaUrl,
          });
        }
        expect(request.url.toString(), mediaUrl);
        expect(request.headers.containsKey('Authorization'), isFalse);
        return http.Response.bytes([1, 2, 3], 200);
      });
      addTearDown(transport.close);
      final client = NewApiClient(config).video(transport);
      final task = await client.submitNative(
        VideoRequest(
          modelId: 'happywan',
          prompt: 'Continue the scene',
          mode: mode,
          resolution: '720P',
          ratio: mode == VideoMode.video_edit ? '16:9' : ratio,
          durationSeconds: 12,
          audio: false,
        ),
        refs,
      );
      final result = await client.queryNative(task);
      expect(result.status, VideoRemoteStatus.succeeded);
      expect(result.videoUrl.toString(), mediaUrl);
      expect(client.outputHeaders(result.videoUrl!, task), isEmpty);
      final download = await client.download(transport, result.videoUrl!, task);
      expect(await download.stream.toBytes(), [1, 2, 3]);
      expect(methods, ['POST', 'GET', 'GET']);
    });
  }

  test(
    'submission accepts a delayed receipt while queries retain a 30 second deadline',
    () {
      fakeAsync((clock) {
        final response = Completer<http.Response>();
        var calls = 0;
        final transport = MockClient((request) {
          calls++;
          return request.method == 'POST'
              ? response.future
              : Completer<http.Response>().future;
        });
        final client = NewApiClient(provider('token91')).video(transport);
        Map<String, dynamic>? receipt;
        Object? error;
        client
            .sendRequest(
              'POST',
              Uri.parse('https://api.91token.com/v1/videos'),
              submitting: true,
            )
            .then(
              (value) {
                receipt = value;
              },
              onError: (Object value) {
                error = value;
              },
            );
        clock.flushMicrotasks();
        clock.elapse(const Duration(seconds: 45));
        expect(error, isNull);
        expect(receipt, isNull);
        response.complete(jsonResponse({'id': 'late-task'}));
        clock.flushMicrotasks();
        expect(receipt?['id'], 'late-task');
        client
            .sendRequest(
              'GET',
              Uri.parse('https://api.91token.com/v1/videos/late-task'),
              submitting: false,
            )
            .then(
              (_) {},
              onError: (Object value) {
                error = value;
              },
            );
        clock.flushMicrotasks();
        clock.elapse(const Duration(seconds: 30));
        expect(
          error,
          isA<VideoException>().having(
            (e) => e.code,
            'code',
            VideoErrorCode.unavailable,
          ),
        );
        expect(calls, 2);
        transport.close();
      });
    },
  );
  test('submission stops at three minutes without a second POST', () {
    fakeAsync((clock) {
      var posts = 0;
      final transport = MockClient((_) {
        posts++;
        return Completer<http.Response>().future;
      });
      final client = NewApiClient(provider('token91')).video(transport);
      Object? error;
      client
          .sendRequest(
            'POST',
            Uri.parse('https://api.91token.com/v1/videos'),
            submitting: true,
          )
          .then(
            (_) {},
            onError: (Object value) {
              error = value;
            },
          );
      clock.flushMicrotasks();
      clock.elapse(const Duration(seconds: 179));
      expect(error, isNull);
      clock.elapse(const Duration(seconds: 1));
      expect(
        error,
        isA<VideoException>().having(
          (e) => e.code,
          'code',
          VideoErrorCode.submission_unknown,
        ),
      );
      expect(posts, 1);
      transport.close();
    });
  });
  setUpAll(() {
    aiProviderTypeConfigs['future_new_api'] = const AiProviderTypeConfig(
      displayName: 'Future gateway',
      modelIdSource: ModelIdSource.open,
      usesNewApi: true,
    );
  });
  tearDownAll(() => aiProviderTypeConfigs.remove('future_new_api'));
  for (final type in [
    'api88',
    'ooki',
    'apikey',
    'noonoo',
    'infistar',
    'token91',
    'future_new_api',
  ]) {
    for (final model in [
      'doubao-seedance-2-0',
      'MiniMax-H3',
      'wan3.0-video',
      'viduq3-turbo',
      'viduq3-ad',
      'grok-imagine-video',
    ]) {
      test(
        '$type $model uses the shared submit, query and content contract',
        () async {
          final config = provider(type);
          expect(config.supportedModelKinds, {
            AiModelKind.chat,
            AiModelKind.image,
            AiModelKind.video,
            AiModelKind.audio,
          });
          final channel = lookupVideoChannelModel(type, model)!;
          final base = config.effectiveBaseUrl;
          final transport = MockClient((req) async {
            expect(req.headers['Authorization'], 'Bearer test-key');
            if (req.method == 'POST') {
              expect(req.url.toString(), '$base/videos');
              final body = jsonDecode(req.body) as Map;
              expect(body['model'], model);
              expect(body['seconds'], '8');
              if (model == 'MiniMax-H3' || model.startsWith('doubao-')) {
                expect(
                  body['metadata']['content'][1]['role'],
                  'reference_image',
                );
                expect(body['metadata']['ratio'], '16:9');
              } else if (model.startsWith('wan')) {
                expect(body['metadata']['input']['media'], [
                  {
                    'type': 'reference_image',
                    'url': 'https://reference.test/image.png',
                  },
                ]);
                expect(body['metadata']['parameters']['duration'], 8);
              } else if (model.startsWith('vidu')) {
                expect(body['metadata']['action'], 'reference_to_video');
                expect(body['metadata']['subjects'], [
                  {
                    'name': 'subject_1',
                    'images': ['https://reference.test/image.png'],
                  },
                ]);
              } else {
                expect(body['reference_images'], [
                  'https://reference.test/image.png',
                ]);
              }
              return jsonResponse({
                'id': 'task-1',
                'object': 'video',
                'status': 'queued',
              });
            }
            if (req.url.path.endsWith('/content')) {
              expect(req.url.toString(), '$base/videos/task-1/content');
              return http.Response.bytes([1, 2, 3], 200);
            }
            expect(req.url.toString(), '$base/videos/task-1');
            return jsonResponse({
              'id': 'task-1',
              'object': 'video',
              'status': 'completed',
            });
          });
          addTearDown(transport.close);
          final client = NewApiClient(config).video(transport);
          final task = await client.submitNative(
            VideoRequest(
              modelId: model,
              prompt: 'A bird',
              mode: VideoMode.reference,
              resolution: channel.resolutions.first,
              ratio: '16:9',
              durationSeconds: 8,
              audio: channel.requestDefaults.audio,
              promptExtend: channel.requestDefaults.promptExtend,
            ),
            [
              VideoReference(
                role: VideoInputRole.reference_image,
                url: 'https://reference.test/image.png',
                mimeType: 'image/png',
                fileSize: 100,
                mediaInfo: const VideoMediaInfo(width: 1280, height: 720),
              ),
            ],
          );
          final result = await client.queryNative(task);
          expect(result.status, VideoRemoteStatus.succeeded);
          expect(
            await (await client.download(
              transport,
              result.videoUrl!,
              task,
            )).stream.toBytes(),
            [1, 2, 3],
          );
        },
      );
    }
  }
  test(
    'an existing native H3 receipt resumes by GET without resubmitting',
    () async {
      final config = provider('token91');
      final calls = <String>[];
      final transport = MockClient((req) async {
        calls.add('${req.method} ${req.url}');
        return jsonResponse({
          'id': 'task-1',
          'status': 'in_progress',
          'progress': 50,
        });
      });
      addTearDown(transport.close);
      final client = NewApiClient(config).video(transport);
      final result = await client.queryNative(
        VideoSubmission(
          taskId: 'task-1',
          modelId: 'MiniMax-H3',
          pollingUrl: Uri.parse(
            'https://api.91token.com/v2/query/video_generation/task-1',
          ),
        ),
      );
      expect(result.status, VideoRemoteStatus.running);
      expect(calls, ['GET https://api.91token.com/v1/videos/task-1']);
      await expectLater(
        client.queryNative(
          VideoSubmission(
            taskId: 'task-1',
            modelId: 'MiniMax-H3',
            pollingUrl: Uri.parse(
              'https://foreign.test/v2/query/video_generation/task-1',
            ),
          ),
        ),
        throwsA(isA<VideoException>()),
      );
      expect(calls.length, 1);
    },
  );
}
