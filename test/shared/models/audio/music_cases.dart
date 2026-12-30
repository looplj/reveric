// 职责: 验证音乐型号选择、歌词快照、各渠道提交与异步回执。
// 关联文件:
//   lib/shared/models/audio/music.dart
//   lib/shared/providers/production_audio.dart
//   lib/shared/services/ai/audio/happyshrimp.dart
//   lib/shared/services/ai/audio/openrouter.dart
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/audio/exception.dart';
import 'package:reveric/shared/models/audio/request.dart';
import 'package:reveric/shared/providers/production_audio.dart';
import 'package:reveric/shared/services/ai/audio/happyshrimp.dart';

void main() {
  const lyrics = '[Verse]\n风吹过窗台\n[Chorus]\n清晨醒来';
  const prompt = 'Acoustic pop';
  const song = 'mureka/mureka-v9.6/text-to-song';
  const instrumental = 'mureka/mureka-v9.6/text-to-instrumental';
  const workspace = 'https://ws-test.cn-beijing.maas.aliyuncs.com';
  AiProvider provider(String type) => aiProviderBuiltinById('gemini')!.copyWith(
    type: type,
    apiKey: 'key',
    baseUrl: type == 'qwen'
        ? workspace
        : type == 'minimax'
        ? 'https://example.test'
        : 'https://generativelanguage.googleapis.com/v1beta',
  );
  AudioRequest request(String id, [String? words]) => AudioRequest(
    providerId: 'test',
    modelId: id,
    prompt: prompt,
    originalPrompt: prompt,
    parameters: AudioRequestDefaults(lyrics: words),
  );

  test(
    'lyrics survive a task snapshot and cannot leak into speech or instrumental models',
    () {
      final resolved = resolveAudioRequest('atlascloud', request(song, lyrics));
      expect(
        AudioRequest.fromJson(resolved.toJson()).parameters.lyrics,
        lyrics,
      );
      for (final (type, input) in [
        ('atlascloud', request(instrumental, lyrics)),
        ('atlascloud', request(song)),
        ('minimax', request('music-3.0', 'a' * 3501)),
        ('minimax', request('speech-2.8-hd', lyrics)),
        (
          'atlascloud',
          request(instrumental, null).withDefaults(
            const AudioRequestDefaults(responseFormat: ConfigValue('wav')),
          ),
        ),
      ]) {
        expect(
          () => resolveAudioRequest(type, input),
          throwsA(isA<AudioException>()),
        );
      }
    },
  );

  test(
    'MiniMax sends lyrics in both channels and keeps legacy drafts instrumental',
    () {
      for (final type in ['minimax', 'atlascloud']) {
        for (final version in ['music-2.6', 'music-3.0']) {
          final model = type == 'minimax' ? version : 'minimax/$version';
          final client = productionAudioClient(
            MockClient((_) async => fail('unexpected network')),
            provider(type),
            model,
          );
          for (final words in [null, lyrics]) {
            final body = client.encode(
              resolveAudioRequest(type, request(model, words)),
            );
            expect(body['is_instrumental'], words == null);
            expect(body.containsKey('lyrics'), words != null);
            expect(body['lyrics'], words);
          }
        }
      }
    },
  );

  test(
    'Lyria rejects blocked and incomplete results without saving a partial MP3',
    () async {
      for (final (type, id, mime, body, error) in [
        (
          'gemini',
          'lyria-4',
          'application/json',
          '{"promptFeedback":{"blockReason":"SAFETY"}}',
          'rejected',
        ),
        (
          'openrouter',
          'google/lyria-4',
          'text/event-stream',
          'data: {"choices":[{"delta":{"audio":{"data":"SUQzAQ=="}}}]}\n\n',
          'audio_submission_unknown',
        ),
        (
          'openrouter',
          'google/lyria-4',
          'text/event-stream',
          'data: {"error":{"message":"blocked"}}\n\ndata: [DONE]\n\n',
          'rejected',
        ),
      ]) {
        final client = productionAudioClient(
          MockClient(
            (_) async =>
                http.Response(body, 200, headers: {'content-type': mime}),
          ),
          provider(type),
          id,
        );
        await expectLater(
          client.generate(request(id)),
          throwsA(isA<AudioException>().having((e) => e.code, 'code', error)),
        );
      }
    },
  );

  for (final id in [instrumental, song]) {
    test('AtlasCloud $id sends only Mureka parameters', () async {
      final words = id == song ? lyrics : null;
      final client = productionAudioClient(
        MockClient((r) async {
          expect(r.url.path, '/api/v1/model/generateAudio');
          expect(jsonDecode(r.body), {
            'model': id,
            'prompt': prompt,
            'lyrics': ?words,
          });
          return http.Response(
            '{"data":{"id":"m1","status":"processing"}}',
            200,
          );
        }),
        provider('atlascloud'),
        id,
      );
      expect((await client.generate(request(id, words))).providerTaskId, 'm1');
    });
  }

  for (final words in [null, lyrics]) {
    test(
      'HappyShrimp ${words == null ? "instrumental" : "song"} submits once and polls synchronously',
      () async {
        const id = 'happyshrimp-2.0';
        var posts = 0;
        final transport = MockClient((r) async {
          expect(r.headers['Authorization'], 'Bearer key');
          if (r.method == 'POST') {
            posts++;
            expect(
              r.url.toString(),
              '$workspace/api/v1/services/aigc/music-generation/music-synthesis',
            );
            expect(r.headers['X-DashScope-Async'], 'enable');
            final body = jsonDecode(r.body);
            expect(body['model'], id);
            expect(body['input']['lyrics'], words);
            expect(
              body['input']['prompt'],
              words == null ? contains('no vocals') : equals(prompt),
            );
            return http.Response(
              '{"output":{"task_id":"job","task_status":"PENDING"}}',
              200,
            );
          }
          expect(r.url.toString(), '$workspace/api/v1/tasks/job');
          expect(r.headers.containsKey('X-DashScope-Async'), isFalse);
          return http.Response(
            '{"output":{"task_id":"job","task_status":"SUCCEEDED","audio_url":"https://cdn.test/a.mp3","raw_audio_url":"https://cdn.test/a.wav"}}',
            200,
          );
        });
        final client =
            productionAudioClient(transport, provider('qwen'), id)
                as HappyShrimpClient;
        final ticket = await client.generate(request(id, words));
        expect(ticket.isPending, true);
        expect(
          (await client.query(ticket.providerTaskId!)).url!.path,
          '/a.mp3',
        );
        expect(posts, 1);
        expect(
          () => client.decodeResult({
            'output': {'task_status': 'FAILED', 'message': 'invalid'},
          }),
          throwsA(
            isA<AudioException>().having((e) => e.code, 'code', 'rejected'),
          ),
        );
        expect(
          () => HappyShrimpClient(
            transport,
            'key',
            baseUrl: 'https://dashscope.aliyuncs.com',
          ),
          throwsA(isA<AudioException>()),
        );
      },
    );
    test(
      'Google Lyria 4 ${words == null ? "instrumental" : "song"} uses generateContent and reads MP3 alongside text',
      () async {
        const id = 'lyria-4';
        final client = productionAudioClient(
          MockClient((r) async {
            expect(r.url.path, '/v1beta/models/lyria-4:generateContent');
            expect(r.headers['x-goog-api-key'], 'key');
            final body = jsonDecode(r.body);
            expect(
              body['contents'][0]['parts'][0]['text'],
              contains(words ?? 'no vocals'),
            );
            expect(body.containsKey('generationConfig'), false);
            return http.Response(
              '{"candidates":[{"content":{"parts":[{"text":"summary"},{"inlineData":{"mimeType":"audio/mpeg","data":"SUQzAQ=="}}]}}]}',
              200,
            );
          }),
          provider('gemini'),
          id,
        );
        final result = await client.generate(request(id, words));
        expect(result.bytes, [73, 68, 51, 1]);
        expect(result.mimeType, 'audio/mpeg');
      },
    );
    test(
      'OpenRouter Lyria 4 ${words == null ? "instrumental" : "song"} decodes padded SSE chunks independently',
      () async {
        const id = 'google/lyria-4';
        final client = productionAudioClient(
          MockClient((r) async {
            expect(r.url.path, '/api/v1/chat/completions');
            final body = jsonDecode(r.body);
            expect(body['stream'], true);
            expect(body['model'], id);
            expect(body['modalities'], contains('audio'));
            expect(
              body['messages'][0]['content'],
              contains(words ?? 'no vocals'),
            );
            return http.Response(
              ': comment\n\ndata: {"choices":[{"delta":{"audio":{"data":"SUQ="}}}]}\n\n'
              'data: {"choices":[{"delta":{"audio":{"data":"MwE="}}}]}\n\n'
              'data: [DONE]\n\n',
              200,
              headers: {'content-type': 'text/event-stream; charset=utf-8'},
            );
          }),
          provider('openrouter'),
          id,
        );
        expect((await client.generate(request(id, words))).bytes, [
          73,
          68,
          51,
          1,
        ]);
      },
    );
  }
}
