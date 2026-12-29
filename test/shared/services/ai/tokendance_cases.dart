// 职责: 验证 TokenDance 手动添加、协议发现、跨启动恢复及媒体请求。
// 关联文件:
//   lib/shared/models/tokendance.dart
//   lib/shared/services/ai/tokendance.dart
//   lib/shared/services/ai/video/tokendance.dart
//   lib/shared/services/ai/image/tokendance.dart
//   lib/shared/services/ai/provider_initializer.dart
import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/agent/client.dart' show TextDelta;
import 'package:reveric/shared/agent/message.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/gateway_chat_protocol.dart';
import 'package:reveric/shared/models/image/channels.dart';
import 'package:reveric/shared/models/provider_brand.dart';
import 'package:reveric/shared/models/tokendance.dart';
import 'package:reveric/shared/models/video/channels.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/models/video/task_result.dart';
import 'package:reveric/shared/services/ai/image/client.dart';
import 'package:reveric/shared/services/ai/image/tokendance.dart';
import 'package:reveric/shared/services/ai/media_catalog_cache.dart';
import 'package:reveric/shared/services/ai/provider_initializer.dart';
import 'package:reveric/shared/services/ai/tokendance.dart';
import 'package:reveric/shared/services/ai/video/tokendance.dart';
import 'package:reveric/shared/services/app_initialization.dart';
import 'package:reveric/shared/widgets/settings/provider_config_panel.dart';
import 'package:reveric/shared/widgets/settings/provider_type_picker.dart';

const _root = 'https://tokendance.space/gateway';
const _appUrl = 'https://tokendance.space/apps/01MAYY79E73V1CXCD20Y1J8QVJ';
const _url = 'https://cdn.example/out';
const _chat = {
  'alias-chat': 'openai:chat-completions',
  'alias-responses': 'openai:responses',
  'alias-anthropic': 'anthropic:messages',
  'alias-gemini': 'gemini:generate-content',
};
final _rows = [
  for (final entry in _chat.entries)
    {
      'id': entry.key,
      'supported_protocols': [entry.value],
    },
  {'id': 'claude-test', 'supported_protocols': _chat.values.toList()},
  {
    'id': 'gpt-test',
    'supported_protocols': ['openai:chat-completions'],
  },
  {
    'id': 'vision',
    'supported_protocols': ['gemini:generate-content'],
    'output_modalities': ['image', 'text'],
  },
  {
    'id': 'seedream-5.5',
    'supported_protocols': [
      'ark:image-generations',
      'openai:image-generations',
    ],
  },
  {
    'id': 'alias-video',
    'supported_protocols': ['seedance:generations'],
  },
  {
    'id': 'mimo-v2.5-tts',
    'supported_protocols': ['openai:chat-completions'],
  },
  {'id': 'missing'},
  {
    'id': 'unknown',
    'supported_protocols': ['unknown:other'],
  },
];

