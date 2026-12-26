// 职责: 验证优云智算 H3 的生成规格、参考素材与任务响应。
// 关联文件:
//   lib/shared/models/video/channels.dart
//   lib/shared/services/ai/video/minimax.dart

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/video/channels.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/models/video/task_result.dart';
import 'package:reveric/shared/services/ai/video/minimax.dart';

void main() {
  final provider = aiProviderBuiltinById('compshare')!;
  MinimaxVideoClient client(MockClient transport) => MinimaxVideoClient(
    httpClient: transport,
    providerType: provider.type,
    endpoint: Uri.parse(provider.effectiveBaseUrl),
    apiKey: 'key',
  );
  VideoRequest request(VideoMode mode, {String prompt = 'A city at dawn'}) =>
      VideoRequest(
        modelId: 'MiniMax-H3',
        prompt: prompt,
        mode: mode,
        resolution: '4K',
        ratio: '16:9',
        durationSeconds: 30,
        audio: false,
        promptExtend: false,
      );
  VideoReference reference(VideoInputRole role, String mimeType) =>
      VideoReference(
        role: role,
        url: 'data:$mimeType;base64,AQID',
        mimeType: mimeType,
        fileSize: 3,
        mediaInfo: const VideoMediaInfo(
          width: 512,
          height: 288,
          durationMs: 15080,
        ),
      );

  test('exposes 4–30 seconds at each supported resolution', () {
    expect(videoModelsForProvider(provider.type), ['MiniMax-H3']);
    final model = lookupVideoChannelModel(provider.type, 'MiniMax-H3')!;
    expect(model.resolutions, {'480P', '768P', '1080P', '2K', '4K'});
    for (final resolution in model.resolutions) {
      expect(model.durationsForResolution(resolution), {
        for (var second = 4; second <= 30; second++) second,
      });
    }
  });

  test('encodes first and last frames and preserves mixed reference order', () {
    final api = client(MockClient((_) async => throw StateError('no HTTP')));
    final frames = api.encodeSubmission(request(VideoMode.first_last_frame), [
      reference(VideoInputRole.first_frame, 'image/png'),
      reference(VideoInputRole.last_frame, 'image/png'),
    ]);
    expect((frames['content'] as List).skip(1).map((item) => item['role']), [
      'first_frame',
      'last_frame',
    ]);
    final mixed = api.encodeSubmission(
      request(VideoMode.reference, prompt: '<Picture 1>, <Video 1>, <Audio 1>'),
      [
        reference(VideoInputRole.reference_image, 'image/png'),
        reference(VideoInputRole.reference_video, 'video/mp4'),
        reference(VideoInputRole.reference_audio, 'audio/mpeg'),
      ],
    );
    expect(mixed['content'], [
      {'type': 'text', 'text': '<Picture 1>, <Video 1>, <Audio 1>'},
      {
        'type': 'image_url',
        'image_url': {'url': 'data:image/png;base64,AQID'},
        'role': 'reference_image',
      },
      {
        'type': 'video_url',
        'video_url': {'url': 'data:video/mp4;base64,AQID'},
        'role': 'reference_video',
      },
      {
        'type': 'audio_url',
        'audio_url': {'url': 'data:audio/mpeg;base64,AQID'},
        'role': 'reference_audio',
      },
    ]);
  });

  test(
    'submits a text task and polls through moderation to the output URL',
    () async {
      final responses = [
        '{"task":{"status":"scheduled"}}',
        '{"task":{"status":"moderating"}}',
        '{"task":{"status":"running"}}',
        '{"task":{"status":"succeeded","content":{"url":"https://cdn.example/video.mp4"}}}',
      ].iterator;
      final api = client(
        MockClient((call) async {
          expect(call.headers['Authorization'], 'Bearer key');
          if (call.method == 'POST') {
            expect(call.url.path, '/minimax/v2/video_generation');
            expect(jsonDecode(call.body), {
              'model': 'MiniMax-H3',
              'content': [
                {'type': 'text', 'text': 'A city at dawn'},
              ],
              'resolution': '4K',
              'duration': 30,
              'ratio': '16:9',
              'mute_audio': true,
              'use_context_ir': false,
            });
            return http.Response('{"task_id":"job"}', 200);
          }
          expect(call.url.path, '/minimax/v2/query/video_generation/job');
          expect(responses.moveNext(), isTrue);
          return http.Response(responses.current, 200);
        }),
      );
      final task = await api.submitNative(request(VideoMode.text), []);
      expect((await api.queryNative(task)).status, VideoRemoteStatus.queued);
      expect((await api.queryNative(task)).status, VideoRemoteStatus.queued);
      expect((await api.queryNative(task)).status, VideoRemoteStatus.running);
      final completed = await api.queryNative(task);
      expect(completed.status, VideoRemoteStatus.succeeded);
      expect(completed.videoUrl.toString(), 'https://cdn.example/video.mp4');
    },
  );

  test('surfaces a business rejection returned with HTTP 200', () async {
    final api = client(
      MockClient(
        (_) async => http.Response(
          '{"RetCode":226638,"Message":"积分不足"}',
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      ),
    );
    await expectLater(
      api.submitNative(request(VideoMode.text), []),
      throwsA(
        isA<VideoException>()
            .having((e) => e.code, 'code', VideoErrorCode.rejected)
            .having((e) => e.providerMessage, 'message', '积分不足')
            .having((e) => e.detail, 'detail', contains('226638')),
      ),
    );
  });

  test('treats blocked moderation as a terminal generation failure', () async {
    final api = client(
      MockClient(
        (_) async => http.Response(
          '{"task":{"status":"blocked","error":{"code":"generation_failed","message":"Input failed moderation"}}}',
          200,
        ),
      ),
    );
    final result = await api.queryNative(
      VideoSubmission(
        taskId: 'job',
        modelId: 'MiniMax-H3',
        pollingUrl: api.queryUrl('job', 'MiniMax-H3'),
      ),
    );
    expect(result.status, VideoRemoteStatus.failed);
    expect(result.detail, contains('Input failed moderation'));
  });
}
