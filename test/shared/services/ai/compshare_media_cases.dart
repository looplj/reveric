// 职责: 验证优云智算图片和语音协议的上传、异步生成及结果回执。
// 关联文件:
//   lib/shared/services/ai/image/compshare.dart
//   lib/shared/services/ai/audio/compshare.dart
//   lib/shared/services/ai/uploads/compshare.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/audio/exception.dart';
import 'package:reveric/shared/models/audio/request.dart';
import 'package:reveric/shared/services/ai/audio/compshare.dart';
import 'package:reveric/shared/services/ai/image/client.dart';
import 'package:reveric/shared/services/ai/image/compshare.dart';
import 'package:reveric/shared/services/ai/uploads/compshare.dart';

class _ImageClient extends CompShareImageClient {
  _ImageClient(super.config, this.transport);

  final http.Client transport;

  @override
  http.Client newImageHttpClient() => transport;
}

void main() {
  final provider = aiProviderBuiltinById('compshare')!.copyWith(apiKey: 'key');
  const imageTask = 'image-task';
  final endpoint = Uri.parse(provider.effectiveBaseUrl);

  test(
    'uses the image ticket signature and registers actual dimensions',
    () async {
      final temporary = await Directory.systemTemp.createTemp(
        'compshare-image-',
      );
      addTearDown(() => temporary.delete(recursive: true));
      final png = img.encodePng(img.Image(width: 512, height: 288));
      final file = await File(
        '${temporary.path}/reference.png',
      ).writeAsBytes(png);
      final methods = <String>[];
      final transport = MockClient((request) async {
        methods.add(request.method);
        switch (request.url.path) {
          case '/image/v1/upload_urls':
            expect(request.headers['authorization'], 'Bearer key');
            expect(jsonDecode(request.body), {
              'file_name': 'reference.png',
              'content_type': 'image/png',
              'file_size': png.length,
            });
            return http.Response(
              '{"object_key":"object","upload_url":"https://upload.example/test.png","authorization":"UCloud test","bucket":"media","region":"cn"}',
              200,
            );
          case '/test.png':
            expect(request.method, 'PUT');
            expect(request.headers['authorization'], 'UCloud test');
            expect(request.headers['bucket'], 'media');
            expect(request.headers['ufile_indicated_region'], 'cn');
            expect(request.bodyBytes, png);
            return http.Response('', 200);
          case '/image/v1/assets':
            expect(request.headers['authorization'], 'Bearer key');
            expect(jsonDecode(request.body), {
              'object_key': 'object',
              'file_name': 'reference.png',
              'content_type': 'image/png',
              'file_size': png.length,
              'width': 512,
              'height': 288,
            });
            return http.Response(
              '{"reference":{"asset_id":"reference-id"}}',
              200,
            );
          default:
            fail('Unexpected URL ${request.url}');
        }
      });
      final result = await CompShareImageUploadOrchestrator().run(
        provider: provider,
        file: file,
        mimeType: 'image/png',
        client: transport,
      );
      expect(methods, ['POST', 'PUT', 'POST']);
      expect(result.url, 'reference-id');
    },
  );

  for (final (model, size, resolution) in [
    ('Qwen-Image-2.1', '2752x1536', '2K'),
    ('MiniMax-H3-Image', '5472x3072', '4K'),
  ]) {
    test('$model creates a reference task and polls to a PNG URL', () async {
      var polls = 0;
      final api = _ImageClient(
        provider,
        MockClient((request) async {
          expect(request.url.host, 'cp.compshare.cn');
          expect(request.headers['authorization'], 'Bearer key');
          if (request.method == 'POST') {
            expect(request.url.path, '/image/v1/tasks');
            expect(request.headers['idempotency-key'], 'local-image-task');
            expect(jsonDecode(request.body), {
              'model': model,
              'prompt': 'A yellow circle',
              'aspect_ratio': '16:9',
              'resolution': resolution,
              'reference_images': [
                {'asset_id': 'reference-id'},
              ],
            });
            return http.Response('{"task_id":"$imageTask"}', 202);
          }
          expect(request.url.path, '/image/v1/tasks/$imageTask');
          return http.Response(
            polls++ == 0
                ? '{"task":{"task_id":"$imageTask","status":"moderating"}}'
                : '{"task":{"task_id":"$imageTask","status":"succeeded","output_url":"https://files.example/image.png"}}',
            200,
          );
        }),
      );
      final context = ImageOutputContext(provider, taskId: 'local-image-task');
      final submission = await api.submit(
        SubmitImageInput(
          prompt: 'A yellow circle',
          modelId: model,
          size: size,
          references: const [
            PreparedImageReference(
              assetId: 'local-ref',
              mimeType: 'image/png',
              source: ImageUploadedReference('reference-id'),
            ),
          ],
        ),
        context,
      );
      final id = (submission as ProviderSubmitted).remoteTaskId;
      final query = ProviderQueryInput(id);
      final pending = await api.query(query, context);
      expect((pending as ProviderPending).queued, isTrue);
      final result = await api.query(query, context) as ProviderSucceeded;
      expect(
        (result.outputs.single as ProviderUrlOutput).url,
        'https://files.example/image.png',
      );
    });
  }

  for (final model in ['indextts2', 'indextts2.5', 'future-tts']) {
    test('$model selects a platform voice and returns a WAV receipt', () async {
      final transport = MockClient((request) async {
        expect(request.headers['authorization'], 'Bearer key');
        if (request.url.path == '/audio/v1/voices') {
          expect(request.url.queryParameters['kind'], 'preset');
          return http.Response('{"items":[{"voice_id":"preset-id"}]}', 200);
        }
        if (request.method == 'POST') {
          expect(request.url.path, '/audio/v1/speech/jobs');
          expect(request.headers['idempotency-key'], isNotEmpty);
          expect(jsonDecode(request.body), {
            if (model != 'indextts2.5') 'model': model,
            'text': 'Hello',
            'language': 'EN',
            'voice': {'source': 'preset', 'voice_id': 'preset-id'},
          });
          return http.Response('{"task_id":"speech"}', 201);
        }
        expect(request.url.path, '/audio/v1/speech/jobs/speech');
        return http.Response(
          '{"task":{"task_id":"speech-result","status":"succeeded","output_url":"https://files.example/speech.wav"}}',
          200,
        );
      });
      final api = CompShareAudioClient(transport, 'key', endpoint: endpoint);
      final submitted = await api.generate(
        AudioRequest(
          providerId: provider.id,
          modelId: model,
          prompt: 'Hello',
          originalPrompt: 'Hello',
          parameters: const AudioRequestDefaults(voice: ConfigValue('auto')),
        ),
      );
      expect(submitted.isPending, isTrue);
      final result = await api.query(submitted.providerTaskId!);
      expect(result.providerTaskId, 'speech-result');
      expect(result.mimeType, 'audio/wav');
      expect(result.url.toString(), 'https://files.example/speech.wav');
    });
  }

  test(
    'uses a signed PUT and registered audio asset for reference speech',
    () async {
      final bytes = Uint8List.fromList([1, 2, 3]);
      final transport = MockClient((request) async {
        switch (request.url.path) {
          case '/audio/v1/upload_urls':
            return http.Response(
              '{"object_key":"object","upload_url":"https://upload.example/audio.wav?signature=abc"}',
              200,
            );
          case '/audio.wav':
            expect(request.url.queryParameters['signature'], 'abc');
            expect(request.headers['authorization'], isNull);
            expect(request.headers['content-type'], 'audio/wav');
            expect(request.bodyBytes, bytes);
            return http.Response('', 200);
          case '/audio/v1/assets':
            expect(jsonDecode(request.body)['duration_ms'], 1000);
            return http.Response('{"asset":{"asset_id":"voice-asset"}}', 200);
          case '/audio/v1/speech/jobs':
            expect(jsonDecode(request.body), {
              'model': 'indextts2',
              'text': '你好',
              'language': 'ZH',
              'voice': {'source': 'asset', 'asset_id': 'voice-asset'},
            });
            return http.Response('{"task_id":"speech"}', 200);
          default:
            fail('Unexpected URL ${request.url}');
        }
      });
      final api = CompShareAudioClient(transport, 'key', endpoint: endpoint);
      final result = await api.generate(
        AudioRequest(
          providerId: provider.id,
          modelId: 'indextts2',
          prompt: '你好',
          originalPrompt: '你好',
          references: const [
            AudioReference(
              assetId: 'original',
              kind: 'audio',
              mimeType: 'audio/wav',
              bytes: 3,
              durationMs: 1000,
            ),
          ],
        ),
        references: [bytes],
      );
      expect(result.providerTaskId, 'speech');
    },
  );

  test('preserves the provider error on a failed speech task', () async {
    final api = CompShareAudioClient(
      MockClient(
        (_) async => http.Response(
          '{"task":{"task_id":"speech","status":"failed","error_code":"generation_failed","error_message":"Provider could not synthesize speech"}}',
          200,
        ),
      ),
      'key',
      endpoint: endpoint,
    );
    await expectLater(
      api.query('speech'),
      throwsA(
        isA<AudioException>()
            .having((error) => error.code, 'code', 'rejected')
            .having(
              (error) => error.detail,
              'detail',
              contains('generation_failed'),
            ),
      ),
    );
  });
}
