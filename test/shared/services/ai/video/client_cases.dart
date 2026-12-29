// 职责: 以固定上游回执验证视频模型的协议、能力和提交不确定性。
// 关联文件:
//   lib/shared/services/ai/video/client.dart
//   lib/shared/services/ai/video/ark.dart
//   lib/shared/services/ai/video/minimax.dart
//   lib/shared/services/ai/video/wan.dart
//   lib/shared/models/video/capabilities.dart

import 'dart:async';
import 'package:reveric/shared/services/plugins/files.dart';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/models/ai_provider.dart'
    show aiProviderBuiltinById;
import 'package:reveric/shared/models/video/capabilities.dart';
import 'package:reveric/shared/models/video/channels.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/models/video/task_result.dart';
import 'package:reveric/shared/services/ai/video/apibar.dart';
import 'package:reveric/shared/services/production/generate_orchestrator.dart'
    show compileProductionVideoRequest;
import 'package:reveric/shared/services/ai/video/ark.dart';
import 'package:reveric/shared/services/ai/video/modelgo.dart';
import 'package:reveric/shared/services/ai/video/tokendance.dart';
import 'package:reveric/shared/services/ai/video/new_api.dart';
import 'package:reveric/shared/services/ai/video/atlascloud.dart';
import 'package:reveric/shared/services/ai/video/bach.dart';
import 'package:reveric/shared/services/ai/video/openrouter.dart';
import 'package:reveric/shared/services/ai/video/agnes.dart';
import 'package:reveric/shared/services/ai/video/client.dart';
import 'package:reveric/shared/services/ai/video/minimax.dart';
import 'package:reveric/shared/services/ai/video/purefox.dart';
import 'package:reveric/shared/services/ai/video/wan.dart';
import '../../../../helpers/apibar_models.dart';
import '../../../../helpers/media_provider_types.dart';

VideoRequest request(
  VideoProtocol protocol,
  String model, {
  VideoMode mode = VideoMode.text,
  int duration = 5,
}) => VideoRequest(
  modelId: model,
  prompt: 'A bird flying',
  mode: mode,
  resolution: protocol == VideoProtocol.bach_video
      ? '1080p'
      : protocol == VideoProtocol.atlascloud_video
      ? '720p'
      : protocol == VideoProtocol.openrouter_video
      ? (lookupVideoChannelModel(
              videoProviderType(protocol),
              model,
            )?.resolutions.first ??
            '720p')
      : protocol == VideoProtocol.apibar_video ||
            protocol == VideoProtocol.ark_video ||
            protocol == VideoProtocol.new_api_video ||
            protocol == VideoProtocol.tokendance_video ||
            protocol == VideoProtocol.modelgo_video
      ? '720p'
      : protocol == VideoProtocol.minimax_video_v2
      ? '768P'
      : '720P',
  ratio:
      protocol != VideoProtocol.agnes_video &&
          protocol != VideoProtocol.openrouter_video &&
          (mode == VideoMode.first_frame || mode == VideoMode.first_last_frame)
      ? 'adaptive'
      : '16:9',
  durationSeconds: protocol == VideoProtocol.openrouter_video && duration == 5
      ? (lookupVideoChannelModel(
              videoProviderType(protocol),
              model,
            )?.minDurationSeconds ??
            duration)
      : duration,
  audio: protocol == VideoProtocol.openrouter_video
      ? (lookupVideoChannelModel(
                  videoProviderType(protocol),
                  model,
                )?.requiresAudio ==
                true
            ? true
            : null)
      : protocol == VideoProtocol.minimax_video_v2 ||
            protocol == VideoProtocol.agnes_video
      ? null
      : true,
  promptExtend: protocol == VideoProtocol.wan_video
      ? lookupVideoChannelModel(
          videoProviderType(protocol),
          model,
        )?.requestDefaults.promptExtend
      : null,
);

VideoReference reference(VideoInputRole role, {int duration = 2000}) =>
    VideoReference(
      role: role,
      url: 'https://reference.example/${role.name}',
      mimeType: switch (role.kind) {
        VideoMediaKind.image => 'image/png',
        VideoMediaKind.video => 'video/mp4',
        VideoMediaKind.audio => 'audio/mpeg',
      },
      fileSize: 100,
      mediaInfo: VideoMediaInfo(
        width: 720,
        height: 720,
        durationMs: duration,
        frameRate: 30,
      ),
    );

ApiBarVideoClient apiBarClient(http.Client transport) {
  registerApiBarFixture();
  return ApiBarVideoClient(
    aiProviderBuiltinById('apibar')!.copyWith(apiKey: 'secret'),
    transport,
    taskId: 'local-video',
  );
}

VideoClient client(VideoProtocol protocol, http.Client transport) =>
    switch (protocol) {
      VideoProtocol.apibar_video => apiBarClient(transport),
      VideoProtocol.new_api_video => NewApiVideoClient(
        httpClient: transport,
        providerType: videoProviderType(protocol),
        endpoint: Uri.parse('https://example.com/proxy/v1'),
        apiKey: 'secret',
      ),
      VideoProtocol.bach_video => BachVideoClient(
        httpClient: transport,
        providerType: videoProviderType(protocol),
        endpoint: Uri.parse('https://example.com/api/vdr'),
        apiKey: 'secret',
      ),
      VideoProtocol.atlascloud_video => AtlasCloudVideoClient(
        httpClient: transport,
        providerType: videoProviderType(protocol),
        apiKey: 'secret',
      ),
      VideoProtocol.openrouter_video => OpenRouterVideoClient(
        httpClient: transport,
        providerType: videoProviderType(protocol),
        apiKey: 'secret',
      ),
      VideoProtocol.agnes_video => AgnesVideoClient(
        httpClient: transport,
        providerType: videoProviderType(protocol),
        endpoint: Uri.parse('https://example.com/proxy/v1'),
        apiKey: 'secret',
      ),
      VideoProtocol.tokendance_video => tokenDanceVideoClient(
        aiProviderBuiltinById(
          'openai',
        )!.copyWith(type: 'tokendance', apiKey: 'secret'),
        request(protocol, 'seedance-2.6'),
        transport,
      ),
      VideoProtocol.modelgo_video => ModelGoContentClient(
        httpClient: transport,
        providerType: videoProviderType(protocol),
        endpoint: Uri.parse('https://api.modelgo.ai/v1'),
        apiKey: 'secret',
      ),
      VideoProtocol.ark_video => ArkVideoClient(
        httpClient: transport,
        providerType: videoProviderType(protocol),
        endpoint: Uri.parse('https://example.com/proxy/api/v3'),
        apiKey: 'secret',
      ),
      VideoProtocol.minimax_video_v2 => MinimaxVideoClient(
        httpClient: transport,
        providerType: videoProviderType(protocol),
        endpoint: Uri.parse('https://example.com/proxy'),
        apiKey: 'secret',
      ),
      VideoProtocol.wan_video => WanVideoClient(
        httpClient: transport,
        providerType: videoProviderType(protocol),
        endpoint: Uri.parse('https://example.com/proxy'),
        apiKey: 'secret',
      ),
      VideoProtocol.comfyui => throw UnsupportedError(
        'ComfyUI uses workflow fixtures',
      ),
      // PureFox 走 NDJSON 流，回执不是 JSON，专项用例在 purefox_test.dart。
      VideoProtocol.purefox_media => PurefoxVideoClient(
        httpClient: transport,
        providerType: videoProviderType(protocol),
        endpoint: Uri.parse('https://example.com/proxy/v1'),
        apiKey: 'secret',
      ),
    };