http.Response _json(Object data) => http.Response(
  jsonEncode(data),
  200,
  headers: {'content-type': 'application/json'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final provider = aiProviderBuiltinById('openai')!.copyWith(
    id: 'prv_td',
    type: 'tokendance',
    builtin: false,
    apiKey: 'test-key',
    baseUrl: 'https://ignored.invalid',
  );
  tearDown(() => clearTokenDanceCatalog(provider.id));
  test('Kling 4.5 Preview routes catalog modes through v3', () {
    const id = 'kling-4.5-preview';
    final channel = lookupVideoChannelModel(provider.type, id)!;
    for (final mode in channel.capabilities.modes) {
      expect(
        tokenDanceVideoRoute(provider, id, mode),
        mode == VideoMode.text ? 'kling/v3/text2video' : 'kling/v3/image2video',
      );
    }
  });
  test(
    'available manually without an installation or upgrade preset',
    () async {
      expect(providerTypePickerTypes(), contains('tokendance'));
      expect(providerTypePickerKinds('tokendance'), [
        AiModelKind.chat,
        AiModelKind.image,
        AiModelKind.video,
      ]);
      expect(provider.effectiveBaseUrl, '$_root/v1');
      expect(aiProviderBuiltinById('tokendance'), isNull);
      expect(
        defaultAppInitializationTasks().any((t) => t.id.contains('tokendance')),
        isFalse,
      );
      expect(imageModelsForProvider('tokendance'), isEmpty);
      expect(videoModelsForProvider('tokendance'), isEmpty);
      expect(
        (await rootBundle.load(providerLogoAsset('tokendance')!)).lengthInBytes,
        greaterThan(0),
      );
    },
  );
  test(
    'public catalog filters by protocol and restores all kinds together',
    () async {
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      final cache = MediaCatalogCache(db.cacheRecordDao);
      await http.runWithClient(
        () async {
          expect(
            await fetchProviderModels(provider, cache: cache),
            unorderedEquals([..._chat.keys, 'claude-test', 'gpt-test']),
          );
          expect(await fetchProviderModels(provider, kind: AiModelKind.image), [
            'seedream-5.5',
            'vision',
          ]);
          expect(await fetchProviderModels(provider, kind: AiModelKind.video), [
            'alias-video',
          ]);
        },
        () => MockClient((request) async {
          expect(request.url.toString(), '$_root/v1/models');
          expect(request.headers.containsKey('authorization'), isFalse);
          expect(request.headers['X-App-URL'], isNull);
          return _json({'data': _rows});
        }),
      );
      clearTokenDanceCatalog(provider.id);
      await restoreTokenDanceCatalogs([provider], cache);
      expect(
        provider.gatewayChatProtocol('claude-test'),
        GatewayChatProtocol.anthropic,
      );
      expect(
        provider.gatewayChatProtocol('gpt-test'),
        GatewayChatProtocol.openai,
      );
      expect(
        provider.gatewayChatProtocol('alias-responses'),
        GatewayChatProtocol.responses,
      );
      expect(usesGatewayGeminiImage(provider, 'vision'), isTrue);
      expect(
        usesGatewayGeminiImage(provider.copyWith(apiKey: 'new'), 'vision'),
        isFalse,
      );
      expect(tokenDanceModel(provider, 'alias-video')!.video, isTrue);
      await expectLater(
        tokenDanceModelIds(
          provider,
          [_rows.first, _rows.first],
          AiModelKind.chat,
          cache,
        ),
        throwsFormatException,
      );
      expect(
        provider.gatewayChatProtocol('alias-gemini'),
        GatewayChatProtocol.gemini,
      );
    },
  );

  for (final (id, path, header, field) in [
    ('alias-chat', 'v1/chat/completions', 'authorization', 'messages'),
    ('alias-responses', 'v1/responses', 'authorization', 'input'),
    ('alias-anthropic', 'v1/messages', 'x-api-key', 'messages'),
    (
      'alias-gemini',
      'v1beta/models/alias-gemini:generateContent',
      'x-goog-api-key',
      'contents',
    ),
  ]) {
    test('routes $id using only its declared protocol', () async {
      await tokenDanceModelIds(provider, _rows, AiModelKind.chat, null);
      final initializer = AiProviderInitializer(
        config: provider,
        chatModel: id,
        httpClient: MockClient((request) async {
          expect(request.url.toString(), '$_root/$path');
          expect(request.headers['X-App-URL'], _appUrl);
          expect(
            request.headers[header],
            header == 'authorization' ? 'Bearer test-key' : 'test-key',
          );
          expect(jsonDecode(request.body)[field], isNotEmpty);
          return _json(switch (id) {
            'alias-responses' => {
              'id': 'resp_1',
              'object': 'response',
              'created_at': 1,
              'model': id,
              'status': 'completed',
              'output': [
                {
                  'type': 'message',
                  'id': 'msg_1',
                  'role': 'assistant',
                  'status': 'completed',
                  'content': [
                    {'type': 'output_text', 'text': 'ok', 'annotations': []},
                  ],
                },
              ],
            },
            'alias-anthropic' => {
              'id': 'msg_1',
              'type': 'message',
              'role': 'assistant',
              'model': id,
              'content': [
                {'type': 'text', 'text': 'ok'},
              ],
              'stop_reason': 'end_turn',
              'usage': {'input_tokens': 1, 'output_tokens': 1},
            },
            'alias-gemini' => {
              'candidates': [
                {
                  'content': {
                    'role': 'model',
                    'parts': [
                      {'text': 'ok'},
                    ],
                  },
                  'finishReason': 'STOP',
                  'index': 0,
                },
              ],
            },
            _ => {
              'id': 'chatcmpl-1',
              'object': 'chat.completion',
              'created': 1,
              'model': id,
              'choices': [
                {
                  'index': 0,
                  'finish_reason': 'stop',
                  'message': {'role': 'assistant', 'content': 'ok'},
                },
              ],
            },
          });
        }),
      );
      addTearDown(initializer.dispose);
      final client = await initializer.initialize();
      final result = await client.chat(
        messages: [AgentMessage.user(id: 'u', content: 'test')],
      );
      expect(result.text, 'ok');
    });
  }

  test('streaming preserves attribution and session headers', () async {
    final initializer = AiProviderInitializer(
      config: provider,
      chatModel: 'alias-chat',
      traceHeadersProvider: () => {'x-session-id': 'session-1'},
    );
    addTearDown(initializer.dispose);
    await http.runWithClient(
      () async {
        final client = await initializer.initialize();
        final events = await client
            .chatStream(
              messages: [AgentMessage.user(id: 'u', content: 'test')],
            )
            .toList();
        expect(events.whereType<TextDelta>().map((e) => e.text).join(), 'ok');
      },
      () => MockClient((request) async {
        expect(request.url.toString(), '$_root/v1/chat/completions');
        expect(request.headers['X-App-URL'], _appUrl);
        expect(request.headers['x-session-id'], 'session-1');
        expect(request.headers['Authorization'], 'Bearer test-key');
        expect(jsonDecode(request.body)['stream'], true);
        return http.Response(
          'data: {"choices":[{"index":0,"delta":{"content":"ok"},"finish_reason":"stop"}]}\n\n'
          'data: [DONE]\n\n',
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }),
    );
  });

  test('Kling submits once and retrieves the image from the task', () async {
    final context = ImageOutputContext(provider);
    final client = TokenDanceKlingImageClient(provider, longImage: false);
    await http.runWithClient(
      () async {
        final receipt = await client.submit(
          const SubmitImageInput(prompt: 'cat', modelId: 'kling-image-4.0'),
          context,
        );
        final result =
            await client.query(
                  ProviderQueryInput(receipt.remoteTaskId),
                  context,
                )
                as ProviderSucceeded;
        final output = result.outputs.single as ProviderUrlOutput;
        expect(output.url, _url);
        expect(output.headers, isEmpty);
      },
      () => MockClient((req) async {
        expect(req.headers['authorization'], 'Bearer test-key');
        expect(req.headers['X-App-URL'], _appUrl);
        if (req.method == 'POST') {
          expect(req.url.toString(), '$_root/kling/v2/image-generation');
          expect(jsonDecode(req.body)['model_name'], 'kling-image-4.0');
          return _json({
            'data': {'id': 't'},
          });
        }
        expect(req.url.toString(), '$_root/kling/v2/image-generation/t');
        return _json({
          'data': [
            {
              'status': 'succeeded',
              'outputs': [
                {'url': _url},
              ],
            },
          ],
        });
      }),
    );
  });

  for (final (id, create, poll, resolution, receipt, result) in [
    (
      'alias-video',
      'ark/v3/generations/tasks',
      'ark/v3/generations/tasks',
      '720p',
      {'id': '1'},
      {
        'status': 'succeeded',
        'content': {'video_url': _url},
      },
    ),
    for (final (name, model) in [
      ('wan3', 'wan3.0-video'),
      ('happywan', 'happywan-prime'),
      ('happyhorse', 'happyhorse-1.1-t2v'),
    ])
      (
        model,
        'alibaba/$name/v1/video-synthesis',
        'alibaba/$name/v1/tasks',
        '720P',
        {
          'output': {'task_id': '1'},
        },
        {
          'output': {'task_status': 'SUCCEEDED', 'video_url': _url},
        },
      ),
    (
      'minimax-h3',
      'minimax/v2/video_generation',
      'minimax/v2/query/video_generation',
      '768P',
      {'task_id': 1},
      {
        'task': {
          'status': 'succeeded',
          'content': {'url': _url},
        },
      },
    ),
    (
      'kling-4.0',
      'kling/v2/text2video',
      'kling/v2/text2video',
      '720p',
      {
        'data': {'id': '1'},
      },
      {
        'data': [
          {
            'status': 'succeeded',
            'outputs': [
              {'type': 'video', 'url': _url},
            ],
          },
        ],
      },
    ),
    (
      'pixverse-v7-t2v',
      'pixverse/openapi/v2/video/text/generate',
      'pixverse/openapi/v2/video/result',
      '480p',
      {
        'ErrCode': 0,
        'Resp': {'video_id': 1},
      },
      {
        'ErrCode': 0,
        'Resp': {'status': 1, 'url': _url},
      },
    ),
  ]) {
    test(
      '$id submits, restores without discovery, and decodes the output',
      () async {
        await tokenDanceModelIds(provider, _rows, AiModelKind.video, null);
        final defaults = lookupVideoChannelModel(
          provider.type,
          id,
        )?.requestDefaults;
        final request = VideoRequest(
          modelId: id,
          prompt: 'test',
          mode: VideoMode.text,
          resolution: resolution,
          ratio: '16:9',
          audio: defaults?.audio,
          promptExtend: defaults?.promptExtend,
        );
        final transport = MockClient((req) async {
          expect(req.headers['authorization'], 'Bearer test-key');
          expect(req.headers['X-App-URL'], _appUrl);
          if (req.method == 'POST') {
            expect(req.url.toString(), '$_root/$create');
            final body = jsonDecode(req.body);
            expect(body['model'] ?? body['model_name'], id);
            return _json(receipt);
          }
          expect(req.url.toString(), '$_root/$poll/1');
          return _json(result);
        });
        final client = tokenDanceVideoClient(provider, request, transport);
        final task = await client.submitNative(request, []);
        clearTokenDanceCatalog(provider.id);
        final restored = tokenDanceVideoClient(
          provider,
          request,
          transport,
          pollingUrl: task.pollingUrl.toString(),
        );
        final decoded = await restored.queryNative(task);
        expect(decoded.status, VideoRemoteStatus.succeeded);
        expect(decoded.videoUrl.toString(), _url);
        expect(restored.outputHeaders(decoded.videoUrl!, task), isEmpty);
      },
    );
  }
}
