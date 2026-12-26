// 职责: 验证 OpenRouter 图片、音频和视频协议及视频下载凭据边界。
// 关联文件:
//   lib/shared/services/ai/image.dart
//   lib/shared/services/ai/audio/openrouter.dart
//   lib/shared/services/ai/video/openrouter.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/audio/channels.dart';
import 'package:reveric/shared/models/openrouter_media.dart';
import 'package:reveric/shared/models/provider_model.dart';
import 'package:reveric/shared/models/production/image_request.dart';
import 'package:reveric/shared/models/audio/request.dart';
import 'package:reveric/shared/models/audio/exception.dart';
import 'package:reveric/shared/models/video/capabilities.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/models/video/task_result.dart';
import 'package:reveric/shared/services/ai/audio/openrouter.dart';
import 'package:reveric/shared/services/ai/image.dart';
import 'package:reveric/shared/services/ai/media_catalog_cache.dart';
import 'package:reveric/shared/services/ai/video/openrouter.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import 'package:reveric/shared/widgets/settings/provider_config_panel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final provider = aiProviderBuiltinById('openai')!.copyWith(
    type: 'openrouter',
    apiKey: 'key',
    baseUrl: 'https://ignored.invalid',
  );
  test(
    'refresh replaces one instance and kind, including removed specs',
    () async {
      final database = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(database.close);
      addTearDown(openRouterAudio.clear);
      addTearDown(openRouterVideos.clear);
      final cache = MediaCatalogCache(database.cacheRecordDao);
      final other = provider.copyWith(id: 'other-openrouter');
      const removed = 'vendor/removed';
      const shared = 'vendor/shared';
      Map<String, dynamic> speech(String id, String format) => {
        'id': id,
        'supported_parameters': {
          'response_format': {
            'values': [format],
          },
        },
      };
      await cacheOpenRouterMediaModels(provider, AiModelKind.audio, [
        speech(removed, 'mp3'),
        speech(shared, 'mp3'),
      ], cache);
      await cacheOpenRouterMediaModels(other, AiModelKind.audio, [
        speech(shared, 'pcm'),
      ], cache);
      await cacheOpenRouterMediaModels(provider, AiModelKind.video, [
        {
          'id': shared,
          'supported_resolutions': ['720p'],
          'supported_aspect_ratios': ['16:9'],
          'supported_durations': [5],
          'input_modalities': [
            {'type': 'text'},
          ],
        },
      ], cache);

      final refreshed = await http.runWithClient(
        () => fetchProviderModels(
          provider,
          kind: AiModelKind.audio,
          cache: cache,
        ),
        () => MockClient(
          (_) async => http.Response(
            jsonEncode({
              'data': [speech(shared, 'wav')],
            }),
            200,
          ),
        ),
      );
      expect(refreshed, [shared]);

      void assertCatalogs() {
        for (final id in [removed, shared]) {
          expect(
            lookupAudioChannelModel('openrouter', id, providerId: provider.id),
            isNull,
          );
          final resolved = resolveAudioRequest(
            'openrouter',
            AudioRequest(
              providerId: provider.id,
              modelId: id,
              prompt: 'Hello',
              originalPrompt: 'Hello',
            ),
          );
          expect(resolved.modelId, id);
          expect(resolved.parameters.responseFormat, 'mp3');
        }
        expect(
          lookupAudioChannelModel(
            'openrouter',
            shared,
            providerId: other.id,
          )?.requestDefaults.responseFormat,
          'pcm',
        );
        expect(resolveVideoModel(provider, shared)?.durations, {5});
      }

      assertCatalogs();
      openRouterAudio.clear();
      openRouterVideos.clear();
      await restoreOpenRouterMediaModels([provider, other], cache);
      assertCatalogs();
    },
  );

  test(
    'video cache preserves frame roles omitted by the remote list',
    () async {
      final database = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(database.close);
      final cache = MediaCatalogCache(database.cacheRecordDao);
      addTearDown(openRouterVideos.clear);
      final samples = [
        (
          'google/veo-3.1',
          '720p',
          true,
          [VideoInputRole.first_frame, VideoInputRole.last_frame],
        ),
        ('minimax/hailuo-2.3', '1080p', null, [VideoInputRole.first_frame]),
        ('runway/gen-4.5', '720p', null, [VideoInputRole.first_frame]),
      ];
      void validateFrames() {
        for (final (modelId, resolution, audio, roles) in samples) {
          VideoCapabilities.forProvider(provider).validateParameters(
            VideoRequest(
              modelId: modelId,
              prompt: 'A lake at sunrise',
              mode: roles.length == 1
                  ? VideoMode.first_frame
                  : VideoMode.first_last_frame,
              resolution: resolution,
              ratio: '16:9',
              durationSeconds: 6,
              audio: audio,
            ),
            roles,
          );
        }
      }

      final rows = [
        for (final (modelId, resolution, _, _) in samples)
          {
            'id': modelId,
            'supported_resolutions': [resolution],
            'supported_aspect_ratios': ['16:9'],
            'supported_durations': [6],
            'input_modalities': [
              {'type': 'text'},
            ],
          },
      ];
      validateFrames();
      await cacheOpenRouterMediaModels(
        provider,
        AiModelKind.video,
        rows,
        cache,
      );
      validateFrames();

      openRouterVideos.clear();
      await restoreOpenRouterMediaModels([
        provider.copyWith(id: 'other-instance'),
        provider.copyWith(apiKey: 'other-key'),
      ], cache);
      expect(openRouterVideos, isEmpty);

      await restoreOpenRouterMediaModels([provider], cache);
      validateFrames();

      await cacheOpenRouterMediaModels(provider, AiModelKind.video, [
        {...rows.first, 'supported_frame_images': <String>[]},
        {...rows.first, 'id': 'vendor/text-only'},
      ], cache);
      expect(
        resolveVideoModel(provider, 'google/veo-3.1')!.frameRoles,
        isEmpty,
      );
      expect(
        resolveVideoModel(provider, 'vendor/text-only')!.frameRoles,
        isEmpty,
      );
    },
  );

  test('media lists resolve new models and keep their original IDs', () async {
    final database = AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(database.close);
    final cache = MediaCatalogCache(database.cacheRecordDao);
    const imageId = 'vendor/custom-image';
    const catalogImageId = 'bytedance-seed/seedream-5.5';
    const videoId = 'vendor/custom-video';
    const audioId = 'vendor/custom-speech';
    const seedId = 'bytedance-seed/seed-audio-1-5';
    final providerWithModels = provider.copyWith(
      enabled: true,
      imageModels: [imageId, catalogImageId],
      videoModels: [videoId],
      audioModels: [audioId, seedId],
    );
    final routes = {
      '/api/v1/images/models': [
        {
          'id': imageId,
          'supported_parameters': {
            'aspect_ratio': {
              'values': ['2:1'],
            },
          },
        },
        {'id': catalogImageId},
      ],
      '/api/v1/audio/speech/models': [
        {
          'id': audioId,
          'output_modalities': [
            {
              'type': 'speech',
              'supported_parameters': {
                'response_format': {
                  'values': ['mp3'],
                },
                'voice': {
                  'values': ['demo'],
                },
              },
            },
          ],
        },
        {
          'id': seedId,
          'input_modalities': [
            {
              'type': 'audio',
              'supported_inputs': {
                'references': {'max': 6},
              },
            },
          ],
          'output_modalities': [
            {
              'type': 'speech',
              'supported_parameters': {
                'response_format': {
                  'values': ['mp3'],
                },
              },
            },
          ],
        },
        {'id': 'vendor/unsupported-audio'},
      ],
      '/api/v1/videos/models': [
        {
          'id': videoId,
          'supported_resolutions': ['720p'],
          'supported_aspect_ratios': ['16:9'],
          'supported_durations': [5, -1],
          'supported_frame_images': ['first_frame'],
          'input_modalities': [
            {'type': 'text'},
          ],
        },
        {'id': 'vendor/unsupported-video'},
      ],
    };
    await http.runWithClient(
      () async {
        expect(
          await fetchProviderModels(
            providerWithModels,
            kind: AiModelKind.image,
            cache: cache,
          ),
          [catalogImageId, imageId],
        );
        expect(
          await fetchProviderModels(
            providerWithModels,
            kind: AiModelKind.audio,
            cache: cache,
          ),
          [seedId, audioId, 'vendor/unsupported-audio'],
        );
        expect(
          await fetchProviderModels(
            providerWithModels,
            kind: AiModelKind.video,
            cache: cache,
          ),
          [videoId, 'vendor/unsupported-video'],
        );
      },
      () => MockClient((request) async {
        expect(request.url.origin, 'https://openrouter.ai');
        expect(request.url.queryParameters, isEmpty);
        expect(request.headers['Authorization'], 'Bearer key');
        return http.Response(
          jsonEncode({'data': routes[request.url.path]!}),
          200,
        );
      }),
    );

    openRouterImages.clear();
    openRouterAudio.clear();
    openRouterVideos.clear();
    await restoreOpenRouterMediaModels([provider], cache);

    final image = ProductionImageCapabilities(providerWithModels, imageId);
    image.validate(
      prompt: 'A landscape',
      ratio: '2:1',
      resolution: 'auto',
      references: 0,
    );
    expect(
      ProductionImageCapabilities(
        providerWithModels,
        catalogImageId,
      ).maxReferences,
      10,
    );
    final video = resolveVideoModel(providerWithModels, videoId)!;
    expect(video.durations, {5});
    expect(video.frameRoles, {VideoInputRole.first_frame});
    expect(
      lookupAudioChannelModel(
        'openrouter',
        seedId,
      )!.capabilities.references['audio']!.maxCount,
      3,
    );
    final client = OpenRouterAudioClient(
      MockClient((request) async {
        expect(jsonDecode(request.body), {
          'model': audioId,
          'input': 'Hello',
          'voice': 'demo',
          'response_format': 'mp3',
        });
        return http.Response.bytes(
          [73, 68, 51, 1],
          200,
          headers: {'content-type': 'audio/mpeg'},
        );
      }),
      'key',
      providerType: 'openrouter',
    );
    await client.generate(
      AudioRequest(
        providerId: provider.id,
        modelId: audioId,
        prompt: 'Hello',
        originalPrompt: 'Hello',
        parameters: const AudioRequestDefaults(voice: ConfigValue('demo')),
      ),
    );
  });

  test(
    'image generation and editing use images JSON endpoint and save PNG',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'reveric_openrouter_image_',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => dir.path,
      );
      await RevericPaths.initialize();
      addTearDown(() async {
        messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        await dir.delete(recursive: true);
      });
      const png =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==';
      final bodies = <Map>[];
      await http.runWithClient(
        () async {
          final service = AiImageGenerationService(
            provider,
            model: 'google/gemini-2.5-flash-image',
          );
          final generated = await service.generateImage(
            'cover',
            size: '1024x1024',
          );
          expect(
            await File(generated.localFilePath!).readAsBytes(),
            base64Decode(png),
          );
          final edited = await service.editImage(
            'edit',
            imageData: 'data:image/png;base64,$png',
          );
          expect(edited.mimeSubtype, 'png');
        },
        () => MockClient((r) async {
          expect(r.url.toString(), 'https://openrouter.ai/api/v1/images');
          expect(r.headers['Authorization'], 'Bearer key');
          bodies.add(jsonDecode(r.body) as Map);
          return http.Response(
            jsonEncode({
              'data': [
                {'b64_json': png, 'media_type': 'image/png'},
              ],
            }),
            200,
          );
        }),
      );
      expect(bodies.first['size'], '1024x1024');
      expect(bodies.last['input_references'], [
        {
          'type': 'image_url',
          'image_url': {'url': 'data:image/png;base64,$png'},
        },
      ]);
    },
  );

  test('Seed audio sends references and wraps PCM as WAV', () async {
    final bytes = Uint8List.fromList([1, 2, 3, 4]);
    final client = OpenRouterAudioClient(
      MockClient((r) async {
        expect(r.url.toString(), 'https://openrouter.ai/api/v1/audio/speech');
        expect(r.headers['Authorization'], 'Bearer key');
        final body = jsonDecode(r.body) as Map;
        expect(body['input'], '@Audio1 Hello');
        expect(body['response_format'], 'pcm');
        expect(
          (body['input_references'] as List).single['type'],
          'input_audio',
        );
        return http.Response.bytes(
          bytes,
          200,
          headers: {'content-type': 'audio/pcm;rate=48000;channels=2'},
        );
      }),
      'key',
      providerType: 'openrouter',
    );
    final result = await client.generate(
      AudioRequest(
        providerId: 'p',
        modelId: 'bytedance-seed/seed-audio-1-0',
        prompt: '@Audio1 Hello',
        originalPrompt: '@Audio1 Hello',
        references: [
          const AudioReference(
            assetId: 'r.wav',
            kind: 'audio',
            mimeType: 'audio/wav',
            bytes: 4,
            durationMs: 1000,
          ),
        ],
      ),
      references: [
        Uint8List.fromList([1, 2, 3, 4]),
      ],
    );
    expect(result.bytes.sublist(44), bytes);
    expect(ascii.decode(result.bytes.sublist(0, 4)), 'RIFF');
    final wav = ByteData.sublistView(result.bytes);
    expect(wav.getUint32(24, Endian.little), 48000);
    expect(wav.getUint16(22, Endian.little), 2);
    expect(wav.getUint16(34, Endian.little), 16);
  });

  test(
    'Seed Audio 1.5 submits ordered reference clips and returns MP3',
    () async {
      const model = 'bytedance-seed/seed-audio-1-5';
      const prompt = '@Audio1 Welcome. @Audio2 Good to be here.';
      final clips = [
        Uint8List.fromList([1, 2, 3]),
        Uint8List.fromList([4, 5, 6]),
      ];
      final mp3 = Uint8List.fromList([73, 68, 51, 1]);
      final client = OpenRouterAudioClient(
        MockClient((r) async {
          expect(r.url.path, '/api/v1/audio/speech');
          expect(jsonDecode(r.body), {
            'model': model,
            'input': prompt,
            'response_format': 'mp3',
            'input_references': [
              for (final clip in clips)
                {
                  'type': 'input_audio',
                  'input_audio': {
                    'data': 'data:audio/wav;base64,${base64Encode(clip)}',
                  },
                },
            ],
          });
          return http.Response.bytes(
            mp3,
            200,
            headers: {'content-type': 'audio/mpeg'},
          );
        }),
        'key',
        providerType: 'openrouter',
      );
      final result = await client.generate(
        AudioRequest(
          providerId: 'p',
          modelId: model,
          prompt: prompt,
          originalPrompt: prompt,
          references: [
            for (final (index, clip) in clips.indexed)
              AudioReference(
                assetId: 'clip-$index',
                kind: 'audio',
                mimeType: 'audio/wav',
                bytes: clip.length,
                durationMs: 2000,
              ),
          ],
        ),
        references: clips,
      );
      expect(result.bytes, mp3);
    },
  );

  test(
    'explicit MP3 request overrides the PCM default without transcoding',
    () async {
      final mp3 = Uint8List.fromList([73, 68, 51, 1]);
      final client = OpenRouterAudioClient(
        MockClient((r) async {
          expect((jsonDecode(r.body) as Map)['response_format'], 'mp3');
          return http.Response.bytes(
            mp3,
            200,
            headers: {'content-type': 'audio/mpeg'},
          );
        }),
        'key',
        providerType: 'openrouter',
      );
      final result = await client.generate(
        AudioRequest(
          providerId: 'p',
          modelId: 'bytedance-seed/seed-audio-1-0',
          prompt: 'Rain',
          originalPrompt: 'Rain',
          parameters: const AudioRequestDefaults(
            responseFormat: ConfigValue('mp3'),
          ),
        ),
      );
      expect(result.bytes, mp3);
    },
  );

  for (final (contentType, pcm) in [
    ('audio/pcm', [1, 2]),
    ('audio/pcm;rate=0;channels=1', [1, 2]),
    ('audio/pcm;rate=24000;channels=0', [1, 2]),
    ('audio/pcm;rate=24000;channels=2', [1, 2]),
    ('audio/pcm;rate=24000;channels=1', [1]),
    ('audio/pcm;rate=24000;channels=1', <int>[]),
    ('application/json', [123, 125]),
    ('audio/mpeg', [73, 68, 51, 1]),
  ]) {
    test(
      'PCM rejects missing metadata or malformed samples: $contentType $pcm',
      () async {
        var posts = 0;
        final client = OpenRouterAudioClient(
          MockClient((_) async {
            posts++;
            return http.Response.bytes(
              pcm,
              200,
              headers: {'content-type': contentType},
            );
          }),
          'key',
          providerType: 'openrouter',
        );
        await expectLater(
          client.generate(
            AudioRequest(
              providerId: 'p',
              modelId: 'bytedance-seed/seed-audio-1-0',
              prompt: 'Rain',
              originalPrompt: 'Rain',
            ),
          ),
          throwsA(
            isA<AudioException>().having(
              (e) => e.code,
              'code',
              'audio_submission_unknown',
            ),
          ),
        );
        expect(posts, 1);
      },
    );
  }

  test(
    'image authentication failures retain HTTP category for non-JSON bodies',
    () async {
      await http.runWithClient(() async {
        final service = AiImageGenerationService(
          provider,
          model: 'google/gemini-2.5-flash-image',
        );
        await expectLater(
          service.generateImage('cover'),
          throwsA(
            isA<AiImageGenerationException>().having(
              (e) => e.code,
              'code',
              AiImageErrorCode.auth,
            ),
          ),
        );
      }, () => MockClient((_) async => http.Response('Unauthorized', 401)));
    },
  );

  test(
    'audio HTTP rejection retains its category without parsing PCM',
    () async {
      final client = OpenRouterAudioClient(
        MockClient(
          (_) async => http.Response('{"error":{"message":"bad key"}}', 401),
        ),
        'key',
        providerType: 'openrouter',
      );
      await expectLater(
        client.generate(
          AudioRequest(
            providerId: 'p',
            modelId: 'bytedance-seed/seed-audio-1-0',
            prompt: 'rain',
            originalPrompt: 'rain',
          ),
        ),
        throwsA(
          isA<AudioException>().having((e) => e.code, 'code', 'authentication'),
        ),
      );
    },
  );

  test(
    'video creates and polls a task through fixed route and rejects invalid duration',
    () async {
      var calls = 0;
      final client = OpenRouterVideoClient(
        apiKey: 'key',
        httpClient: MockClient((r) async {
          calls++;
          expect(r.headers['Authorization'], 'Bearer key');
          if (r.method == 'POST') {
            expect(r.url.toString(), 'https://openrouter.ai/api/v1/videos');
            final body = jsonDecode(r.body) as Map;
            expect(body['duration'], 6);
            expect(body['aspect_ratio'], '16:9');
            return http.Response('{"id":"job","status":"pending"}', 202);
          }
          expect(r.url.toString(), 'https://openrouter.ai/api/v1/videos/job');
          return http.Response(
            '{"id":"job","status":"completed","unsigned_urls":["https://untrusted.invalid/file"]}',
            200,
          );
        }),
        providerType: 'openrouter',
      );
      VideoRequest request(int duration) => VideoRequest(
        modelId: 'google/veo-3.1',
        prompt: 'a scene',
        mode: VideoMode.text,
        resolution: '720p',
        ratio: '16:9',
        durationSeconds: duration,
        audio: true,
      );
      await expectLater(
        client.submitNative(request(5), []),
        throwsA(isA<VideoException>()),
      );
      expect(calls, 0);
      final submission = await client.submitNative(request(6), []);
      final result = await client.queryNative(submission);
      expect(result.status, VideoRemoteStatus.succeeded);
      expect(
        result.videoUrl.toString(),
        'https://openrouter.ai/api/v1/videos/job/content',
      );
    },
  );

  test('Wan 3.0 submits image, video and audio references in order', () async {
    const request = VideoRequest(
      modelId: 'alibaba/wan-3.0',
      prompt: 'Use the voice from audio 1 for the character in image 1.',
      mode: VideoMode.reference,
      resolution: '720p',
      ratio: '16:9',
      audio: true,
    );
    const image = VideoReference(
      role: VideoInputRole.reference_image,
      url: 'https://cdn.test/character.png',
      mimeType: 'image/png',
      fileSize: 42,
      mediaInfo: VideoMediaInfo(width: 720, height: 720),
    );
    const video = VideoReference(
      role: VideoInputRole.reference_video,
      url: 'https://cdn.test/motion.mp4',
      mimeType: 'video/mp4',
      fileSize: 42,
      mediaInfo: VideoMediaInfo(
        width: 720,
        height: 720,
        durationMs: 3000,
        frameRate: 24,
      ),
    );
    const audioUrls = [
      'https://cdn.test/voice.mp3',
      'data:audio/mpeg;base64,YWJj',
    ];
    final submittedAudioUrls = <String>[];
    final transport = MockClient((r) async {
      expect(r.method, 'POST');
      expect(r.url.path, '/api/v1/videos');
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      expect(body['model'], request.modelId);
      expect(body['generate_audio'], isTrue);
      expect(body, isNot(contains('frame_images')));
      final references = body['input_references'] as List<dynamic>;
      expect(references, hasLength(3));
      expect(references.first, {
        'type': 'image_url',
        'image_url': {'url': image.url},
      });
      expect(references[1], {
        'type': 'video_url',
        'video_url': {'url': video.url},
      });
      final audioUrl = audioUrls[submittedAudioUrls.length];
      expect(references.last, {
        'type': 'audio_url',
        'audio_url': {'url': audioUrl},
      });
      submittedAudioUrls.add(audioUrl);
      return http.Response('{"id":"job","status":"pending"}', 202);
    });
    addTearDown(transport.close);
    final client = OpenRouterVideoClient(
      apiKey: 'key',
      httpClient: transport,
      providerType: 'openrouter',
    );

    for (final audioUrl in audioUrls) {
      await client.submitNative(request, [
        image,
        video,
        VideoReference(
          role: VideoInputRole.reference_audio,
          url: audioUrl,
          mimeType: 'audio/mpeg',
          fileSize: 3,
          mediaInfo: const VideoMediaInfo(durationMs: 3000),
        ),
      ]);
    }
    expect(submittedAudioUrls, audioUrls);
  });

  test(
    'video download authenticates canonical endpoint and drops key on redirects',
    () async {
      var calls = 0;
      final client = MockClient((r) async {
        calls++;
        expect(r.followRedirects, isFalse);
        if (calls == 1) {
          expect(r.headers['Authorization'], 'Bearer key');
          return http.Response(
            '',
            302,
            headers: {'location': 'https://cdn.example/video.mp4'},
          );
        }
        expect(r.headers.containsKey('Authorization'), false);
        return http.Response('video', 200);
      });
      await expectLater(
        downloadOpenRouterVideo(
          client,
          Uri.parse('https://untrusted.invalid/file'),
          taskId: 'job',
          apiKey: 'key',
        ),
        throwsA(isA<VideoException>()),
      );
      expect(calls, 0);
      final response = await downloadOpenRouterVideo(
        client,
        Uri.parse('https://openrouter.ai/api/v1/videos/job/content'),
        taskId: 'job',
        apiKey: 'key',
      );
      expect(await response.stream.bytesToString(), 'video');
      expect(calls, 2);
    },
  );
}
