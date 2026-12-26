// 职责: 验证 Bach 视频从参考素材上传、任务提交到重启恢复与结果入库。
// 关联文件:
//   lib/shared/services/ai/video/task_service.dart
//   lib/shared/services/ai/video/reference_storage_service.dart
//   lib/shared/services/ai/uploads/bach.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/services/ai/video/reference_storage_service.dart';
import 'package:reveric/shared/services/ai/video/task_service.dart';
import 'package:reveric/shared/services/object_storage/service.dart';

import '../../../../fixtures/video_media.dart';

void main() {
  test(
    'Bach Film reference and edit tasks reuse an upload and recover once',
    () async {
      final root = await Directory.systemTemp.createTemp('bach-task-');
      addTearDown(() => root.delete(recursive: true));
      final video = await File(
        '${root.path}/source.mp4',
      ).writeAsBytes(base64Decode(videoResultMp4Base64));
      final databaseFile = File('${root.path}/app.sqlite');
      var database = AppDatabase.forTest(NativeDatabase(databaseFile));
      final provider = aiProviderBuiltinById(
        'bach',
      )!.copyWith(id: 'bach-fixture', apiKey: 'fixture-key', enabled: true);
      await database.aiProviderDao.upsert(provider);
      await database.assetDao.insertAsset(
        AssetsCompanion.insert(
          id: 'source',
          type: 'video',
          purpose: 'general',
          path: const Value('source.mp4'),
          content: const Value(VideoAssetContent(mimeType: 'video/mp4')),
        ),
      );

      const media = MediaInfo(
        duration: Duration(seconds: 5),
        hasAudio: false,
        hasVideo: true,
        width: 1280,
        height: 720,
      );
      var uploads = 0;
      var downloads = 0;
      final requests = <Map<String, dynamic>>[];
      final queried = <String>{};
      http.Response response(Map<String, Object?> data) =>
          http.Response(jsonEncode({'code': 200, 'data': data}), 200);

      (VideoTaskService, ReferenceStorageService) createService({
        bool restarted = false,
      }) {
        final references = ReferenceStorageService(
          database: database,
          storage: ObjectStorageService(database: database),
          probe: (_, {cancellation}) async => media,
          uploadClient: (_) => MockClient((request) async {
            if (request.method == 'POST') {
              uploads++;
              expect(request.url.path, '/api/vdr/batch-upload/commit');
              return response({'batch_id': 'upload'});
            }
            expect(request.url.path, '/api/vdr/batch-upload/status/upload');
            return response({
              'status': 'TASK_SUCCEEDED',
              'results': [
                {
                  'index': 0,
                  'status': 'TASK_SUCCEEDED',
                  'image_url': 'https://cdn.test/source.mp4',
                },
              ],
            });
          }),
        );
        return (
          VideoTaskService(
            database: database,
            rootDirectory: root,
            references: references,
            probeResult: (_) async => media,
            now: () => DateTime.now().add(Duration(minutes: restarted ? 1 : 0)),
            providerTransport: (_) => MockClient((request) async {
              if (request.method == 'POST') {
                requests.add(jsonDecode(request.body) as Map<String, dynamic>);
                return response({'task_id': 'original-${requests.length}'});
              }
              queried.add(request.url.pathSegments.last);
              return response({
                'status': 'TASK_SUCCEEDED',
                'video_url': 'https://cdn.test/result.mp4',
              });
            }),
            downloadTransport: (_) => MockClient((request) async {
              expect(request.headers['Authorization'], isNull);
              downloads++;
              return http.Response.bytes(
                base64Decode(videoResultMp4Base64),
                200,
              );
            }),
          ),
          references,
        );
      }

      var (service, storage) = createService();
      addTearDown(() async {
        await service.shutdown();
        storage.dispose();
        await database.close();
      });
      final tasks = <String>[];
      for (final mode in [VideoMode.reference, VideoMode.video_edit]) {
        final id = await service.create(
          providerId: provider.id,
          novelId: 'fixture-novel',
          sourceType: 'production_clip',
          sourceId: mode.name,
          request: VideoRequest(
            modelId: 'Bach-1.0-Pro-Film',
            prompt: 'Recolor the sky in @Video1',
            mode: mode,
            resolution: '480p',
            ratio: '16:9',
            audio: false,
          ),
          inputs: [
            VideoSourceInput(
              file: video,
              assetId: 'source',
              role: VideoInputRole.reference_video,
              mimeType: 'video/mp4',
            ),
          ],
        );
        tasks.add(id);
        await service.submit(id, acknowledgeReferenceUpload: true);
        expect(
          (await service.getTask(id))!.status,
          GenerationTaskStatus.running,
        );
      }
      expect(uploads, 1);
      expect(requests, hasLength(2));
      for (final request in requests) {
        expect(request['model_name'], 'Bach-1.0-Pro-Film');
        expect(request['input'], containsPair('resolution', '480p'));
      }
      expect(requests.first['input'], containsPair('duration', 5));
      expect(requests.last['input'], containsPair('task_mode', 'edit'));
      expect((requests.last['input'] as Map).keys, isNot(contains('duration')));
      expect(
        (requests.last['input'] as Map).keys,
        isNot(contains('aspect_ratio')),
      );

      await service.shutdown();
      storage.dispose();
      await database.close();
      database = AppDatabase.forTest(NativeDatabase(databaseFile));
      (service, storage) = createService(restarted: true);
      await service.start();

      expect(queried, {'original-1', 'original-2'});
      expect(requests, hasLength(2));
      expect(downloads, 2);
      for (final id in tasks) {
        final task = (await service.getTask(id))!;
        expect(task.status, GenerationTaskStatus.completed);
        final asset = await database.assetDao.getAsset(task.resultAssetId!);
        expect(asset!.path, task.path);
        expect(
          await File('${root.path}/${task.path}').length(),
          greaterThan(0),
        );
      }
    },
  );

  test('cancelling a Bach upload is recorded as cancelled', () async {
    final root = await Directory.systemTemp.createTemp('bach-cancel-');
    addTearDown(() => root.delete(recursive: true));
    final video = await File('${root.path}/source.mp4').writeAsBytes([1, 2, 3]);
    final database = AppDatabase.forTest(NativeDatabase.memory());
    final provider = aiProviderBuiltinById('openai')!.copyWith(
      id: 'bach-cancel',
      type: 'bach',
      apiKey: 'fixture-key',
      enabled: true,
      videoModels: ['Bach-1.0-Pro'],
    );
    await database.aiProviderDao.upsert(provider);
    await database.assetDao.insertAsset(
      AssetsCompanion.insert(
        id: 'source',
        type: 'video',
        purpose: 'general',
        path: const Value('source.mp4'),
        content: const Value(VideoAssetContent(mimeType: 'video/mp4')),
      ),
    );
    const media = MediaInfo(
      duration: Duration(seconds: 5),
      hasAudio: false,
      hasVideo: true,
      width: 1280,
      height: 720,
    );
    final posted = Completer<void>();
    var polls = 0;
    final references = ReferenceStorageService(
      database: database,
      storage: ObjectStorageService(database: database),
      probe: (_, {cancellation}) async => media,
      uploadClient: (_) => MockClient((request) async {
        if (request.method == 'POST') {
          posted.complete();
          return http.Response(
            jsonEncode({
              'code': 200,
              'data': {'batch_id': 'upload'},
            }),
            200,
          );
        }
        polls++;
        return http.Response(
          jsonEncode({
            'code': 200,
            'data': {'status': 'TASK_PROCESSING'},
          }),
          200,
        );
      }),
    );
    final service = VideoTaskService(
      database: database,
      rootDirectory: root,
      references: references,
      probeResult: (_) async => media,
      providerTransport: (_) =>
          MockClient((_) async => http.Response('{}', 500)),
    );
    addTearDown(() async {
      await service.shutdown();
      references.dispose();
      await database.close();
    });
    final id = await service.create(
      providerId: provider.id,
      novelId: 'fixture-novel',
      sourceType: 'production_clip',
      sourceId: 'clip',
      request: const VideoRequest(
        modelId: 'Bach-1.0-Pro',
        prompt: 'Recolor the sky in @Video1',
        mode: VideoMode.reference,
        resolution: '1080p',
        ratio: '16:9',
        audio: false,
      ),
      inputs: [
        VideoSourceInput(
          file: video,
          assetId: 'source',
          role: VideoInputRole.reference_video,
          mimeType: 'video/mp4',
        ),
      ],
    );
    final pending = service.submit(id, acknowledgeReferenceUpload: true);
    await posted.future.timeout(const Duration(seconds: 5));
    expect(await database.generationTaskDao.requestCancellation(id), isTrue);
    await pending.timeout(const Duration(seconds: 2));
    final task = (await service.getTask(id))!;
    expect(task.status, GenerationTaskStatus.cancelled);
    expect(task.providerTaskId, isNull);
    expect(task.errorCode, isNull);
    expect(task.errorMessage, isNull);
    expect(polls, 0);
  });
}
