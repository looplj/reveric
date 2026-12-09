// 职责: 验证小米 MiMo 在制片入口的三种语音请求、音频结果和参考素材校验。
// 关联文件:
//   lib/shared/providers/production_audio.dart
//   lib/shared/services/ai/audio/mimo.dart
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/audio/exception.dart';
import 'package:reveric/shared/models/audio/request.dart';
import 'package:reveric/shared/models/audio/speech.dart';
import 'package:reveric/shared/providers/production_audio.dart';

const _reference = AudioReference(
  assetId: 'sample',
  kind: 'audio',
  mimeType: 'audio/x-wav',
  bytes: 44,
);

AudioRequest _request(
  String model, {
  List<AudioReference> references = const [],
}) => AudioRequest(
  providerId: 'mimo-provider',
  modelId: model,
  prompt: '你好。',
  originalPrompt: '你好。',
  parameters: const AudioRequestDefaults(instructions: ConfigValue('语气平静')),
  references: references,
);

void main() {
  final provider = aiProviderBuiltinById(
    'openai',
  )!.copyWith(id: 'mimo-provider', type: 'mimo', apiKey: 'test-key');
  final wav = Uint8List(44)
    ..setRange(0, 4, ascii.encode('RIFF'))
    ..setRange(8, 12, ascii.encode('WAVE'));
  final encoded = base64Encode(wav);

  for (final (baseUrl, apiKey, model, voice) in [
    (mimoDefaultBaseUrl, 'sk-test-key', mimoSpeechModel, 'mimo_default'),
    (mimoDefaultBaseUrl, 'sk-test-key', mimoVoiceDesignModel, null),
    (
      mimoDefaultBaseUrl,
      'sk-test-key',
      mimoVoiceCloneModel,
      'data:audio/wav;base64,$encoded',
    ),
    for (final baseUrl in mimoTokenPlanBaseUrls)
      (
        baseUrl,
        'tp-test-key',
        mimoVoiceCloneModel,
        'data:audio/wav;base64,$encoded',
      ),
  ]) {
    test('$model submits speech to $baseUrl and returns WAV bytes', () async {
      final container = ProviderContainer.test();
      final invoke = container.read(productionAudioInvokeProvider);
      final clone = model == mimoVoiceCloneModel;
      final result = await http.runWithClient(
        () => invoke(
          provider.copyWith(baseUrl: baseUrl, apiKey: apiKey),
          _request(model, references: [if (clone) _reference]),
          [if (clone) wav],
          Completer<void>().future,
        ),
        () => MockClient((request) async {
          expect(request.method, 'POST');
          expect(request.url.toString(), '$baseUrl/chat/completions');
          expect(request.headers['authorization'], 'Bearer $apiKey');
          expect(jsonDecode(request.body), {
            'model': model,
            'messages': [
              {'role': 'user', 'content': '语气平静'},
              {'role': 'assistant', 'content': '你好。'},
            ],
            'audio': {'format': 'wav', 'voice': ?voice},
            'stream': false,
          });
          return http.Response(
            '{"choices":[{"finish_reason":"stop","message":{"audio":{"data":"$encoded"}}}]}',
            200,
          );
        }),
      );
      expect(result.bytes, wav);
      expect(result.isPending, isFalse);
    });
  }

  test(
    'MiMo voice cloning rejects a missing sample before submission',
    () async {
      final container = ProviderContainer.test();
      final invoke = container.read(productionAudioInvokeProvider);
      await http.runWithClient(
        () => expectLater(
          invoke(
            provider,
            _request(mimoVoiceCloneModel),
            [],
            Completer<void>().future,
          ),
          throwsA(
            isA<AudioException>().having(
              (e) => e.code,
              'code',
              'invalid_reference',
            ),
          ),
        ),
        () => MockClient((_) async => fail('No request should be sent')),
      );
    },
  );
}
