// 职责: 验证 ModelGo 内置入口、模型分类和聊天、视频、语音协议。
// 关联文件:
//   lib/shared/models/modelgo.dart
//   lib/shared/widgets/settings/provider_config_panel.dart
//   lib/shared/services/ai/provider_initializer.dart
//   lib/shared/services/ai/video/modelgo.dart
//   lib/shared/providers/production_audio.dart
import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/services/ai/media_catalog_cache.dart';
import 'package:reveric/shared/services/ai/modelgo.dart';
import 'package:reveric/shared/models/gateway_chat_protocol.dart';
import 'package:reveric/shared/models/modelgo.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/agent/agent_tool_dispatcher.dart';
import 'package:reveric/shared/agent/client.dart';
import 'package:reveric/shared/agent/message.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/audio/request.dart';
import 'package:reveric/shared/models/image/channels.dart';
import 'package:reveric/shared/models/image/choices.dart';
import 'package:reveric/shared/models/provider_brand.dart';
import 'package:reveric/shared/models/provider_model.dart';
import 'package:reveric/shared/models/video/channels.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/models/video/task_result.dart';
import 'package:reveric/shared/providers/production_audio.dart';
import 'package:reveric/shared/services/ai/provider_initializer.dart';
import 'package:reveric/shared/services/ai/video/modelgo.dart';
import 'package:reveric/shared/widgets/settings/provider_config_panel.dart';
import 'package:reveric/shared/widgets/settings/provider_type_picker.dart';
import 'package:reveric/shared/widgets/settings/providers/registry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final provider = aiProviderBuiltinById(
    'modelgo',
  )!.copyWith(apiKey: 'test-key', baseUrl: 'https://ignored.invalid');
  const base = 'https://api.modelgo.ai/v1';
  tearDown(() => clearModelGoCatalog(provider.id));

  test('the preset offers all four categories and a console link', () async {
    expect(providerTypePickerTypes().first, 'modelgo');
    expect(providerTypePickerKinds('modelgo'), [
      AiModelKind.chat,
      AiModelKind.image,
      AiModelKind.video,
      AiModelKind.audio,
    ]);
    expect(
      providerChannelUrls['modelgo'],
      'https://modelgo.ai/?utm_source=reveric&utm_medium=sponsorship&utm_content=readme&campaign_id=reveric&ad_group_id=readme',
    );
    expect(providerShowcases, contains('modelgo'));
    final asset = await rootBundle.load(providerLogoAsset('modelgo')!);
    expect(asset.lengthInBytes, greaterThan(0));
  });

  test(
    'Gemini image models route via gateway before discovery and isolate key rotation',
    () {
      final isolated = provider.copyWith(id: 'img-fallback');
      addTearDown(() => clearModelGoCatalog(isolated.id));

      expect(
        usesModelGoGeminiImage(isolated, 'gemini-3.1-flash-image'),
        isTrue,
      );
      expect(
        usesModelGoGeminiImage(isolated, ' gemini-3.1-flash-image '),
        isTrue,
      );
      expect(usesModelGoGeminiImage(isolated, 'doubao-seedream-5.5'), isFalse);
      expect(
        lookupImageChannelModel(
          'modelgo',
          'gemini-3.1-flash-image',
          providerId: isolated.id,
        )?.catalogId,
        'gemini-3.1-flash-image',
      );
      expect(
        ImageModelChoices(isolated, 'gemini-3.1-flash-image').qualities,
        isEmpty,
      );
      expect(
        ImageModelChoices(isolated, 'doubao-seedream-5.5').qualities,
        isEmpty,
      );
      expect(ImageModelChoices(isolated, 'gpt-image-2').qualities, [
        'auto',
        'low',
        'medium',
        'high',
      ]);

      registerModelGoCatalog(isolated, const {
        'unlisted-vision': ModelGoModel(
          'unlisted-vision',
          {'gemini_generate_content_managed'},
          {'image'},
        ),
      });
      expect(usesModelGoGeminiImage(isolated, 'unlisted-vision'), isTrue);
      expect(
        usesModelGoGeminiImage(isolated, 'gemini-3.1-flash-image'),
        isFalse,
      );

      final rotated = isolated.copyWith(apiKey: 'other-key');
      expect(usesModelGoGeminiImage(rotated, 'unlisted-vision'), isFalse);
      expect(usesModelGoGeminiImage(rotated, 'gemini-3.1-flash-image'), isTrue);
      expect(
        lookupProviderImageChannel(
          rotated,
          'gemini-3.1-flash-image',
        )?.catalogId,
        'gemini-3.1-flash-image',
      );
    },
  );

  test('catalog rows without a protocols list do not break discovery', () {
    final model = ModelGoModel.fromJson('incomplete', {
      'model_id': 'incomplete',
      'protocols': null,
    });
    expect(model.protocols, isEmpty);
    expect(model.supports(AiModelKind.chat), isFalse);
    expect(model.supports(AiModelKind.video), isFalse);
  });

  test(
    'video channels preserve Wan and Seedance protocol options without certified assets',
    () {
      final wan = lookupVideoChannelModel('modelgo', 'wan3.0-video')!;
      expect(wan.capabilities.framesRequireAdaptiveRatio, isTrue);
      expect(wan.requestDefaults.audio, isTrue);
      expect(wan.requestDefaults.promptExtend, isTrue);

      final seedance = lookupVideoChannelModel(
        'modelgo',
        'doubao-seedance-2.5',
      )!;
      expect(seedance.capabilities.framesRequireAdaptiveRatio, isTrue);
      expect(seedance.capabilities.supportsCertifiedAssets, isFalse);
      expect(seedance.protocolOptions.supportsOmniReferenceTaskType, isTrue);
    },
  );

  test(
    'video submission defaults to content generation and preserves old polling URLs',
    () async {
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      final cache = MediaCatalogCache(db.cacheRecordDao);
      final client = MockClient(
        (_) async => throw StateError('unexpected catalog request'),
      );
      addTearDown(client.close);
      const id = 'doubao-seedance-next';
      for (final model in [id, 'unlisted-video']) {
        final api = modelGoVideoClient(provider, model, client);
        expect(api.createPath, 'content_generation/tasks');
      }
      await modelGoModelIds(
        provider,
        [
          {
            'id': id,
            'protocols': [
              'openai_video',
              'modelgo_videos',
              'content_generation',
            ],
          },
          {
            'id': 'wan3.0-video',
            'protocols': ['dashscope_video_synthesis'],
          },
        ],
        AiModelKind.video,
        client,
        cache,
      );
      final api = modelGoVideoClient(provider, id, client);
      expect(api.createPath, 'content_generation/tasks');
      final wan = modelGoVideoClient(provider, 'wan3.0-video', client);
      expect(
        wan.createPath,
        'api/v1/services/aigc/video-generation/video-synthesis',
      );
      final recovered = modelGoVideoClient(
        provider,
        id,
        client,
        pollingUrl: '$base/videos/old',
      );
      expect(recovered.queryPath('old'), 'videos/old');
    },
  );

  for (final model in ['happywan', 'happywan-prime']) {
    test(
      '$model encodes reference, edit, and extend tasks on content generation',
      () {
        final client = MockClient(
          (_) async => throw StateError('unexpected POST'),
        );
        addTearDown(client.close);
        final api = modelGoVideoClient(provider, model, client);
        const source = VideoReference(
          role: VideoInputRole.reference_video,
          url: 'https://cdn.example/source.mp4',
          mimeType: 'video/mp4',
          fileSize: 1024,
          mediaInfo: VideoMediaInfo(
            width: 1280,
            height: 720,
            durationMs: 6000,
            frameRate: 24,
          ),
        );
        for (final (mode, taskType) in [
          (VideoMode.reference, 'reference'),
          (VideoMode.video_edit, 'edit'),
          (VideoMode.video_extend, 'extend'),
        ]) {
          final body = api.encodeSubmission(
            VideoRequest(
              modelId: model,
              prompt: 'Continue the shot',
              mode: mode,
              resolution: '720P',
              ratio: mode == VideoMode.video_extend ? 'adaptive' : '16:9',
              durationSeconds: 8,
              audio: true,
            ),
            const [source],
          );
          expect(body['model'], model);
          expect(body['reference_task_type'], taskType);
          expect(body, isNot(contains('omni_reference_task_type')));
          expect(body['duration'], mode == VideoMode.video_edit ? -1 : 8);
          expect(body['ratio'], mode.usesSourceVideo ? 'adaptive' : '16:9');
          expect(body['content'][1]['role'], 'reference_video');
        }
      },
    );
  }

  test(
    'one fetch restores every ModelGo category and replaces the entire catalog',
    () async {
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      final cache = MediaCatalogCache(db.cacheRecordDao);
      final client = MockClient(
        (_) async => throw StateError('unexpected discovery'),
      );
      addTearDown(client.close);
      const models = [
        {
          'id': 'writer',
          'protocols': ['openai_responses'],
          'output_modalities': ['text'],
        },
        {
          'id': 'artist',
          'protocols': ['gemini_generate_content_managed'],
          'output_modalities': ['image', 'text'],
        },
        {
          'id': 'movie',
          'protocols': ['dashscope_video_synthesis'],
          'output_modalities': ['video'],
        },
        {
          'id': 'voice',
          'protocols': ['openai_speech', 'minimax_t2a'],
          'output_modalities': ['audio'],
        },
      ];
      expect(
        await modelGoModelIds(
          provider,
          models,
          AiModelKind.audio,
          client,
          cache,
        ),
        ['voice'],
      );
      final stored = await db.select(db.cacheRecords).getSingle();
      final payload = jsonDecode(stored.value) as Map;
      expect(payload['models'], models);
      expect(stored.value, isNot(contains('test-key')));
      void verify() {
        expect(
          provider.gatewayChatProtocol('writer'),
          GatewayChatProtocol.responses,
        );
        expect(usesModelGoGeminiImage(provider, 'artist'), true);
        expect(
          modelGoVideoProtocol(provider, 'movie'),
          ModelGoVideoProtocol.dashscope_video_synthesis,
        );
        expect(
          modelGoCatalog(provider)!['voice']!.supports(AiModelKind.audio),
          true,
        );
      }

      verify();
      clearModelGoCatalog(provider.id);
      final rotated = provider.copyWith(apiKey: 'new-key');
      await restoreModelGoCatalogs([rotated], cache);
      expect(modelGoCatalog(rotated), isNull);
      await restoreModelGoCatalogs([provider], cache);
      verify();
      expect(modelGoCatalog(rotated), isNull);
      expect(modelGoCatalog(provider.copyWith(id: 'other')), isNull);
      await modelGoModelIds(
        provider,
        [models.first],
        AiModelKind.chat,
        client,
        cache,
      );
      expect(modelGoCatalog(provider)!.keys, ['writer']);
      expect(usesModelGoGeminiImage(provider, 'artist'), false);
      expect(
        modelGoVideoProtocol(provider, 'movie'),
        ModelGoVideoProtocol.content_generation,
      );
      clearModelGoCatalog(provider.id);
      await restoreModelGoCatalogs([provider], cache);
      expect(modelGoCatalog(provider)!.keys, ['writer']);
      expect((await db.select(db.cacheRecords).get()).length, 1);
    },
  );

  test('adding another chat-only instance leaves images unselected', () {
    final custom = provider.copyWith(id: 'second', models: ['deepseek-flash']);
    final settings = const AiSettings().addCustomConfig(custom);
    expect(settings.findConfigById('second')!.imageModels, isEmpty);
  });

  test('unlisted IDs use protocol metadata, not name patterns', () async {
    await http.runWithClient(
      () async {
        expect(await fetchProviderModels(provider), ['video-chat']);
        expect(await fetchProviderModels(provider, kind: AiModelKind.image), [
          'one',
        ]);
        expect(await fetchProviderModels(provider, kind: AiModelKind.video), [
          'two',
        ]);
        expect(await fetchProviderModels(provider, kind: AiModelKind.audio), [
          'three',
        ]);
      },
      () => MockClient((request) async {
        expect(request.url.toString(), '$base/models');
        expect(request.headers['Authorization'], 'Bearer test-key');
        return http.Response(
          jsonEncode({
            'data': [
              {
                'id': 'video-chat',
                'protocols': ['openai_chat_completions'],
              },
              {
                'id': 'one',
                'protocols': ['openai_images'],
              },
              {
                'id': 'two',
                'protocols': ['openai_video'],
              },
              {
                'id': 'two',
                'protocols': ['content_generation'],
              },
              {
                'id': 'three',
                'protocols': ['openai_speech'],
              },
              {
                'id': 'four',
                'protocols': ['openai_embeddings'],
              },
            ],
          }),
          200,
        );
      }),
    );
  });

  test(
    'ID-only responses join the paginated public catalog without credentials',
    () async {
      final requests = <Uri>[];
      final models = await http.runWithClient(
        () => fetchProviderModels(provider, kind: AiModelKind.video),
        () => MockClient((request) async {
          requests.add(request.url);
          if (request.url.host == 'api.modelgo.ai') {
            expect(request.headers['Authorization'], 'Bearer test-key');
            return http.Response(
              jsonEncode({
                'data': [
                  for (final id in [
                    'happywan',
                    'wan3.0-video',
                    'magi-2',
                    'other',
                    'new',
                  ])
                    {'id': id},
                ],
              }),
              200,
            );
          }
          expect(request.url.host, 'modelgo-web-api.modelgo.ai');
          expect(request.url.path, '/api/v1/catalog/models');
          expect(request.headers['Authorization'], isNull);
          final first = request.url.queryParameters['cursor'] == null;
          return http.Response(
            jsonEncode({
              'code': 0,
              'data': {
                'items': first
                    ? [
                        {
                          'model_id': 'happywan',
                          'protocols': ['openai_video', 'content_generation'],
                        },
                        {
                          'model_id': 'other',
                          'protocols': ['openai_chat_completions'],
                        },
                        {
                          'model_id': 'not-authorized',
                          'protocols': ['openai_video'],
                        },
                      ]
                    : [
                        {
                          'model_id': 'magi-2',
                          'protocols': ['content_generation'],
                        },
                        {
                          'model_id': 'wan3.0-video',
                          'protocols': ['dashscope_video_synthesis'],
                        },
                        {
                          'model_id': 'new',
                          'protocols': ['modelgo_videos'],
                        },
                      ],
                'has_more': first,
                if (first) 'next_cursor': 'second/page+',
              },
            }),
            200,
          );
        }),
      );
      expect(requests, hasLength(3));
      expect(requests.last.queryParameters['cursor'], 'second/page+');
      expect(models, ['happywan', 'magi-2', 'new', 'wan3.0-video']);
    },
  );

  test(
    'ModelGo respects declared protocols across discovery and restart',
    () async {
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      final cache = MediaCatalogCache(db.cacheRecordDao);
      final config = provider.copyWith(id: 'discovered');
      const gpt = 'gpt-6.3-astra';
      const claude = 'claude-opus-5.5';
      const all = [
        'openai_chat_completions',
        'anthropic_messages',
        'openai_responses',
      ];
      final models = await http.runWithClient(
        () => fetchProviderModels(config, cache: cache),
        () => MockClient(
          (request) async => http.Response(
            jsonEncode({
              'data': [
                {
                  'id': gpt,
                  'protocols': ['openai_chat_completions'],
                },
                {'id': claude, 'protocols': all},
                {'id': 'vendor/GPT-future', 'protocols': all},
                {
                  'id': 'alias-a',
                  'protocols': ['anthropic_messages'],
                },
                {
                  'id': 'alias-b',
                  'protocols': ['openai_responses'],
                },
                {'id': 'gemini-4-neon', 'protocols': all},
                {
                  'id': 'gemini-native',
                  'protocols': ['gemini_generate_content_managed'],
                  'output_modalities': ['text'],
                },
                {
                  'id': 'gemini-image',
                  'protocols': ['gemini_generate_content_managed'],
                  'output_modalities': ['text', 'image'],
                },
                {
                  'id': 'not-chat',
                  'protocols': ['openai_images'],
                },
              ],
            }),
            200,
          ),
        ),
      );
      expect(
        models,
        unorderedEquals([
          gpt,
          claude,
          'vendor/GPT-future',
          'alias-a',
          'alias-b',
          'gemini-4-neon',
          'gemini-native',
        ]),
      );
      expect(config.gatewayChatProtocol(gpt), GatewayChatProtocol.openai);
      expect(supportsNativeAudioInput(config, gpt), isFalse);
      expect(config.gatewayChatProtocol(claude), GatewayChatProtocol.anthropic);
      expect(
        config.gatewayChatProtocol('vendor/GPT-future'),
        GatewayChatProtocol.responses,
      );
      expect(
        config.gatewayChatProtocol('alias-a'),
        GatewayChatProtocol.anthropic,
      );
      expect(
        config.gatewayChatProtocol('alias-b'),
        GatewayChatProtocol.responses,
      );
      expect(
        config.gatewayChatProtocol('gemini-4-neon'),
        GatewayChatProtocol.openai,
      );
      expect(
        config.gatewayChatProtocol('gemini-native'),
        GatewayChatProtocol.gemini,
      );
      expect(provider.gatewayChatProtocol(gpt), GatewayChatProtocol.responses);
      expect(supportsNativeAudioInput(provider, gpt), isTrue);

      final rotated = config.copyWith(apiKey: 'other-key');
      expect(
        rotated.gatewayChatProtocol('alias-b'),
        GatewayChatProtocol.openai,
      );
      registerModelGoCatalog(rotated, const {});
      expect(config.gatewayChatProtocol('alias-b'), GatewayChatProtocol.openai);
      await restoreModelGoCatalogs([config], cache);
      expect(
        config.gatewayChatProtocol('alias-b'),
        GatewayChatProtocol.responses,
      );
      expect(config.gatewayChatProtocol(gpt), GatewayChatProtocol.openai);
    },
  );

  for (final (model, path) in [
    ('claude-opus-5.5', '/messages'),
    ('gpt-6.3-astra', '/responses'),
  ]) {
    test(
      'ModelGo $model uses its native API without a discovery request',
      () async {
        final initializer = AiProviderInitializer(
          config: provider,
          chatModel: model,
          cacheKeyUserId: 'test-user',
          traceHeadersProvider: () => {'x-session-id': 'test-session'},
          httpClient: MockClient((request) async {
            expect(request.url.toString(), '$base$path');
            expect(request.method, 'POST');
            expect(request.headers['x-session-id'], 'test-session');
            final body = jsonDecode(request.body);
            expect(body['model'], model);
            if (path == '/messages') {
              expect(request.headers['x-api-key'], 'test-key');
              expect(body['metadata']['user_id'], 'test-user');
              expect(body['messages'], isNotEmpty);
              return http.Response(
                jsonEncode({
                  'id': 'msg_1',
                  'type': 'message',
                  'role': 'assistant',
                  'model': model,
                  'content': [
                    {'type': 'text', 'text': 'ok'},
                  ],
                  'stop_reason': 'end_turn',
                  'usage': {'input_tokens': 1, 'output_tokens': 1},
                }),
                200,
                headers: {'content-type': 'application/json'},
              );
            }
            expect(request.headers['Authorization'], 'Bearer test-key');
            expect(body['input'], isNotEmpty);
            return http.Response(
              jsonEncode({
                'id': 'resp_1',
                'object': 'response',
                'created_at': 1,
                'model': model,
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
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        );
        addTearDown(initializer.dispose);
        final client = await initializer.initialize();
        final response = await client.chat(
          messages: [AgentMessage.user(id: 'u', content: 'hello')],
        );
        expect(response.text, 'ok');
      },
    );
  }

  test(
    'Claude streams tool calls over Messages with the original model ID',
    () async {
      const model = 'claude-sonnet-5.5';
      final initializer = AiProviderInitializer(
        config: provider,
        chatModel: model,
      );
      addTearDown(initializer.dispose);
      final events = await http.runWithClient(
        () async => (await initializer.initialize())
            .chatStream(
              messages: [AgentMessage.user(id: 'u', content: 'hello')],
              tools: const [
                ToolDef(
                  name: 'lookup',
                  description: 'Lookup',
                  inputSchema: {'type': 'object'},
                ),
              ],
            )
            .toList(),
        () => MockClient((request) async {
          expect(request.url.toString(), '$base/messages');
          expect(request.headers['x-api-key'], 'test-key');
          final body = jsonDecode(request.body);
          expect(body['model'], model);
          expect(body['stream'], true);
          expect(body['tools'][0]['name'], 'lookup');
          final chunks = [
            {
              'type': 'message_start',
              'message': {
                'id': 'msg_1',
                'type': 'message',
                'role': 'assistant',
                'model': model,
                'content': [],
                'usage': {'input_tokens': 1, 'output_tokens': 0},
              },
            },
            {
              'type': 'content_block_start',
              'index': 0,
              'content_block': {
                'type': 'tool_use',
                'id': 'tool_1',
                'name': 'lookup',
                'input': {},
              },
            },
            {
              'type': 'content_block_delta',
              'index': 0,
              'delta': {'type': 'input_json_delta', 'partial_json': '{"id":1}'},
            },
            {'type': 'content_block_stop', 'index': 0},
            {
              'type': 'message_delta',
              'delta': {'stop_reason': 'tool_use'},
              'usage': {'output_tokens': 8},
            },
            {'type': 'message_stop'},
          ];
          return http.Response(
            chunks
                .map(
                  (chunk) =>
                      'event: ${chunk['type']}\ndata: ${jsonEncode(chunk)}\n\n',
                )
                .join(),
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }),
      );
      final call = events.whereType<ToolCallDelta>().last;
      expect(call.isPartial, isFalse);
      expect(call.toolName, 'lookup');
      expect(call.arguments, {'id': 1});
      expect(
        events.whereType<StreamComplete>().single.finishReason,
        StreamFinishReason.toolCalls,
      );
    },
  );

  test('chat streams tool calls through Chat Completions', () async {
    const model = 'deepseek-flash';
    final initializer = AiProviderInitializer(
      config: provider,
      chatModel: model,
    );
    addTearDown(initializer.dispose);
    await http.runWithClient(
      () async {
        final client = await initializer.initialize();
        final events = await client
            .chatStream(
              messages: [AgentMessage.user(id: 'u', content: 'hello')],
              tools: const [
                ToolDef(
                  name: 'lookup',
                  description: 'Lookup',
                  inputSchema: {'type': 'object'},
                ),
              ],
            )
            .toList();
        final call = events.whereType<ToolCallDelta>().last;
        expect(call.isPartial, isFalse);
        expect(call.toolName, 'lookup');
        expect(call.arguments, {'id': 1});
      },
      () => MockClient((request) async {
        expect(request.url.toString(), '$base/chat/completions');
        expect(request.headers['Authorization'], 'Bearer test-key');
        final body = jsonDecode(request.body);
        expect(body['model'], model);
        expect(body['stream'], true);
        expect(body['tools'][0]['function']['name'], 'lookup');
        final chunk = jsonEncode({
          'choices': [
            {
              'index': 0,
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'type': 'function',
                    'id': 'c1',
                    'function': {'name': 'lookup', 'arguments': '{"id":1}'},
                  },
                ],
              },
              'finish_reason': 'tool_calls',
            },
          ],
        });
        return http.Response(
          'data: $chunk\n\ndata: [DONE]\n\n',
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }),
    );
  });

  for (final (protocol, submit, poll) in [
    (
      'content_generation',
      '/v1/content_generation/tasks',
      '/v1/content_generation/tasks/task-1',
    ),
    ('openai_video', '/v1/video/generations', '/v1/videos/task-1'),
    ('modelgo_videos', '/v1/modelgo/videos', '/v1/videos/task-1'),
    (
      'dashscope_video_synthesis',
      '/api/v1/services/aigc/video-generation/video-synthesis',
      '/api/v1/tasks/task-1',
    ),
  ]) {
    test('new video model uses $protocol and resumes without discovery', () async {
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      final cache = MediaCatalogCache(db.cacheRecordDao);
      const model = 'brand-new-id';
      expect(resolveVideoModel(provider, model), isNull);
      final ids = await http.runWithClient(
        () => fetchProviderModels(
          provider,
          kind: AiModelKind.video,
          cache: cache,
        ),
        () => MockClient(
          (request) async => http.Response(
            jsonEncode({
              'data': [
                {
                  'id': model,
                  'protocols': [protocol],
                },
              ],
            }),
            200,
          ),
        ),
      );
      expect(ids, [model]);
      final transport = MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer test-key');
        expect(request.url.origin, 'https://api.modelgo.ai');
        if (request.method == 'POST') {
          expect(request.url.path, submit);
          expect(jsonDecode(request.body)['model'], model);
          if (protocol == 'dashscope_video_synthesis') {
            expect(request.headers['X-DashScope-Async'], 'enable');
            return http.Response('{"output":{"task_id":"task-1"}}', 200);
          }
          return http.Response(
            protocol == 'openai_video'
                ? '{"task_id":"task-1"}'
                : '{"id":"task-1"}',
            200,
          );
        }
        expect(request.url.path, poll);
        return http.Response(switch (protocol) {
          'content_generation' =>
            '{"status":"succeeded","content":{"video_url":"https://cdn.example/clip.mp4"}}',
          'dashscope_video_synthesis' =>
            '{"output":{"task_status":"SUCCEEDED","video_url":"https://cdn.example/clip.mp4"}}',
          _ =>
            '{"status":"completed","metadata":{"url":"https://cdn.example/clip.mp4"}}',
        }, 200);
      });
      addTearDown(transport.close);
      final client = modelGoVideoClient(provider, model, transport);
      final task = await client.submitNative(
        VideoRequest(
          modelId: model,
          prompt: 'Bird',
          mode: VideoMode.text,
          resolution: protocol == 'dashscope_video_synthesis' ? '720P' : '720p',
          ratio: '16:9',
        ),
        [],
      );
      final recovered = modelGoVideoClient(
        provider,
        model,
        transport,
        pollingUrl: task.pollingUrl.toString(),
      );
      final result = await recovered.queryNative(task);
      expect(result.status, VideoRemoteStatus.succeeded);
      expect(result.videoUrl.toString(), 'https://cdn.example/clip.mp4');
    });
  }

  for (final (id, voice) in [
    ('speech-2.8-hd', 'female-shaonv'),
    ('tts-1', 'alloy'),
  ]) {
    test('$id uses its voice ID and returns binary MP3', () async {
      final container = ProviderContainer.test();
      const mp3 = [0x49, 0x44, 0x33, 0];
      final result = await http.runWithClient(
        () => container.read(productionAudioInvokeProvider)(
          provider,
          AudioRequest(
            providerId: provider.id,
            modelId: id,
            prompt: 'hello',
            originalPrompt: 'hello',
          ),
          [],
          Completer<void>().future,
        ),
        () => MockClient((request) async {
          expect(request.url.toString(), '$base/audio/speech');
          expect(request.headers['Authorization'], 'Bearer test-key');
          expect(jsonDecode(request.body), {
            'model': id,
            'input': 'hello',
            'voice': voice,
            'response_format': 'mp3',
          });
          return http.Response.bytes(
            mp3,
            200,
            headers: {'content-type': 'audio/mpeg'},
          );
        }),
      );
      expect(result.bytes, mp3);
    });
  }
}
