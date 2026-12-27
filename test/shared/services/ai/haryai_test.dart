// 职责: 验证 HaryAI 固定地址、按模型家族选择的对话接口和对话模型列表。
// 关联文件:
//   lib/shared/models/ai_provider.dart
//   lib/shared/models/provider_brand.dart
//   lib/shared/services/ai/gateway_chat.dart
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
      id: 'haryai-test',
      builtin: false,
      type: 'haryai',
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

Future<http.Request> _chat(String model, Object reply) async {
  late http.Request sent;
  final initializer = AiProviderInitializer(
    config: _provider(models: [model]),
    chatModel: model,
    httpClient: MockClient((request) async {
      sent = request;
      return _json(reply);
    }),
  );
  addTearDown(initializer.dispose);
  final client = await initializer.initialize();
  final response = await client.chat(
    messages: [AgentMessage.user(id: 'u', content: 'hi')],
    options: const AgentConfig(reasoningEffort: 'high'),
  );
  expect(response.text, 'ok');
  return sent;
}

void main() {
  test('is a chat-only channel with a fixed address', () {
    final restored = AiProvider.fromJson(_provider().toJson());
    expect(restored.typeEnum, AiProviderType.haryai);
    expect(restored.effectiveBaseUrl, 'https://api.haryai.com/v1');
    expect(providerTypePickerKinds('haryai'), [AiModelKind.chat]);
    expect(File(providerLogoAsset('haryai')!).existsSync(), isTrue);
  });

  test('DeepSeek uses chat completions', () async {
    final sent = await _chat('deepseek-flash', {
      'choices': [
        {
          'index': 0,
          'message': {'role': 'assistant', 'content': 'ok'},
          'finish_reason': 'stop',
        },
      ],
    });
    expect(sent.url.toString(), 'https://api.haryai.com/v1/chat/completions');
    expect(sent.headers['Authorization'], 'Bearer key');
    expect((jsonDecode(sent.body) as Map)['model'], 'deepseek-flash');
  });

  test('Claude uses the Anthropic endpoint', () async {
    final sent = await _chat('claude-opus-5-6', {
      'id': 'm',
      'type': 'message',
      'role': 'assistant',
      'model': 'claude-opus-5-6',
      'content': [
        {'type': 'text', 'text': 'ok'},
      ],
      'stop_reason': 'end_turn',
      'usage': {'input_tokens': 1, 'output_tokens': 1},
    });
    expect(sent.url.toString(), 'https://api.haryai.com/v1/messages');
    expect(sent.headers['x-api-key'], 'key');
    expect((jsonDecode(sent.body) as Map)['model'], 'claude-opus-5-6');
  });

  test('GPT uses the Responses endpoint', () async {
    final sent = await _chat('gpt-6.2-sol', {
      'id': 'r',
      'object': 'response',
      'status': 'completed',
      'output': [
        {
          'type': 'message',
          'id': 'msg_1',
          'status': 'completed',
          'role': 'assistant',
          'content': [
            {'type': 'output_text', 'text': 'ok', 'annotations': <Object>[]},
          ],
        },
      ],
      'usage': {'input_tokens': 1, 'output_tokens': 1, 'total_tokens': 2},
    });
    expect(sent.url.toString(), 'https://api.haryai.com/v1/responses');
    expect(sent.headers['Authorization'], 'Bearer key');
    expect((jsonDecode(sent.body) as Map)['model'], 'gpt-6.2-sol');
  });

  test('model list keeps chat models only', () async {
    late http.Request sent;
    await http.runWithClient(
      () async {
        expect(await fetchProviderModels(_provider()), [
          'claude-opus-5-6',
          'deepseek-flash',
        ]);
      },
      () => MockClient((request) async {
        sent = request;
        return _json({
          'data': [
            {'id': 'deepseek-flash', 'model_type': 'text'},
            {'id': 'claude-opus-5-6', 'model_type': 'text'},
            {'id': 'gemini-nano-banana-3', 'model_type': 'image'},
            {'id': 'happywan', 'model_type': 'video'},
            {'id': 'doubao-seed-audio-1-5-261128', 'model_type': 'audio'},
            {'id': 'retired-alias'},
          ],
        });
      }),
    );
    expect(sent.url.toString(), 'https://api.haryai.com/v1/models');
    expect(sent.headers['Authorization'], 'Bearer key');
  });
}