Map<String, dynamic> receipt(VideoProtocol protocol) => switch (protocol) {
  VideoProtocol.bach_video => {
    'code': 200,
    'data': {'task_id': 'task-1', 'status': 'TASK_PENDING'},
  },
  VideoProtocol.atlascloud_video => {
    'code': 200,
    'data': {'id': 'task-1', 'status': 'processing'},
  },
  VideoProtocol.openrouter_video ||
  VideoProtocol.new_api_video => {'id': 'task-1'},
  VideoProtocol.agnes_video => {
    'id': 'billing-task',
    'task_id': 'billing-task',
    'video_id': 'task-1',
  },
  VideoProtocol.tokendance_video ||
  VideoProtocol.modelgo_video ||
  VideoProtocol.ark_video => {'id': 'task-1'},
  VideoProtocol.apibar_video ||
  VideoProtocol.minimax_video_v2 => {'task_id': 'task-1'},
  VideoProtocol.wan_video => {
    'output': {'task_id': 'task-1', 'task_status': 'PENDING'},
  },
  VideoProtocol.comfyui => throw UnsupportedError(
    'ComfyUI uses workflow fixtures',
  ),
  VideoProtocol.purefox_media => throw UnimplementedError(
    'PureFox receipts are NDJSON frames, covered by purefox_test.dart',
  ),
};
Map<String, dynamic> result(
  VideoProtocol protocol,
  String status, {
  bool withUrl = true,
}) => switch (protocol) {
  VideoProtocol.bach_video => {
    'code': 200,
    'data': <String, dynamic>{
      'status': switch (status) {
        'queued' => 'TASK_PENDING',
        'running' => 'TASK_PROCESSING',
        'succeeded' => 'TASK_SUCCEEDED',
        'failed' => 'TASK_FAILED',
        _ => status,
      },
      if (withUrl) 'video_url': 'https://result.example/movie.mp4',
    },
  },
  VideoProtocol.atlascloud_video => {
    'code': 200,
    'data': {
      'id': 'task-1',
      'status': status == 'succeeded'
          ? 'completed'
          : status == 'running'
          ? 'processing'
          : status,
      'outputs': [if (withUrl) 'https://result.example/movie.mp4'],
    },
  },
  VideoProtocol.apibar_video => {
    'task_id': 'task-1',
    'status': switch (status) {
      'running' => 'in_progress',
      'succeeded' => 'completed',
      _ => status,
    },
    if (withUrl) 'video_url': 'https://result.example/movie.mp4',
  },
  VideoProtocol.openrouter_video || VideoProtocol.new_api_video => {
    if (withUrl) 'id': 'task-1',
    'status': switch (status) {
      'running' => 'in_progress',
      'succeeded' => 'completed',
      _ => status,
    },
  },
  VideoProtocol.agnes_video => {
    'id': 'billing-task',
    'status': switch (status) {
      'running' => 'in_progress',
      'succeeded' => 'completed',
      _ => status,
    },
    'internal_status': 'pending',
    if (withUrl) 'url': 'https://result.example/movie.mp4',
  },
  VideoProtocol.tokendance_video ||
  VideoProtocol.modelgo_video ||
  VideoProtocol.ark_video => {
    'id': 'task-1',
    'status': status,
    'content': {if (withUrl) 'video_url': 'https://result.example/movie.mp4'},
  },
  VideoProtocol.minimax_video_v2 => {
    'task': {
      'id': 'task-1',
      'status': status,
      'content': {if (withUrl) 'url': 'https://result.example/movie.mp4'},
    },
  },
  VideoProtocol.wan_video => {
    'output': {
      'task_id': 'task-1',
      'task_status': status.toUpperCase(),
      if (withUrl) 'video_url': 'https://result.example/movie.mp4',
    },
  },
  VideoProtocol.comfyui => throw UnsupportedError(
    'ComfyUI uses workflow fixtures',
  ),
  VideoProtocol.purefox_media => throw UnimplementedError(
    'PureFox results are NDJSON frames, covered by purefox_test.dart',
  ),
};

