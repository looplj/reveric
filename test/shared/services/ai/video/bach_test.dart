// 职责: 验证 Bach 请求模式、视频任务回执和异步素材上传契约。
// 关联文件:
//   lib/shared/services/ai/video/bach.dart
//   lib/shared/services/ai/uploads/bach.dart
//   lib/shared/models/video/catalog.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/agent/agent_tool_dispatcher.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/video/capabilities.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/models/video/task_result.dart';
import 'package:reveric/shared/services/ai/uploads/bach.dart';
import 'package:reveric/shared/services/ai/video/bach.dart';
import 'package:reveric/shared/widgets/settings/provider_config_panel.dart';

final _endpoint = Uri.parse(aiProviderFixedBaseUrl(AiProviderType.bach));

VideoRequest _request(VideoMode mode) => VideoRequest(
  modelId: 'Bach-1.0-Pro-Ads',
  prompt: 'Change the sky in @Video1',
  mode: mode,
  resolution: '1080p',
  ratio: 'adaptive',
  durationSeconds: 6,
  audio: false,
);

VideoReference _video(int durationMs) => VideoReference(
  role: VideoInputRole.reference_video,
  url: 'https://cdn.example.com/source.mp4',
  mimeType: 'video/mp4',
  fileSize: 1024,
  mediaInfo: VideoMediaInfo(width: 1920, height: 1080, durationMs: durationMs),
);

const _lastFrame = VideoReference(
  role: VideoInputRole.last_frame,
  url: 'https://cdn.example.com/last.png',
  mimeType: 'image/png',
  fileSize: 1024,
  mediaInfo: VideoMediaInfo(width: 1920, height: 1080),
);

final _provider = aiProviderBuiltinById(
  'openai',
)!.copyWith(type: 'bach', apiKey: 'test-key');

BachVideoClient _client(http.Client httpClient) => BachVideoClient(
  httpClient: httpClient,
  apiKey: 'test-key',
  providerType: 'bach',
  endpoint: _endpoint,
);

http.Response _response(Map<String, Object?> data) => http.Response(
  jsonEncode({'code': 200, 'message': 'Success', 'data': data}),
  200,
  headers: {'content-type': 'application/json'},
);

