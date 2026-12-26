// 职责: 验证 Sand AI 的模型发现、本地参考素材上传与官方任务提交。
// 关联文件:
//   lib/shared/services/ai/uploads/sand_ai.dart
//   lib/shared/services/ai/video/ark.dart
//   lib/shared/services/ai/video/task_service.dart

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/models/video/task_result.dart';
import 'package:reveric/shared/services/ai/video/ark.dart';
import 'package:reveric/shared/services/ai/video/reference_storage_service.dart';
import 'package:reveric/shared/services/ai/video/task_service.dart';
import 'package:reveric/shared/widgets/settings/provider_config_panel.dart';

import '../../../../helpers/fake_object_storage.dart';

void main() {
  final provider = aiProviderBuiltinById('openai')!.copyWith(
    type: 'sand_ai',
    apiKey: 'test-key',
    enabled: true,
    videoModels: ['magi-2'],
  );
  final tasksUrl = '${provider.effectiveBaseUrl}/contents/generations/tasks';

  test(
    'Sand AI exposes MAGI-2 and uploads a local first frame before submit',
    () async {
      expect(await fetchProviderModels(provider, kind: AiModelKind.video), [
        'magi-2',
      ]);
      final dir = await Directory.systemTemp.createTemp('sand-ai-upload-');
      addTearDown(() => dir.delete(recursive: true));
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      final file = await File(
        '${dir.path}/frame.png',
      ).writeAsBytes(img.encodePng(img.Image(width: 32, height: 32)));
      await db.aiProviderDao.upsert(provider);
      await db
          .into(db.assets)
          .insert(
            AssetsCompanion.insert(
              id: 'frame',
              type: 'image',
              purpose: 'production_output',
              path: const Value('frame.png'),
            ),
          );
      var uploads = 0;
      final references = ReferenceStorageService(
        database: db,
        storage: FakeObjectStorage(db, null),
        probe: (_, {cancellation}) async => const MediaInfo(
          duration: Duration.zero,
          hasAudio: false,
          hasVideo: false,
          width: 32,
          height: 32,
        ),
        uploadClient: (_) => MockClient((request) async {
          uploads++;
          expect(request.url.toString(), 'https://api.sand.ai/v1/assets');
          expect(request.method, 'POST');
          expect(request.headers['Authorization'], 'Bearer test-key');
          expect(
            request.headers['content-type'],
            startsWith('multipart/form-data;'),
          );
          expect(
            latin1.decode(request.bodyBytes),
            contains('name="file"; filename="reference.png"'),
          );
          return http.Response('{"id":9223372036854775807}', 200);
        }),
      );
      addTearDown(references.dispose);
      final tasks = VideoTaskService(
        database: db,
        rootDirectory: dir,
        references: references,
        probeResult: (_) async => const MediaInfo(
          duration: Duration(seconds: 5),
          width: 1920,
          height: 1080,
          hasVideo: true,
          hasAudio: true,
        ),
        providerTransport: (_) => MockClient((request) async {
          expect(request.url.toString(), tasksUrl);
          expect(request.headers['Authorization'], 'Bearer test-key');
          expect(uploads, 1);
          expect(jsonDecode(request.body), {
            'model': 'magi-2',
            'content': [
              {'type': 'text', 'text': 'Animate the first frame'},
              {
                'type': 'image_url',
                'role': 'first_frame',
                'image_url': {'url': 'asset://9223372036854775807'},
              },
            ],
            'resolution': '1080p',
            'duration': 5,
            'ratio': '16:9',
            'generate_audio': false,
          });
          return http.Response('{"id":"123456789"}', 200);
        }),
      );
      addTearDown(tasks.dispose);
      final id = await tasks.create(
        providerId: provider.id,
        novelId: 'work',
        sourceType: 'production_clip',
        sourceId: 'clip',
        request: const VideoRequest(
          modelId: 'magi-2',
          prompt: 'Animate the first frame',
          mode: VideoMode.first_frame,
          resolution: '1080p',
          ratio: '16:9',
          audio: false,
        ),
        inputs: [
          VideoSourceInput(
            file: file,
            assetId: 'frame',
            role: VideoInputRole.first_frame,
            mimeType: 'image/png',
          ),
        ],
      );
      await tasks.submit(id, acknowledgeReferenceUpload: true);
      expect((await tasks.getTask(id))?.providerTaskId, '123456789');
      const input = VideoInput(
        role: VideoInputRole.first_frame,
        assetId: 'frame',
        mimeType: 'image/png',
      );
      expect(
        (await references.cached(provider, input))?.url,
        'asset://9223372036854775807',
      );
      expect(
        await references.cached(
          provider.copyWith(apiKey: 'another-key'),
          input,
        ),
        isNull,
      );
    },
  );

  test(
    'Sand AI polls the existing Ark task and downloads without its API key',
    () async {
      const resultUrl = 'https://result.example/magi.mp4?signature=sample';
      final pollUrl = Uri.parse('$tasksUrl/123456789');
      final transport = MockClient((request) async {
        expect(request.method, 'GET');
        if (request.url == pollUrl) {
          expect(request.headers['Authorization'], 'Bearer test-key');
          return http.Response(
            '{"status":"succeeded","content":{"video_url":"$resultUrl"}}',
            200,
          );
        }
        expect(request.url.toString(), resultUrl);
        expect(request.headers['Authorization'], isNull);
        return http.Response.bytes([1, 2, 3], 200);
      });
      addTearDown(transport.close);
      final client = ArkVideoClient(
        httpClient: transport,
        providerType: provider.type,
        endpoint: Uri.parse(provider.effectiveBaseUrl),
        apiKey: provider.effectiveApiKey,
      );
      final task = VideoSubmission(
        taskId: '123456789',
        modelId: 'magi-2',
        pollingUrl: pollUrl,
      );
      final result = await client.queryNative(task);
      expect(result.status, VideoRemoteStatus.succeeded);
      final download = await client.download(transport, result.videoUrl!, task);
      expect(await download.stream.toBytes(), [1, 2, 3]);
    },
  );
}