void main() {
  test(
    'APIBar uses discovered video limits and the existing audio default',
    () {
      final provider = aiProviderBuiltinById('apibar')!;
      final transport = MockClient(
        (_) async => fail('unexpected network call'),
      );
      addTearDown(transport.close);
      final api = client(VideoProtocol.apibar_video, transport);
      for (final audio in [null, true, false]) {
        final input = compileProductionVideoRequest(
          provider,
          VideoRequest(
            modelId: 'seedance-2.5',
            prompt: 'Bird',
            mode: VideoMode.reference,
            resolution: '480p',
            ratio: 'adaptive',
            audio: audio,
          ),
          [],
          {},
        );
        final body = api.encodeSubmission(input, []);
        expect(body['model'], 'seedance-2.5');
        expect(body['resolution'], '480p');
        expect(body['generate_audio'], audio ?? true);
        expect(body['aspect_ratio'], 'adaptive');
        expect(body.containsKey('draft'), isFalse);
      }
      final low = api.encodeSubmission(
        const VideoRequest(
          modelId: 'seedance-2.5',
          prompt: 'Bird',
          mode: VideoMode.reference,
          resolution: '480p',
          ratio: '16:9',
          audio: true,
        ),
        [reference(VideoInputRole.reference_video)],
      );
      expect(low['references'], hasLength(1));
      for (final resolution in ['720p', '1080p', '4k']) {
        final perSecond = request(
          VideoProtocol.apibar_video,
          'seedance-2.6',
          mode: VideoMode.reference,
        ).withResolution(resolution);
        expect(
          () => api.encodeSubmission(perSecond, [
            reference(VideoInputRole.reference_video),
          ]),
          throwsA(
            isA<VideoException>().having(
              (e) => e.field,
              'field',
              'video_count',
            ),
          ),
        );
        expect(
          api.encodeSubmission(perSecond, [
            reference(VideoInputRole.reference_image),
            reference(VideoInputRole.reference_audio),
          ])['references'],
          hasLength(2),
        );
      }
      final input = request(
        VideoProtocol.apibar_video,
        'seedance-2.6-per-call',
        mode: VideoMode.reference,
        duration: 4,
      );
      final body = api.encodeSubmission(input, [
        reference(VideoInputRole.reference_video, duration: 20000),
        reference(VideoInputRole.reference_audio, duration: 15000),
      ]);
      expect(body['seconds'], 4);
      expect(body['references'], hasLength(2));
      for (final seconds in [5, 6]) {
        final custom = compileProductionVideoRequest(
          provider,
          request(
            VideoProtocol.apibar_video,
            'future-video',
            duration: seconds,
          ),
          [],
          {},
        );
        if (seconds < 6) {
          expect(
            () => api.encodeSubmission(custom, []),
            throwsA(
              isA<VideoException>().having((e) => e.field, 'field', 'duration'),
            ),
          );
        } else {
          expect(
            api.encodeSubmission(custom, []).containsKey('generate_audio'),
            isFalse,
          );
        }
      }
    },
  );

  for (final (protocol, model) in [
    for (final id in [
      'doubao-seedance-2-5-260628',
      'doubao-seedance-2-5-flash-261115',
      'doubao-seedance-2-6-261215',
      'doubao-seedance-2-6-flash-261215',
    ])
      (VideoProtocol.ark_video, id),
    (VideoProtocol.new_api_video, 'seedance-2.5官方版'),
    for (final version in ['2.5', '2.5-flash', '2.6', '2.6-flash']) ...[
      (VideoProtocol.new_api_video, 'doubao-seedance-$version'),
      (VideoProtocol.atlascloud_video, 'bytedance/seedance-$version'),
      (VideoProtocol.modelgo_video, 'doubao-seedance-$version'),
      (VideoProtocol.tokendance_video, 'seedance-$version'),
    ],
  ]) {
    test(
      '$protocol $model maps editing and extension without changing reference generation',
      () {
        final transport = MockClient(
          (_) async => throw StateError('unexpected POST'),
        );
        addTearDown(transport.close);
        final api = client(protocol, transport);
        final source = reference(
          VideoInputRole.reference_video,
          duration: 4000,
        );
        for (final (mode, type) in [
          (VideoMode.reference, 'reference'),
          (VideoMode.video_edit, 'edit'),
          (VideoMode.video_extend, 'extend'),
        ]) {
          final input = VideoRequest(
            modelId: model,
            mode: mode,
            prompt: 'A bird flying',
            ratio: mode == VideoMode.video_extend ? 'adaptive' : '16:9',
            resolution: '720p',
            durationSeconds: 8,
            audio: true,
          );
          final body = api.encodeSubmission(input, [
            source,
            reference(VideoInputRole.reference_image),
            reference(VideoInputRole.reference_audio),
          ]);
          final data = body['metadata'] as Map? ?? body;
          expect(data['omni_reference_task_type'], type);
          if (protocol == VideoProtocol.atlascloud_video &&
              model.startsWith('bytedance/seedance-2.6')) {
            expect(
              data['aspect_ratio'],
              mode.usesSourceVideo ? 'auto' : '16:9',
            );
            expect(data, isNot(contains('ratio')));
          } else {
            expect(data['ratio'], mode.usesSourceVideo ? 'adaptive' : '16:9');
            expect(data, isNot(contains('aspect_ratio')));
          }
          expect(
            body['duration'] ?? int.parse(body['seconds'] as String),
            mode == VideoMode.video_edit ? -1 : 8,
          );
          if (protocol == VideoProtocol.atlascloud_video) {
            expect(body['model'], '$model/reference-to-video');
            expect(body['reference_videos'], [source.url]);
          } else {
            expect(body['model'], model);
            expect(data['content'][1]['role'], 'reference_video');
          }
        }
        final edit = request(protocol, model, mode: VideoMode.video_edit);
        for (final ms in [3999, 30001]) {
          expect(
            () => api.encodeSubmission(edit, [
              reference(VideoInputRole.reference_video, duration: ms),
            ]),
            throwsA(
              isA<VideoException>().having(
                (e) => e.field,
                'field',
                'input_duration',
              ),
            ),
          );
        }
        api.encodeSubmission(edit, [
          reference(VideoInputRole.reference_video, duration: 30000),
        ]);
        for (final refs in [
          <VideoReference>[],
          [source, source],
        ]) {
          expect(
            () => api.encodeSubmission(edit, refs),
            throwsA(
              isA<VideoException>().having(
                (e) => e.field,
                'field',
                'references',
              ),
            ),
          );
        }
      },
    );
  }

  for (final version in ['2.5-flash', '2.6', '2.6-flash']) {
    test(
      'AtlasCloud Seedance $version keeps frame and text requests outside omni mode',
      () {
        const protocol = VideoProtocol.atlascloud_video;
        final transport = MockClient(
          (_) async => throw StateError('unexpected POST'),
        );
        addTearDown(transport.close);
        final api = client(protocol, transport);
        final model = 'bytedance/seedance-$version';
        for (final mode in [
          VideoMode.text,
          VideoMode.first_frame,
          VideoMode.first_last_frame,
        ]) {
          final body = api.encodeSubmission(
            request(protocol, model, mode: mode),
            [
              if (mode != VideoMode.text) reference(VideoInputRole.first_frame),
              if (mode == VideoMode.first_last_frame)
                reference(VideoInputRole.last_frame),
            ],
          );
          expect(
            body['model'],
            mode == VideoMode.text
                ? '$model/text-to-video'
                : '$model/image-to-video',
          );
          expect(body, isNot(contains('omni_reference_task_type')));
          final v26 = version.startsWith('2.6');
          expect(
            body[v26 ? 'aspect_ratio' : 'ratio'],
            mode == VideoMode.text
                ? '16:9'
                : v26
                ? 'auto'
                : 'adaptive',
          );
          expect(body, isNot(contains(v26 ? 'ratio' : 'aspect_ratio')));
        }
      },
    );
  }

  test(
    'unified native video boundary preserves state and returns one URL',
    () async {
      final seen = <http.Request>[];
      final api = client(
        VideoProtocol.ark_video,
        MockClient((r) async {
          seen.add(r);
          return http.Response(
            jsonEncode(
              r.method == 'POST'
                  ? {'id': 'remote'}
                  : {
                      'status': 'succeeded',
                      'content': {'video_url': 'https://cdn.test/video.mp4'},
                    },
            ),
            200,
          );
        }),
      );
      final input = SubmitVideoInput(
        request: request(VideoProtocol.ark_video, 'doubao-seedance-2-5-260628'),
        references: [],
        defaults: {
          'extra': {'preserved': true},
        },
      );
      expect(input.toJson()['request']['defaults'], {
        'extra': {'preserved': true},
      });
      final scope = PluginFileScope(
        pluginId: 'builtin',
        providerId: 'instance',
        taskId: 'task',
      );
      await api.validateSubmission(input, scope);
      final submitted = await api.submit(input, scope) as ProviderSubmitted;
      expect(submitted.remoteTaskId, 'remote');
      expect(submitted.state?['queryUrl'], contains('/remote'));
      final result =
          await api.query(
                ProviderQueryInput(
                  submitted.remoteTaskId,
                  state: submitted.state,
                ),
              )
              as ProviderSucceeded;
      expect(result.outputs, hasLength(1));
      expect((result.outputs.single as ProviderUrlOutput).headers, isEmpty);
      expect(seen.map((r) => r.method), ['POST', 'GET']);
      scope.revoke();
    },
  );

  test(
    'POST query transport failure is classified by phase, not verb',
    () async {
      final api = client(
        VideoProtocol.ark_video,
        MockClient((request) async {
          expect(request.method, 'POST');
          throw TimeoutException('mock transport deadline');
        }),
      );
      for (final submitting in [false, true]) {
        await expectLater(
          api.sendRequest(
            'POST',
            Uri.parse('https://mock.invalid/query'),
            submitting: submitting,
            body: {},
          ),
          throwsA(
            isA<VideoException>().having(
              (e) => e.code,
              'phase error',
              submitting
                  ? VideoErrorCode.submission_unknown
                  : VideoErrorCode.unavailable,
            ),
          ),
        );
      }
    },
  );

  test(
    'Token Plan submits a custom model and parameters outside the picker presets',
    () async {
      const id = 'future-video';
      final api = WanVideoClient(
        providerType: 'qwen_token_plan',
        endpoint: Uri.parse('https://example.test'),
        apiKey: 'key',
        httpClient: MockClient((r) async {
          expect(r.method, 'POST');
          final body = jsonDecode(r.body);
          expect(body['model'], id);
          expect(body['parameters'], {
            'duration': 73,
            'resolution': '1440P',
            'ratio': '2:1',
            'audio': false,
          });
          expect(body['input']['media'].single['type'], 'reference_image');
          return http.Response(
            '{"output":{"task_id":"task-1","task_status":"PENDING"}}',
            200,
          );
        }),
      );
      addTearDown(api.httpClient.close);
      final task = await api.submitNative(
        const VideoRequest(
          modelId: id,
          prompt: 'Train',
          durationSeconds: 73,
          resolution: '1440P',
          ratio: '2:1',
          audio: false,
          mode: VideoMode.reference,
        ),
        [reference(VideoInputRole.reference_image)],
      );
      expect(task.taskId, 'task-1');
    },
  );

  for (final (suffix, mode, role) in [
    ('t2v', VideoMode.text, null),
    ('i2v', VideoMode.first_frame, VideoInputRole.first_frame),
    ('r2v', VideoMode.reference, VideoInputRole.reference_image),
  ]) {
    test(
      'Token Plan HappyHorse $suffix submits and polls native protocol',
      () async {
        final model = 'happyhorse-1.1-$suffix';
        final req = VideoRequest(
          modelId: model,
          prompt: 'A bird flying',
          mode: mode,
          resolution: '720P',
          ratio: suffix == 'i2v' ? 'adaptive' : '16:9',
        );
        final refs = role == null ? <VideoReference>[] : [reference(role)];
        var calls = 0;
        final api = WanVideoClient(
          providerType: 'qwen_token_plan',
          endpoint: wanVideoEndpoint(
            'https://token-plan.maas.qianwenaiapi.com/compatible-mode/v1',
          ),
          apiKey: 'plan-key',
          httpClient: MockClient((r) async {
            calls++;
            expect(r.headers['Authorization'], 'Bearer plan-key');
            if (r.method == 'POST') {
              expect(
                r.url.toString(),
                'https://token-plan.maas.qianwenaiapi.com/api/v1/services/aigc/video-generation/video-synthesis',
              );
              expect(r.headers['X-DashScope-Async'], 'enable');
              expect(jsonDecode(r.body), {
                'model': model,
                'input': {
                  'prompt': 'A bird flying',
                  if (role != null)
                    'media': [
                      {'type': role.name, 'url': refs.single.url.toString()},
                    ],
                },
                'parameters': {
                  'resolution': '720P',
                  'duration': 5,
                  if (suffix != 'i2v') 'ratio': '16:9',
                },
              });
              return http.Response(
                jsonEncode({
                  'output': {'task_id': 'task-1', 'task_status': 'PENDING'},
                }),
                200,
              );
            }
            expect(r.method, 'GET');
            expect(
              r.url.toString(),
              'https://token-plan.maas.qianwenaiapi.com/api/v1/tasks/task-1',
            );
            expect(r.headers.containsKey('X-DashScope-Async'), false);
            return http.Response(
              jsonEncode({
                'output': {
                  'task_status': 'SUCCEEDED',
                  'video_url': 'https://result.example/video.mp4',
                },
              }),
              200,
            );
          }),
        );
        addTearDown(api.httpClient.close);
        final task = await api.submitNative(req, refs);
        final result = await api.queryNative(task);
        expect(result.status, VideoRemoteStatus.succeeded);
        expect(result.videoUrl.toString(), 'https://result.example/video.mp4');
        expect(calls, 2);
      },
    );
  }

  for (final (mode, roles, taskType) in const [
    (VideoMode.text, <VideoInputRole>[], 'auto'),
    (VideoMode.first_frame, [VideoInputRole.first_frame], 'auto'),
    (VideoMode.first_last_frame, [VideoInputRole.last_frame], 'auto'),
    (
      VideoMode.first_last_frame,
      [VideoInputRole.first_frame, VideoInputRole.last_frame],
      'auto',
    ),
    (
      VideoMode.reference,
      [
        VideoInputRole.reference_image,
        VideoInputRole.reference_video,
        VideoInputRole.reference_audio,
      ],
      'reference',
    ),
    (
      VideoMode.video_edit,
      [VideoInputRole.reference_video, VideoInputRole.reference_audio],
      'edit',
    ),
    (VideoMode.video_extend, [VideoInputRole.reference_video], 'extend'),
  ]) {
    test('HappyWan Prime submits and polls ${mode.name} $roles', () async {
      const origin = 'https://maas.qianwenaiapi.com';
      final ratio = mode == VideoMode.video_extend ? 'adaptive' : '4:3';
      final refs = [for (final role in roles) reference(role, duration: 6000)];
      final api = WanVideoClient(
        providerType: 'qwen',
        endpoint: wanVideoEndpoint('$origin/compatible-mode/v1'),
        apiKey: 'secret',
        httpClient: MockClient((r) async {
          expect(r.headers['Authorization'], 'Bearer secret');
          if (r.method == 'POST') {
            expect(
              r.url.toString(),
              '$origin/api/v1/services/aigc/video-generation/video-synthesis',
            );
            expect(r.headers['X-DashScope-Async'], 'enable');
            expect(jsonDecode(r.body), {
              'model': 'happywan-prime',
              'input': {
                'prompt': 'A bird flying',
                if (refs.isNotEmpty)
                  'media': [
                    for (final ref in refs)
                      {'type': ref.role.name, 'url': ref.url},
                  ],
              },
              'parameters': {
                'reference_task_type': taskType,
                'resolution': '720P',
                'duration': mode == VideoMode.video_edit ? -1 : 45,
                'ratio': mode == VideoMode.video_edit ? 'adaptive' : ratio,
                'audio': false,
              },
            });
            return http.Response(
              '{"output":{"task_id":"task-1","task_status":"PENDING"}}',
              200,
            );
          }
          expect(r.method, 'GET');
          expect(r.url.toString(), '$origin/api/v1/tasks/task-1');
          expect(r.headers.containsKey('X-DashScope-Async'), false);
          return http.Response(
            '{"output":{"task_status":"SUCCEEDED",'
            '"video_url":"https://result.example/video.mp4"}}',
            200,
          );
        }),
      );
      addTearDown(api.httpClient.close);
      final task = await api.submitNative(
        VideoRequest(
          modelId: 'happywan-prime',
          prompt: 'A bird flying',
          mode: mode,
          resolution: '720P',
          ratio: ratio,
          durationSeconds: 45,
          audio: false,
        ),
        refs,
      );
      final result = await api.queryNative(task);
      expect(result.status, VideoRemoteStatus.succeeded);
      expect(result.videoUrl.toString(), 'https://result.example/video.mp4');
    });
  }

  test(
    'AtlasCloud frame modes select the image route and preserve both frames',
    () async {
      for (final mode in [VideoMode.first_frame, VideoMode.first_last_frame]) {
        final api = client(
          VideoProtocol.atlascloud_video,
          MockClient((r) async {
            final body = jsonDecode(r.body) as Map;
            expect(body['model'], 'bytedance/seedance-2.5/image-to-video');
            expect(body['image'], 'https://reference.example/first_frame');
            expect(
              body['last_image'],
              mode == VideoMode.first_last_frame
                  ? 'https://reference.example/last_frame'
                  : null,
            );
            expect(body.containsKey('reference_images'), false);
            expect(body.containsKey('omni_reference_task_type'), false);
            return http.Response(
              jsonEncode(receipt(VideoProtocol.atlascloud_video)),
              200,
            );
          }),
        );
        await api.submitNative(
          request(
            VideoProtocol.atlascloud_video,
            'bytedance/seedance-2.5',
            mode: mode,
          ),
          [
            reference(VideoInputRole.first_frame),
            if (mode == VideoMode.first_last_frame)
              reference(VideoInputRole.last_frame),
          ],
        );
      }
    },
  );
  test('program errors are not hidden behind submission uncertainty', () async {
    final bug = StateError('unexpected program error');
    final api = client(
      VideoProtocol.agnes_video,
      MockClient((_) async => throw bug),
    );
    await expectLater(
      api.submitNative(
        request(VideoProtocol.agnes_video, 'agnes-video-2.5'),
        [],
      ),
      throwsA(same(bug)),
    );
  });
  for (final status in [200, 503]) {
    test(
      'complete response body is recorded before parsing or rejecting HTTP $status',
      () async {
        final lines = <String>[];
        final original = debugPrint;
        debugPrint = (message, {wrapWidth}) {
          if (message != null) {
            lines.add(message);
          }
        };
        addTearDown(() => debugPrint = original);
        final body = 'not-json\n${'原始正文' * 20000}\nBearer test-response-token';
        final transport = MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(body),
            status,
            headers: {'content-type': 'application/json'},
          ),
        );
        addTearDown(transport.close);
        final api = client(VideoProtocol.minimax_video_v2, transport);
        final uri = Uri.parse(
          'https://example.com/v2/query/video_generation/task-1',
        );
        await expectLater(
          api.sendRequest('GET', uri, submitting: false),
          throwsA(isA<VideoException>()),
        );
        expect(
          lines.any(
            (line) => line.endsWith('GET $uri status=$status body=$body'),
          ),
          isTrue,
        );
      },
    );
  }
  test('transport failures retain a redacted diagnostic', () async {
    final lines = <String>[];
    final originalDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null) {
        lines.add(message);
      }
    };
    addTearDown(() => debugPrint = originalDebugPrint);
    final api = client(
      VideoProtocol.agnes_video,
      MockClient((_) async {
        throw http.ClientException(
          'connection reset secret https://private.example/?token=secret',
        );
      }),
    );
    await expectLater(
      api.submitNative(
        request(VideoProtocol.agnes_video, 'agnes-video-2.5'),
        [],
      ),
      throwsA(
        isA<VideoException>().having(
          (e) => e.code,
          'code',
          VideoErrorCode.submission_unknown,
        ),
      ),
    );
    final log = lines.join('\n');
    expect(log, contains('connection reset'));
    expect(log, contains('ClientException'));
    expect(log, isNot(contains('secret')));
    expect(log, contains('https://private.example/?token=[redacted]'));
  });
  test('HTTP error diagnostics retain URLs and redact credentials', () async {
    final lines = <String>[];
    final originalDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null) {
        lines.add(message);
      }
    };
    addTearDown(() => debugPrint = originalDebugPrint);
    final api = client(
      VideoProtocol.agnes_video,
      MockClient(
        (_) async => http.Response(
          jsonEncode({
            'error': {
              'message':
                  'No available channel secret Bearer upstream-token sk-private-key https://signed.example/video?token=private-token\nnext line',
            },
          }),
          503,
        ),
      ),
    );
    await expectLater(
      api.submitNative(
        request(VideoProtocol.agnes_video, 'agnes-video-2.5'),
        [],
      ),
      throwsA(isA<VideoException>()),
    );
    final log = lines
        .where((line) => line.contains('type=VideoException'))
        .join('\n');
    expect(
      lines.any(
        (line) =>
            line.contains('body=') &&
            line.contains('Bearer upstream-token') &&
            line.contains('sk-private-key'),
      ),
      isTrue,
    );
    expect(log, contains('status=503'));
    expect(log, contains('No available channel'));
    expect(log, contains('https://signed.example/video?token=private-token'));
    for (final sensitive in [
      'secret',
      'upstream-token',
      'sk-private-key',
      '\nnext line',
    ]) {
      expect(log, isNot(contains(sensitive)));
    }
  });
  for (final brokenBody in [false, true]) {
    test(
      'received HTTP 503 survives body ${brokenBody ? "failure" : "timeout"}',
      () async {
        final stream = StreamController<List<int>>();
        final transport = MockClient.streaming((_, _) async {
          if (brokenBody) {
            stream.addError(StateError('response interrupted'));
          }
          return http.StreamedResponse(stream.stream, 503);
        });
        final api = AgnesVideoClient(
          httpClient: transport,
          providerType: 'agnes',
          endpoint: Uri.parse('https://example.com/v1'),
          apiKey: 'secret',
          timeout: const Duration(milliseconds: 50),
        );
        await expectLater(
          api.submitNative(
            request(VideoProtocol.agnes_video, 'agnes-video-2.5'),
            [],
          ),
          throwsA(
            isA<VideoException>()
                .having((e) => e.code, 'code', VideoErrorCode.unavailable)
                .having((e) => e.statusCode, 'HTTP status', 503)
                .having(
                  (e) => e.messageKey,
                  'fallback',
                  LocaleKeys.aiServiceOverloaded,
                ),
          ),
        );
        await stream.close();
        transport.close();
      },
    );
  }
  test(
    'Agnes uses explicit frame fields and never falls back to the billing task ID',
    () async {
      final api = client(
        VideoProtocol.agnes_video,
        MockClient((_) async => http.Response('{"id":"billing-task"}', 200)),
      );
      final req = request(
        VideoProtocol.agnes_video,
        'agnes-video-2.5',
        mode: VideoMode.first_last_frame,
      );
      final refs = [
        reference(VideoInputRole.first_frame),
        reference(VideoInputRole.last_frame),
      ];
      final body = api.encode(req, refs);
      expect(body['mode'], 'keyframe');
      expect(body['first_frame'], 'https://reference.example/first_frame');
      expect(body['last_frame'], 'https://reference.example/last_frame');
      expect(body.containsKey('images'), false);
      await expectLater(
        api.submitNative(req, refs),
        throwsA(
          isA<VideoException>().having(
            (e) => e.code,
            'code',
            VideoErrorCode.submission_unknown,
          ),
        ),
      );
    },
  );
  test(
    'Agnes validates persisted polling model and encodes opaque video IDs',
    () async {
      final api = client(
        VideoProtocol.agnes_video,
        MockClient((_) => throw StateError('must not send')),
      );
      final url = api.queryUrl('video/id?x=1&y=2', 'agnes-video-2.5');
      expect(url.queryParameters['video_id'], 'video/id?x=1&y=2');
      await expectLater(
        api.queryNative(
          VideoSubmission(
            taskId: 'video/id?x=1&y=2',
            modelId: 'agnes-video-2.5',
            pollingUrl: url.replace(
              queryParameters: {
                ...url.queryParameters,
                'model_name': 'agnes-video-2.5-flash',
              },
            ),
          ),
        ),
        throwsA(
          isA<VideoException>().having(
            (e) => e.code,
            'code',
            VideoErrorCode.configuration_required,
          ),
        ),
      );
    },
  );
  test(
    'Wan removes only chat suffix while retaining host and proxy prefix',
    () {
      expect(
        wanVideoEndpoint(
          'https://maas.qianwenaiapi.com/compatible-mode/v1/',
        ).toString(),
        'https://maas.qianwenaiapi.com',
      );
      expect(
        wanVideoEndpoint(
          'https://custom.example/gateway/compatible-mode/v1',
        ).toString(),
        'https://custom.example/gateway',
      );
      expect(
        wanVideoEndpoint('https://custom.example/gateway').toString(),
        'https://custom.example/gateway',
      );
    },
  );
  for (final protocol in VideoProtocol.values.where(
    // PureFox 使用 NDJSON，ComfyUI 使用工作流历史，分别在专项测试覆盖。
    (protocol) =>
        protocol != VideoProtocol.purefox_media &&
        protocol != VideoProtocol.comfyui,
  )) {
    final fixtureModel = protocol == VideoProtocol.modelgo_video
        ? 'unlisted-model'
        : protocol == VideoProtocol.apibar_video ||
              protocol == VideoProtocol.tokendance_video
        ? 'seedance-2.6'
        : videoModelsForProvider(videoProviderType(protocol)).first;
    test(
      '$protocol preserves output review failure on a successful poll',
      () async {
        final payload = result(protocol, 'failed');
        final target =
            protocol == VideoProtocol.atlascloud_video ||
                protocol == VideoProtocol.bach_video
            ? payload['data'] as Map<String, dynamic>
            : payload;
        target['error'] = {
          'code': 'OutputVideoSensitiveContentDetected',
          'message': 'private diagnostic',
        };
        final api = client(
          protocol,
          MockClient((_) async => http.Response(jsonEncode(payload), 200)),
        );
        final model = fixtureModel;
        final received = await api.queryNative(
          VideoSubmission(
            taskId: 'task-1',
            modelId: model,
            pollingUrl: api.queryUrl('task-1', model),
          ),
        );
        expect(received.status, VideoRemoteStatus.failed);
        expect(received.messageKey, LocaleKeys.aiOutputContentRejected);
        expect(received.providerMessage, 'private diagnostic');
      },
    );
    test(
      '$protocol preserves structured upstream codes through a gateway',
      () async {
        for (final (status, error, expected) in [
          (
            400,
            {'code': 'InputImageSensitiveContentDetected.PolicyViolation'},
            LocaleKeys.aiInputCopyrightRejected,
          ),
          (
            403,
            {
              'code': 'OperationDenied.ServiceOverdue',
              'message': 'Request failed',
            },
            LocaleKeys.aiProviderPaymentRequired,
          ),
          (
            429,
            {'code': 'ServerOverloaded', 'message': 'Request failed'},
            LocaleKeys.aiServiceOverloaded,
          ),
          (
            400,
            {
              'code': 400,
              'message': 'Provider returned error',
              'metadata': {
                'raw': jsonEncode({
                  'error': {'code': 'ModelNotOpen'},
                }),
              },
            },
            LocaleKeys.aiModelNotActivated,
          ),
        ]) {
          final api = client(
            protocol,
            MockClient(
              (_) async => http.Response(jsonEncode({'error': error}), status),
            ),
          );
          await expectLater(
            api.submitNative(request(protocol, fixtureModel), []),
            throwsA(
              isA<VideoException>().having(
                (e) => e.messageKey,
                'safe key',
                expected,
              ),
            ),
          );
        }
      },
    );
    test(
      '$protocol identifies input image privacy rejection on HTTP 400',
      () async {
        final api = client(
          protocol,
          MockClient(
            (_) async => http.Response(
              jsonEncode({
                'error': {
                  'code':
                      'InputImageSensitiveContentDetected.PrivacyInformation',
                  'message':
                      "The request failed because the input image 'content[2]' 'content[3]' may contain real person. Request id: private-request-id",
                  'type': 'BadRequest',
                },
              }),
              400,
            ),
          ),
        );
        await expectLater(
          api.submitNative(request(protocol, fixtureModel), []),
          throwsA(
            isA<VideoException>()
                .having((e) => e.code, 'code', VideoErrorCode.rejected)
                .having((e) => e.statusCode, 'status', 400)
                .having(
                  (e) => e.messageKey,
                  'safe message key',
                  LocaleKeys.aiInputImagePrivacyRejected,
                )
                .having(
                  (e) => e.toString().contains('private-request-id'),
                  'no raw diagnostic',
                  false,
                ),
          ),
        );
      },
    );
    test(
      '$protocol reuses agent message matching without exposing raw errors',
      () async {
        for (final (body, expected) in [
          (
            '{"error":{"message":"No available channel for private-model"}}',
            LocaleKeys.aiProviderChannelUnavailable,
          ),
          (
            '{"message":"insufficient account balance"}',
            LocaleKeys.aiProviderPaymentRequired,
          ),
          (
            '{"error":"model not found: private-model"}',
            LocaleKeys.aiModelNotFound,
          ),
          (
            'data: {"error":{"message":"service temporarily overloaded"}}',
            LocaleKeys.aiServiceOverloaded,
          ),
          (
            '{"error":{"message":"private unknown upstream failure"}}',
            LocaleKeys.aiServiceOverloaded,
          ),
          (
            '<html>private upstream failure</html>',
            LocaleKeys.aiServiceOverloaded,
          ),
          ('{"error":', LocaleKeys.aiServiceOverloaded),
          ('', LocaleKeys.aiServiceOverloaded),
          ('x' * (64 * 1024 + 1), LocaleKeys.aiServiceOverloaded),
        ]) {
          var posts = 0;
          final api = client(
            protocol,
            MockClient((_) async {
              posts++;
              return http.Response(body, 503);
            }),
          );
          await expectLater(
            api.submitNative(request(protocol, fixtureModel), []),
            throwsA(
              isA<VideoException>()
                  .having((e) => e.code, 'code', VideoErrorCode.unavailable)
                  .having((e) => e.statusCode, 'HTTP status', 503)
                  .having((e) => e.messageKey, 'safe message key', expected)
                  .having(
                    (e) => e.providerMessage,
                    'original message',
                    body.contains('private unknown upstream failure')
                        ? 'private unknown upstream failure'
                        : anything,
                  )
                  .having(
                    (e) => e.toString().contains('private'),
                    'no raw response',
                    false,
                  ),
            ),
          );
          expect(posts, 1);
        }
      },
    );
    // New API 的 metadata 和内联素材契约由 new_api_media_test.dart 覆盖。
    // Seedance 的多模态字段断言只适用于这两个型号；AtlasCloud 其他端点
    // 的字段、模式和查询契约由 atlascloud_test.dart 覆盖。
    for (final model
        in protocol == VideoProtocol.new_api_video
            ? const <String>[]
            : protocol == VideoProtocol.apibar_video
            ? ['seedance-2.6-per-call']
            : protocol == VideoProtocol.atlascloud_video
            ? ['bytedance/seedance-2.5', 'bytedance/seedance-2.0']
            : videoModelsForProvider(videoProviderType(protocol))) {
      test('$model reference request and original-ID query contract', () async {
        final seen = <http.Request>[];
        final transport = MockClient((r) async {
          seen.add(r);
          expect(r.headers['Authorization'], 'Bearer secret');
          return http.Response(
            jsonEncode(
              r.method == 'POST'
                  ? receipt(protocol)
                  : result(protocol, 'succeeded'),
            ),
            200,
          );
        });
        final api = client(protocol, transport);
        final refs = [
          reference(
            protocol == VideoProtocol.openrouter_video
                ? VideoInputRole.first_frame
                : VideoInputRole.reference_image,
          ),
          if (protocol != VideoProtocol.openrouter_video &&
              model != 'agnes-video-2.5-flash')
            reference(VideoInputRole.reference_video),
          if (protocol != VideoProtocol.openrouter_video)
            reference(VideoInputRole.reference_audio),
        ];
        final submission = await api.submitNative(
          request(
            protocol,
            model,
            mode: protocol == VideoProtocol.openrouter_video
                ? VideoMode.first_frame
                : VideoMode.reference,
          ),
          refs,
        );
        final output = await api.queryNative(submission);
        expect(output.status, VideoRemoteStatus.succeeded);
        expect(
          output.videoUrl.toString(),
          protocol == VideoProtocol.openrouter_video
              ? 'https://openrouter.ai/api/v1/videos/task-1/content'
              : 'https://result.example/movie.mp4',
        );
        expect(seen.map((r) => r.method), ['POST', 'GET']);
        expect(seen.last.url, submission.pollingUrl);
        expect(submission.taskId, 'task-1');
        final body = jsonDecode(seen.first.body) as Map;
        expect(
          body[protocol == VideoProtocol.bach_video ? 'model_name' : 'model'],
          protocol == VideoProtocol.atlascloud_video
              ? '$model/reference-to-video'
              : model,
        );
        if (protocol == VideoProtocol.apibar_video) {
          expect(seen.first.url.path, '/v1/videos');
          expect(body['references'], [
            for (final ref in refs) {'role': ref.role.name, 'url': ref.url},
          ]);
        } else if (protocol == VideoProtocol.openrouter_video) {
          expect(seen.first.url.path, '/api/v1/videos');
          expect(body['frame_images'], [
            {
              'type': 'image_url',
              'image_url': {'url': 'https://reference.example/first_frame'},
              'frame_type': 'first_frame',
            },
          ]);
        } else if (protocol == VideoProtocol.bach_video) {
          expect(seen.first.url.path, '/api/vdr/video/v2');
          expect(seen.last.url.path, '/api/vdr/video/v2/task-1');
          expect(body['input'], {
            'task': 'r2v',
            'prompt': 'A bird flying',
            'duration': 5,
            'aspect_ratio': '16:9',
            'resolution': '1080p',
            'generate_audio': true,
            'reference_inputs': [
              for (final ref in refs)
                {'type': ref.role.kind.name, 'url': ref.url},
            ],
          });
        } else if (protocol == VideoProtocol.atlascloud_video) {
          expect(
            seen.first.url.toString(),
            'https://api.atlascloud.ai/api/v1/model/generateVideo',
          );
          expect(seen.last.url.path, '/api/v1/model/prediction/task-1');
          expect(body['reference_images'], [
            'https://reference.example/reference_image',
          ]);
          expect(body['reference_videos'], [
            'https://reference.example/reference_video',
          ]);
          expect(body['reference_audios'], [
            'https://reference.example/reference_audio',
          ]);
          expect(body['generate_audio'], true);
          expect(body['duration'], 5);
          expect(
            body['omni_reference_task_type'],
            model.endsWith('2.5') ? 'reference' : null,
          );
        } else if (protocol == VideoProtocol.agnes_video) {
          expect(seen.first.url.path, '/proxy/v1/videos');
          expect(seen.last.url.path, '/proxy/agnesapi');
          expect(seen.last.url.queryParameters, {
            'video_id': 'task-1',
            'model_name': model,
          });
          expect(body, {
            'model': model,
            'prompt': 'A bird flying',
            'seconds': '5',
            'size': '720P',
            'aspect_ratio': '16:9',
            'mode': 'reference',
            'images': ['https://reference.example/reference_image'],
            'audios': ['https://reference.example/reference_audio'],
            if (model != 'agnes-video-2.5-flash')
              'videos': [
                {'url': 'https://reference.example/reference_video'},
              ],
          });
        } else if (protocol == VideoProtocol.wan_video) {
          expect(
            seen.first.url.path,
            '/proxy/api/v1/services/aigc/video-generation/video-synthesis',
          );
          expect(seen.last.url.path, '/proxy/api/v1/tasks/task-1');
          expect(seen.first.headers['X-DashScope-Async'], 'enable');
          // 查询接口是同步接口，携带异步头会被 workspace Endpoint 403 拒绝。
          expect(
            seen.last.headers.containsKey('X-DashScope-Async'),
            false,
            reason: '任务查询不得携带异步请求头',
          );
          expect(body['input']['media'], [
            for (final ref in refs)
              {'type': ref.role.name, 'url': ref.url.toString()},
          ]);
          expect(body['parameters'], {
            'resolution': '720P',
            'duration': 5,
            'ratio': '16:9',
            'audio': true,
            if (model == 'happywan' || model == 'happywan-prime')
              'reference_task_type': 'reference'
            else
              'prompt_extend': true,
          });
        } else {
          expect(body['content'], [
            {'type': 'text', 'text': 'A bird flying'},
            for (final ref in refs)
              {
                'type': '${ref.role.kind.name}_url',
                '${ref.role.kind.name}_url': {'url': ref.url.toString()},
                'role': ref.role.name,
              },
          ]);
          if (protocol == VideoProtocol.ark_video) {
            expect(
              seen.first.url.path,
              '/proxy/api/v3/contents/generations/tasks',
            );
            if (model.startsWith('doubao-seedance-2-5-') ||
                model.startsWith('doubao-seedance-2-6-')) {
              expect(body['omni_reference_task_type'], 'reference');
            } else {
              expect(body.containsKey('omni_reference_task_type'), false);
            }
            expect(body['generate_audio'], true);
          } else {
            expect(seen.first.url.path, '/proxy/v2/video_generation');
            expect(
              seen.last.url.path,
              '/proxy/v2/query/video_generation/task-1',
            );
            expect(body.containsKey('generate_audio'), false);
          }
        }
      });
      test('$model rejects unsupported inputs before network', () async {
        final api = client(
          protocol,
          MockClient((_) => throw StateError('must not send')),
        );
        final maxDuration = lookupVideoChannelModel(
          videoProviderType(protocol),
          model,
          providerId: api.providerId,
        )!.maxDurationSeconds;
        await expectLater(
          api.submitNative(request(protocol, model), [
            reference(VideoInputRole.reference_image),
          ]),
          throwsA(isA<VideoException>()),
        );
        await expectLater(
          api.submitNative(
            request(protocol, model, duration: maxDuration + 1),
            [],
          ),
          throwsA(isA<VideoException>()),
        );
        await expectLater(
          api.submitNative(
            request(protocol, model, mode: VideoMode.first_frame),
            [
              reference(VideoInputRole.first_frame),
              reference(VideoInputRole.reference_audio),
            ],
          ),
          throwsA(isA<VideoException>()),
        );
      });
    }
    final model = fixtureModel;
    test(
      '$protocol maps all task states and rejects success without URL',
      () async {
        final api = client(
          protocol,
          MockClient((_) async => http.Response('{}', 200)),
        );
        for (final entry in {
          'queued': VideoRemoteStatus.queued,
          'running': VideoRemoteStatus.running,
          'failed': VideoRemoteStatus.failed,
          'cancelled': VideoRemoteStatus.cancelled,
          'UNKNOWN': VideoRemoteStatus.unknown,
        }.entries) {
          expect(
            api.decodeResult(result(protocol, entry.key)).status,
            entry.value,
          );
        }
        expect(
          () => api.decodeResult(result(protocol, 'succeeded', withUrl: false)),
          throwsA(anything),
        );
      },
    );
    test(
      '$protocol HTTP rejection, auth and throttling are distinct',
      () async {
        for (final entry in {
          400: VideoErrorCode.rejected,
          401: VideoErrorCode.authentication,
          403: VideoErrorCode.authentication,
          429: VideoErrorCode.rate_limited,
          500: VideoErrorCode.unavailable,
          503: VideoErrorCode.unavailable,
        }.entries) {
          final api = client(
            protocol,
            MockClient(
              (_) async => http.Response(
                'secret https://signed.example/?token=secret',
                entry.key,
                headers: {'retry-after': '120'},
              ),
            ),
          );
          await expectLater(
            api.submitNative(request(protocol, model), []),
            throwsA(
              isA<VideoException>()
                  .having((e) => e.code, 'code', entry.value)
                  .having(
                    (e) => e.toString().contains('secret'),
                    'redacted',
                    false,
                  )
                  .having(
                    (e) => e.retryAfter,
                    'retryAfter',
                    const Duration(seconds: 120),
                  ),
            ),
          );
        }
      },
    );
    test(
      '$protocol missing receipt or network failure never resubmits',
      () async {
        for (final response in ['{}', 'not JSON']) {
          var posts = 0;
          final api = client(
            protocol,
            MockClient((_) async {
              posts++;
              return http.Response(response, 200);
            }),
          );
          await expectLater(
            api.submitNative(request(protocol, model), []),
            throwsA(
              isA<VideoException>().having(
                (e) => e.code,
                'code',
                VideoErrorCode.submission_unknown,
              ),
            ),
          );
          expect(posts, 1);
        }
        var posts = 0;
        final api = client(
          protocol,
          MockClient((_) async {
            posts++;
            throw TimeoutException('secret');
          }),
        );
        await expectLater(
          api.submitNative(request(protocol, model), []),
          throwsA(
            isA<VideoException>().having(
              (e) => e.code,
              'code',
              VideoErrorCode.submission_unknown,
            ),
          ),
        );
        expect(posts, 1);
      },
    );
    test(
      '$protocol will not send credentials to changed polling URL',
      () async {
        final api = client(
          protocol,
          MockClient((_) => throw StateError('must not send')),
        );
        await expectLater(
          api.queryNative(
            VideoSubmission(
              taskId: 'task-1',
              modelId: fixtureModel,
              pollingUrl: Uri.parse('https://foreign.example/tasks/task-1'),
            ),
          ),
          throwsA(
            isA<VideoException>().having(
              (e) => e.code,
              'code',
              VideoErrorCode.configuration_required,
            ),
          ),
        );
      },
    );
  }
  test(
    'channel alias uses catalog validation while preserving the request model ID',
    () async {
      const model = 'bytedance/seedance-2.5/image-to-video';
      var posts = 0;
      final api = client(
        VideoProtocol.ark_video,
        MockClient((r) async {
          posts++;
          final body = jsonDecode(r.body) as Map;
          expect(body['model'], model);
          return http.Response('{"id":"task-alias"}', 200);
        }),
      );
      await api.submitNative(
        request(VideoProtocol.ark_video, model, mode: VideoMode.first_frame),
        [reference(VideoInputRole.first_frame)],
      );
      expect(posts, 1);
      await expectLater(
        api.submitNative(
          request(VideoProtocol.ark_video, model, duration: 31),
          [],
        ),
        throwsA(
          isA<VideoException>().having((e) => e.field, 'field', 'duration'),
        ),
      );
      expect(posts, 1);
    },
  );
  test('Wan input plus output duration budget is enforced', () {
    final caps = VideoCapabilities(videoProviderType(VideoProtocol.wan_video));
    expect(
      () => caps.validate(
        request(
          VideoProtocol.wan_video,
          'wan3.0-video',
          mode: VideoMode.reference,
          duration: 20,
        ),
        [reference(VideoInputRole.reference_video, duration: 15000)],
      ),
      throwsA(
        isA<VideoException>().having((e) => e.field, 'field', 'total_duration'),
      ),
    );
  });
  test(
    'versioned persistence excludes immediate URL and rejects newer schema',
    () {
      final value = request(
        VideoProtocol.ark_video,
        'doubao-seedance-2-5-260628',
      );
      expect(VideoRequest.fromJson(value.toJson()).toJson(), value.toJson());
      expect(
        () => VideoRequest.fromJson({...value.toJson(), 'version': 2}),
        throwsFormatException,
      );
    },
  );
}