void main() {
  test('the Bach model picker includes Film alongside Pro and Ads', () async {
    expect(_provider.typeConfig.supportedModelKinds, {AiModelKind.video});
    expect(await fetchProviderModels(_provider, kind: AiModelKind.video), [
      'Bach-1.0-Pro',
      'Bach-1.0-Pro-Ads',
      'Bach-1.0-Pro-Film',
    ]);
  });

  test('Bach modes encode according to the API', () {
    final transport = MockClient((_) async => throw StateError('offline'));
    addTearDown(transport.close);
    final client = _client(transport);
    final text = client.encodeSubmission(_request(VideoMode.text), []);
    expect(text['input'], containsPair('task', 't2v'));
    expect(text['input'], containsPair('aspect_ratio', 'auto'));
    final frames = client.encodeSubmission(
      _request(VideoMode.first_last_frame),
      [_lastFrame],
    );
    expect(frames['input'], containsPair('task', 'i2v'));
    expect(frames['input'], containsPair('end_image_url', _lastFrame.url));
    final reference = client.encodeSubmission(_request(VideoMode.reference), [
      _video(3000),
      _video(4000),
    ]);
    expect(reference['input'], containsPair('task', 'r2v'));
    expect(reference['input'], isNot(contains('task_mode')));
    expect(reference['input'], containsPair('duration', 6));
    expect(reference['input'], containsPair('generate_audio', false));
  });

  test('edit, polling, result URL, and editing failure message', () async {
    final states = [
      {'status': 'TASK_PENDING'},
      {'status': 'TASK_PROCESSING'},
      {
        'status': 'TASK_SUCCEEDED',
        'video_url': 'https://cdn.example.com/out.mp4',
      },
      {'status': 'TASK_FAILED', 'message': 'Invalid video codec'},
    ].iterator;
    final transport = MockClient((request) async {
      expect(request.headers['Authorization'], 'Bearer test-key');
      if (request.method == 'POST') {
        expect(request.url.path, '/api/vdr/video/v2');
        expect(jsonDecode(request.body), {
          'model_name': 'Bach-1.0-Pro-Ads',
          'input': {
            'task': 'r2v',
            'task_mode': 'edit',
            'prompt': 'Change the sky in @Video1',
            'resolution': '1080p',
            'generate_audio': false,
            'reference_inputs': [
              {'type': 'video', 'url': _video(5000).url},
            ],
          },
        });
        return _response({'task_id': 'job', 'status': 'TASK_PENDING'});
      }
      expect(request.url.path, '/api/vdr/video/v2/job');
      expect(states.moveNext(), isTrue);
      return _response(states.current);
    });
    addTearDown(transport.close);
    final client = _client(transport);
    final receipt = await client.submitNative(_request(VideoMode.video_edit), [
      _video(5000),
    ]);
    expect(receipt.taskId, 'job');
    expect(
      (await client.queryNative(receipt)).status,
      VideoRemoteStatus.queued,
    );
    expect(
      (await client.queryNative(receipt)).status,
      VideoRemoteStatus.running,
    );
    final result = await client.queryNative(receipt);
    expect(result.videoUrl.toString(), 'https://cdn.example.com/out.mp4');
    expect(
      (await client.queryNative(receipt)).providerMessage,
      'Invalid video codec',
    );
  });

  test('editing requires one video in the uploadable duration range', () {
    final capabilities = VideoCapabilities('bach');
    final request = _request(VideoMode.video_edit);
    for (final duration in [4970, 5000, 15000, 15040]) {
      capabilities.validate(request, [_video(duration)]);
    }
    for (final refs in [
      <VideoReference>[],
      [_video(3000)],
      [_video(4899)],
      [_video(15101)],
      [_video(20000)],
      [_video(5000), _video(5000)],
    ]) {
      expect(
        () => capabilities.validate(request, refs),
        throwsA(
          isA<VideoException>().having(
            (error) => error.messageKey,
            'messageKey',
            refs.length == 1 ? LocaleKeys.productionVideoEditDuration : null,
          ),
        ),
      );
    }
  });

  test('batch success requires a successful asset result', () async {
    final directory = await Directory.systemTemp.createTemp('bach_upload_test');
    addTearDown(() => directory.delete(recursive: true));
    final file = await File(
      '${directory.path}/reference.mp4',
    ).writeAsBytes([1, 2, 3]);

    Future<({String url, DateTime? expiresAt})> upload({
      required bool accepted,
    }) {
      var queries = 0;
      final transport = MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer test-key');
        if (request.method == 'POST') {
          expect(request.url.path, '/api/vdr/batch-upload/commit');
          expect(request.body, contains('name="files"'));
          return _response({'batch_id': 'batch'});
        }
        expect(request.url.path, '/api/vdr/batch-upload/status/batch');
        if (queries++ == 0) {
          return _response({'status': 'TASK_PROCESSING'});
        }
        return _response({
          'status': 'TASK_SUCCEEDED',
          'results': [
            {
              'index': 0,
              'status': accepted ? 'TASK_SUCCEEDED' : 'TASK_FAILED',
              if (accepted)
                'image_url': 'https://cdn.example.com/reference.mp4',
              if (!accepted) 'error_message': 'Invalid media',
            },
          ],
        });
      });
      addTearDown(transport.close);
      return BachUploadOrchestrator().run(
        provider: _provider,
        client: transport,
        mimeType: 'video/mp4',
        file: file,
        pollInterval: Duration.zero,
      );
    }

    final result = await upload(accepted: true);
    expect(result.url, 'https://cdn.example.com/reference.mp4');
    expect(
      result.expiresAt!.difference(DateTime.now()).inDays,
      inInclusiveRange(29, 30),
    );
    await expectLater(
      upload(accepted: false),
      throwsA(
        isA<VideoException>().having(
          (e) => e.code,
          'code',
          VideoErrorCode.rejected,
        ),
      ),
    );
  });

  test('a failed batch keeps the provider error', () async {
    final directory = await Directory.systemTemp.createTemp('bach_upload_test');
    addTearDown(() => directory.delete(recursive: true));
    final file = await File(
      '${directory.path}/reference.mp4',
    ).writeAsBytes([1, 2, 3]);
    final transport = MockClient((request) async {
      if (request.method == 'POST') {
        return _response({'batch_id': 'batch'});
      }
      return _response({
        'status': 'TASK_FAILED',
        'error_message': 'Invalid media',
      });
    });
    addTearDown(transport.close);
    await expectLater(
      BachUploadOrchestrator().run(
        provider: _provider,
        client: transport,
        mimeType: 'video/mp4',
        file: file,
        pollInterval: Duration.zero,
      ),
      throwsA(
        isA<VideoException>()
            .having((error) => error.code, 'code', VideoErrorCode.rejected)
            .having((error) => error.detail, 'detail', 'Invalid media'),
      ),
    );
  });

  test('cancelling a batch poll ends the wait before the next query', () async {
    final directory = await Directory.systemTemp.createTemp('bach_upload_test');
    addTearDown(() => directory.delete(recursive: true));
    final file = await File(
      '${directory.path}/reference.mp4',
    ).writeAsBytes([1, 2, 3]);
    var polls = 0;
    final posted = Completer<void>();
    final transport = MockClient((request) async {
      if (request.method == 'POST') {
        posted.complete();
        return _response({'batch_id': 'batch'});
      }
      polls++;
      return _response({'status': 'TASK_PROCESSING'});
    });
    addTearDown(transport.close);
    final cancellation = AgentCancellationController();
    final pending = BachUploadOrchestrator().run(
      provider: _provider,
      client: transport,
      mimeType: 'video/mp4',
      file: file,
      pollInterval: const Duration(seconds: 30),
      cancellation: cancellation.token,
    );
    await posted.future;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    cancellation.cancel();
    await expectLater(
      pending.timeout(const Duration(seconds: 2)),
      throwsA(
        isA<VideoException>()
            .having((error) => error.code, 'code', VideoErrorCode.unavailable)
            .having(
              (error) => error.detail,
              'detail',
              'batch_poll_interrupted',
            ),
      ),
    );
    expect(polls, 0);
  });

  test('an exhausted batch poll budget stays unavailable', () async {
    final directory = await Directory.systemTemp.createTemp('bach_upload_test');
    addTearDown(() => directory.delete(recursive: true));
    final file = await File(
      '${directory.path}/reference.mp4',
    ).writeAsBytes([1, 2, 3]);
    final transport = MockClient((request) async {
      expect(request.method, 'POST');
      return _response({'batch_id': 'batch'});
    });
    addTearDown(transport.close);
    await expectLater(
      BachUploadOrchestrator().run(
        provider: _provider,
        client: transport,
        mimeType: 'video/mp4',
        file: file,
        pollInterval: Duration.zero,
        budget: Duration.zero,
      ),
      throwsA(
        isA<VideoException>()
            .having((error) => error.code, 'code', VideoErrorCode.unavailable)
            .having((error) => error.detail, 'detail', 'batch_poll_interrupted')
            .having(
              (error) => error.messageKey,
              'messageKey',
              LocaleKeys.productionReferenceUploadFailed,
            ),
      ),
    );
  });
}
