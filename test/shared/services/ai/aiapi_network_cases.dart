// 职责: 验证 AI API 固定地址、对话请求、推理参数和对话模型列表。
// 关联文件:
//   lib/shared/models/ai_provider.dart
//   lib/shared/models/provider_brand.dart
//   lib/shared/services/ai/provider_initializer.dart
//   lib/shared/widgets/settings/provider_config_panel.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/agent/agent_config.dart';
import 'package:reveric/shared/agent/message.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/provider_brand.dart';
import 'package:reveric/shared/services/ai/provider_initializer.dart';
import 'package:reveric/shared/widgets/settings/provider_config_panel.dart';
import 'package:reveric/shared/widgets/settings/provider_type_picker.dart';

AiProvider _provider({List<String> models = const []}) =>
    aiProviderBuiltinById('openai')!.copyWith(
      id: 'aiapi-network-test',
      builtin: false,
      type: 'aiapi_network',
      apiKey: 'key',
      baseUrl: 'https://ignored.invalid',
      enabled: true,
      models: models,
    );

http.Response _json(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
);

void main() {
  test('is a chat-only channel with a fixed address', () {
    final restored = AiProvider.fromJson(_provider().toJson());
    expect(restored.typeEnum, AiProviderType.aiapi_network);
    expect(restored.effectiveBaseUrl, 'https://api.aiapi.network/v1');
    expect(providerTypePickerKinds('aiapi_network'), [AiModelKind.chat]);
    expect(File(providerLogoAsset('aiapi_network')!).existsSync(), isTrue);
  });

  // DeepSeek 直连时用私有 thinking 字段，经 AI API 时只能用 reasoning_effort。
  for (final (effort, wire) in [
    ('high', 'high'),
    ('max', 'max'),
    ('none', null),
  ]) {
    test('chat sends $effort as reasoning_effort $wire', () async {
      late http.Request sent;
      final initializer = AiProviderInitializer(
        config: _provider(models: ['deepseek-v4.1-flash']),
        chatModel: 'deepseek-v4.1-flash',
        httpClient: MockClient((request) async {
          sent = request;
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
        messages: [AgentMessage.user(id: 'u', content: 'hi')],
        options: AgentConfig(reasoningEffort: effort),
      );
      expect(
        sent.url.toString(),
        'https://api.aiapi.network/v1/chat/completions',
      );
      expect(sent.headers['Authorization'], 'Bearer key');
      final body = jsonDecode(sent.body) as Map;
      expect(body['model'], 'deepseek-v4.1-flash');
      expect(body['reasoning_effort'], wire);
      expect(body.containsKey('reasoning'), isFalse);
      expect(body.containsKey('thinking'), isFalse);
    });
  }

  test('model list keeps text models only', () async {
    late http.Request sent;
    await http.runWithClient(
      () async {
        expect(await fetchProviderModels(_provider()), [
          'deepseek-v4.1-flash',
          'gpt-6.1-terra',
        ]);
      },
      () => MockClient((request) async {
        sent = request;
        return _json({
          'data': [
            {'id': 'gpt-6.1-terra', 'type': 'text'},
            {'id': 'example-image', 'type': 'image'},
            {'id': 'deepseek-v4.1-flash', 'type': 'text'},
          ],
        });
      }),
    );
    expect(sent.url.toString(), 'https://api.aiapi.network/v1/models');
  });
}
