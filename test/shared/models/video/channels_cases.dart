// 职责: 验证跨渠道模型共享、渠道能力覆盖及已确认的视频型号完整性。
// 关联文件:
//   lib/shared/models/video/catalog.dart
//   lib/shared/models/video/channels.dart
//   lib/shared/models/video/capabilities.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/services/ai/provider_resources.dart';
import 'package:reveric/shared/models/video/catalog.dart';
import 'package:reveric/shared/models/video/channels.dart';
import 'package:reveric/shared/models/video/capabilities.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/models/video/task_result.dart';
import '../../../helpers/media_provider_types.dart';

const approvedOpenRouterModels = {
  'bytedance/seedance-2.5',
  'bytedance/seedance-2.5-flash',
  'bytedance/seedance-2.0',
  'bytedance/seedance-2.0-fast',
  'bytedance/seedance-2.0-mini',
  'google/veo-3.1',
  'google/veo-3.1-fast',
  'google/veo-3.1-lite',
  'x-ai/grok-imagine-video-1.5',
  'x-ai/grok-imagine-video-1.5-lite',
  'alibaba/wan-3.0',
  'alibaba/wan-3.0-prime',
  'alibaba/wan-2.7',
  'alibaba/wan-2.6',
  'kwaivgi/kling-v3.0-pro',
  'kwaivgi/kling-v3.0-std',
  'kwaivgi/kling-video-o1',
  'minimax/hailuo-3',
  'minimax/hailuo-3-max',
  'minimax/hailuo-2.3',
  'runway/gen-4.5',
  'black-forest-labs/flux-3-video',
  'heygen/heygen-video-1',
  'alibaba/happyhorse-1.1',
};

void main() {
  test('TokenDance shares Kling 4.5 Preview capabilities with the catalog', () {
    const id = 'kling-4.5-preview';
    final channel = lookupVideoChannelModel('tokendance', id)!;
    expect(channel.model, same(lookupVideoModel(id)));
    expect(channel.capabilities.modes, [
      VideoMode.text,
      VideoMode.first_frame,
      VideoMode.first_last_frame,
    ]);
    expect(channel.capabilities.supportsLastFrameOnly, isTrue);
    expect(channel.resolutions, {'480p', '1080p'});
    expect(channel.durations, {for (var i = 3; i <= 45; i++) i});
  });

  test('Seedance task modes are channel specific and survive snapshots', () {
    for (final (type, id, supported) in [
      ('volcengine', 'doubao-seedance-2-5-260628', true),
      ('volcengine', 'doubao-seedance-2-5-flash-261115', true),
      ('volcengine', 'doubao-seedance-2-6-261215', true),
      ('volcengine', 'doubao-seedance-2-6-flash-261215', true),
      ('volcengine', 'doubao-seedance-2-0-260128', false),
      ('volcengine', 'doubao-seedance-2-0-mini-260615', false),
      ('api88', 'doubao-seedance-2-0-fast-260128', false),
      ('api88', 'doubao-seedance-2.5-flash', true),
      ('ooki', 'doubao-seedance-2.5-flash', true),
      ('atlascloud', 'bytedance/seedance-2.5-flash', true),
      ('atlascloud', 'bytedance/seedance-2.6', true),
      ('atlascloud', 'bytedance/seedance-2.6-flash', true),
      ('openrouter', 'bytedance/seedance-2.5', false),
      ('modelgo', 'doubao-seedance-2.5', true),
      ('modelgo', 'doubao-seedance-2.5-flash', true),
      ('modelgo', 'doubao-seedance-2.6', true),
      ('modelgo', 'doubao-seedance-2.6-flash', true),
      ('modelgo', 'doubao-seedance-2.0', false),
      ('modelgo', 'doubao-seedance-2-6-261215', true),
    ]) {
      final provider = aiProviderBuiltinById(
        'openai',
      )!.copyWith(type: type, videoModels: [id]);
      final resource = providerModelResource(provider, 'video', id);
      final caps = resource['capabilities'] as Map;
      final snapshot = VideoModelCapabilities.fromJson(
        lookupVideoChannelModel(type, id)!.capabilities.toJson(),
      );
      expect(caps['modes'], contains('reference'));
      for (final mode in [VideoMode.video_edit, VideoMode.video_extend]) {
        expect(
          (caps['modes'] as List).contains(mode.name),
          supported,
          reason: '$type $id',
        );
        expect(snapshot.modes.contains(mode), supported);
      }
      expect(snapshot.minEditSourceDurationMs, supported ? 4000 : null);
      expect(
        caps['min_edit_source_duration_ms'],
        snapshot.minEditSourceDurationMs,
      );
    }
  });

  test('capability snapshots round trip every built-in channel', () {
    for (final channels in videoChannelModels.values) {
      for (final channel in channels.values) {
        final encoded = channel.capabilities.toJson();
        expect(
          VideoModelCapabilities.fromJson(encoded).toJson(),
          encoded,
          reason: channel.catalogId,
        );
        final defaults = channel.requestDefaults.toJson();
        expect(VideoRequestDefaults.fromJson(defaults).toJson(), defaults);
      }
    }
    final draft = const VideoModelCapabilities(
      draft: ConfigValue(
        VideoDraftCapabilities(
          resolution: '360p',
          completionResolution: '720p',
          ttlHours: 12,
        ),
      ),
    );
    expect(draft.merge(const VideoModelCapabilities()).draft!.ttlHours, 12);
    expect(
      draft.merge(const VideoModelCapabilities(draft: ConfigValue(null))).draft,
      isNull,
    );
  });

  test('channel behavioral overrides replace modes and duration limits', () {
    const base = VideoModelCapabilities(
      modes: [VideoMode.text, VideoMode.reference],
      maxDurationByResolution: {'1080p': 10, '720p': 15},
      framesRequireAdaptiveRatio: true,
      supportsCertifiedAssets: true,
    );
    final resolved = base.merge(
      const VideoModelCapabilities(
        modes: [VideoMode.first_frame],
        maxDurationByResolution: {'1080p': 5},
        framesRequireAdaptiveRatio: false,
        supportsCertifiedAssets: false,
      ),
    );
    expect(resolved.modes, [VideoMode.first_frame]);
    expect(resolved.maxDurationByResolution, {'1080p': 5});
    expect(resolved.framesRequireAdaptiveRatio, false);
    expect(resolved.supportsCertifiedAssets, false);
    expect(base.modes, [VideoMode.text, VideoMode.reference]);
    expect(base.maxDurationByResolution, {'1080p': 10, '720p': 15});
  });

  test(
    'all HappyWan channels share one model without adding unsupported IDs',
    () {
      const model = 'happywan-prime';
      expect(videoModelsForProvider('qwen'), [
        'wan3.0-video',
        'wan3.0-video-prime',
        'happywan',
        model,
      ]);
      final channel = lookupVideoChannelModel('qwen', model)!;
      final catalog = videoModelsCatalog['happywan'];
      expect(channel.model, same(catalog));
      expect(lookupVideoChannelModel('qwen', 'happywan')?.model, same(catalog));
      expect(
        lookupVideoChannelModel('api88', 'happywan')?.model,
        same(catalog),
      );
      expect(
        lookupVideoChannelModel('atlascloud', 'alibaba/happywan')?.model,
        same(catalog),
      );
      expect(
        lookupVideoChannelModel('metaso', 'happywan')?.model,
        same(catalog),
      );
      expect(lookupVideoChannelModel('metaso', model), isNull);
      expect(lookupVideoChannelModel('api88', model), isNull);
      expect(lookupVideoChannelModel('token91', 'happywan'), isNull);
      expect(lookupVideoChannelModel('openrouter', 'alibaba/happywan'), isNull);
      expect(channel.minDurationSeconds, 2);
      expect(channel.maxDurationSeconds, 45);

      const request = VideoRequest(
        modelId: model,
        prompt: 'A scene with mixed references',
        mode: VideoMode.reference,
        resolution: '1080P',
        ratio: '21:9',
        durationSeconds: 45,
        audio: true,
      );
      final roles = [
        ...List.filled(50, VideoInputRole.reference_image),
        ...List.filled(10, VideoInputRole.reference_video),
        ...List.filled(10, VideoInputRole.reference_audio),
      ];
      const capabilities = VideoCapabilities('qwen');
      capabilities.validateParameters(request, roles);
      for (final role in roles.toSet()) {
        expect(
          () => capabilities.validateParameters(request, [...roles, role]),
          throwsA(
            isA<VideoException>().having(
              (error) => error.field,
              'field',
              '${role.kind.name}_count',
            ),
          ),
        );
      }
    },
  );

  test('HappyWan Prime extends one source video at an adaptive ratio', () {
    const caps = VideoCapabilities('qwen');
    const video = VideoInputRole.reference_video;
    VideoRequest request(String ratio) => VideoRequest(
      modelId: 'happywan-prime',
      prompt: 'Continue the shot as the bird lands',
      mode: VideoMode.video_extend,
      resolution: '720P',
      ratio: ratio,
      durationSeconds: 10,
      audio: true,
    );

    caps.validateParameters(request('adaptive'), [video]);
    for (final roles in const [
      <VideoInputRole>[],
      [video, video],
      [video, VideoInputRole.reference_image],
      [video, VideoInputRole.reference_audio],
    ]) {
      expect(
        () => caps.validateParameters(request('adaptive'), roles),
        throwsA(
          isA<VideoException>().having((e) => e.field, 'field', 'references'),
        ),
      );
    }
    expect(
      () => caps.validateParameters(request('16:9'), [video]),
      throwsA(isA<VideoException>().having((e) => e.field, 'field', 'ratio')),
    );
  });

  test(
    'Token Plan lists split HappyHorse models with mode-specific limits',
    () {
      expect(videoModelsForProvider('qwen_token_plan'), [
        ...videoModelsForProvider('qwen'),
        'happyhorse-1.1-t2v',
        'happyhorse-1.1-i2v',
        'happyhorse-1.1-r2v',
      ]);
      for (final (suffix, mode, role, count) in [
        ('t2v', VideoMode.text, null, 0),
        ('i2v', VideoMode.first_frame, VideoInputRole.first_frame, 1),
        ('r2v', VideoMode.reference, VideoInputRole.reference_image, 9),
      ]) {
        final model = 'happyhorse-1.1-$suffix';
        final channel = lookupVideoChannelModel('qwen_token_plan', model)!;
        final provider = aiProviderBuiltinById(
          'openai',
        )!.copyWith(type: 'qwen_token_plan', videoModels: [model]);
        final resource = providerModelResource(provider, 'video', model);
        expect(resource['capabilities']['modes'], [mode.name]);
        expect(channel.durations, {
          3,
          4,
          5,
          6,
          7,
          8,
          9,
          10,
          11,
          12,
          13,
          14,
          15,
        });
        expect(channel.resolutions, {'480P', '720P', '1080P'});
        expect(channel.capabilities.maxReferences, count);
        const caps = VideoCapabilities('qwen_token_plan');
        VideoRequest req({VideoMode? chosenMode, int duration = 5}) =>
            VideoRequest(
              modelId: model,
              prompt: 'scene',
              mode: chosenMode ?? mode,
              resolution: '720P',
              ratio: suffix == 'i2v' ? 'adaptive' : '16:9',
              durationSeconds: duration,
            );
        final roles = role == null
            ? <VideoInputRole>[]
            : List.filled(count, role);
        caps.validateParameters(req(), roles);
        for (final duration in [2, 16]) {
          expect(
            () => caps.validateParameters(req(duration: duration), roles),
            throwsA(isA<VideoException>()),
          );
        }
        for (final wrongMode in VideoMode.values.where(
          (value) => value != mode,
        )) {
          expect(
            () => caps.validateParameters(req(chosenMode: wrongMode), roles),
            throwsA(isA<VideoException>()),
          );
        }
        if (role != null) {
          expect(
            () => caps.validateParameters(req(), []),
            throwsA(isA<VideoException>()),
          );
          expect(
            () => caps.validateParameters(req(), List.filled(count + 1, role)),
            throwsA(isA<VideoException>()),
          );
        }
      }
    },
  );
  test(
    'AtlasCloud channel limits remain distinct from native and OpenRouter channels',
    () {
      const protocol = VideoProtocol.atlascloud_video;
      final atlas25 = lookupVideoChannelModel(
        videoProviderType(protocol),
        'bytedance/seedance-2.5',
      )!;
      final atlas20 = lookupVideoChannelModel(
        videoProviderType(protocol),
        'bytedance/seedance-2.0',
      )!;
      expect(
        atlas25.capabilities.references[VideoMediaKind.video]!.maxSizeMb,
        200,
      );
      expect(
        atlas20.capabilities.references[VideoMediaKind.video]!.maxSizeMb,
        50,
      );
      expect(
        lookupVideoChannelModel(
          videoProviderType(VideoProtocol.ark_video),
          'doubao-seedance-2-5-260628',
        )!.capabilities.references[VideoMediaKind.video]!.maxSizeMb,
        50,
      );
      expect(
        lookupVideoChannelModel(videoProviderType(protocol), 'seedance-2-5'),
        isNull,
      );
      for (final model in [
        'bytedance/seedance-2.5',
        'bytedance/seedance-2.0',
      ]) {
        final request = VideoRequest(
          modelId: model,
          prompt: 'scene',
          mode: VideoMode.reference,
          resolution: '1080p',
          ratio: '16:9',
          audio: true,
        );
        void validate() => VideoCapabilities(
          videoProviderType(protocol),
        ).validateParameters(request, [VideoInputRole.reference_audio]);
        if (model.endsWith('2.5')) {
          validate();
        } else {
          expect(
            validate,
            throwsA(
              isA<VideoException>().having(
                (e) => e.field,
                'field',
                'audio_reference',
              ),
            ),
          );
        }
      }
    },
  );
  test('all approved models resolve to usable channel capabilities', () {
    expect(
      videoModelsForProvider(
        videoProviderType(VideoProtocol.openrouter_video),
      ).toSet(),
      approvedOpenRouterModels,
    );
    for (final id in approvedOpenRouterModels) {
      final route = lookupVideoChannelModel(
        videoProviderType(VideoProtocol.openrouter_video),
        id,
      )!;
      expect(route.model, same(lookupVideoModel(id)), reason: id);
      expect(route.resolutions, isNotEmpty, reason: id);
      expect(route.ratios, isNotEmpty, reason: id);
      expect(route.durations, isNotEmpty, reason: id);
      VideoCapabilities(
        videoProviderType(VideoProtocol.openrouter_video),
      ).validateParameters(
        VideoRequest(
          modelId: id,
          prompt: 'a scene',
          mode: VideoMode.text,
          resolution: route.resolutions.first,
          ratio: route.ratios.first,
          durationSeconds: route.minDurationSeconds,
          audio: route.requestDefaults.audio,
        ),
        [],
      );
    }
  });

  for (final (native, id, protocol) in [
    (
      'doubao-seedance-2-5-260628',
      'bytedance/seedance-2.5',
      VideoProtocol.ark_video,
    ),
    (
      'doubao-seedance-2-0-260128',
      'bytedance/seedance-2.0',
      VideoProtocol.ark_video,
    ),
    (
      'doubao-seedance-2-0-mini-260615',
      'bytedance/seedance-2.0-mini',
      VideoProtocol.ark_video,
    ),
    ('wan3.0-video', 'alibaba/wan-3.0', VideoProtocol.wan_video),
    ('wan3.0-video-prime', 'alibaba/wan-3.0-prime', VideoProtocol.wan_video),
    ('MiniMax-H3', 'minimax/hailuo-3', VideoProtocol.minimax_video_v2),
  ]) {
    test('$native and $id share one model independently of protocol', () {
      final direct = lookupVideoChannelModel(
        videoProviderType(protocol),
        native,
      )!;
      final router = lookupVideoChannelModel(
        videoProviderType(VideoProtocol.openrouter_video),
        id,
      )!;
      expect(direct.model, same(router.model));
      expect(lookupVideoModel(native), same(lookupVideoModel(id)));
    });
  }

  test('OpenRouter narrowing does not change the native model or channel', () {
    final ark = lookupVideoChannelModel(
      videoProviderType(VideoProtocol.ark_video),
      'doubao-seedance-2-5-260628',
    )!;
    final router = lookupVideoChannelModel(
      videoProviderType(VideoProtocol.openrouter_video),
      'bytedance/seedance-2.5',
    )!;
    expect(ark.model.capabilities.resolutions, contains('1080p'));
    expect(ark.resolutions, contains('1080p'));
    expect(router.resolutions, {'480p', '720p'});
    expect(ark.protocolOptions.supportsOmniReferenceTaskType, true);
    expect(router.protocolOptions.supportsOmniReferenceTaskType, false);
    final request = VideoRequest(
      modelId: 'bytedance/seedance-2.5',
      prompt: 'scene',
      mode: VideoMode.text,
      resolution: '1080p',
      ratio: '16:9',
      durationSeconds: 5,
      audio: true,
    );
    expect(
      () => VideoCapabilities(
        videoProviderType(VideoProtocol.openrouter_video),
      ).validateParameters(request, []),
      throwsA(
        isA<VideoException>().having((e) => e.field, 'field', 'resolution'),
      ),
    );
    VideoCapabilities(
      videoProviderType(VideoProtocol.ark_video),
    ).validateParameters(request, []);
  });

  test('OpenRouter enables multimodal references only for declared models', () {
    const multimodal = {
      'bytedance/seedance-2.5',
      'bytedance/seedance-2.5-flash',
      'bytedance/seedance-2.0',
      'bytedance/seedance-2.0-fast',
      'bytedance/seedance-2.0-mini',
      'alibaba/wan-3.0',
      'minimax/hailuo-3',
      'heygen/heygen-video-1',
    };
    const roles = [
      VideoInputRole.reference_image,
      VideoInputRole.reference_video,
      VideoInputRole.reference_audio,
    ];
    const providerType = 'openrouter';
    const validator = VideoCapabilities(providerType);
    for (final id in approvedOpenRouterModels) {
      final channel = lookupVideoChannelModel(providerType, id)!;
      if (!multimodal.contains(id)) {
        expect(channel.capabilities.references.keys, [
          VideoMediaKind.image,
        ], reason: id);
        continue;
      }
      validator.validateParameters(
        VideoRequest(
          modelId: id,
          prompt: 'Generate a clip using the three references.',
          mode: VideoMode.reference,
          resolution: channel.resolutions.first,
          ratio: channel.ratios.first,
          durationSeconds: channel.minDurationSeconds,
          audio: channel.requestDefaults.audio,
        ),
        roles,
      );
    }
  });

  test('Ark lists Seedance 2.6 without draft or 480p', () {
    const id = 'doubao-seedance-2-6-261215';
    expect(videoModelsForProvider('volcengine'), contains(id));
    final channel = lookupVideoChannelModel('volcengine', id)!;
    final capabilities = channel.capabilities;
    expect(channel.model, same(lookupVideoModel('seedance-2.6')));
    expect(channel.resolutions, {'720p', '1080p', '4k'});
    expect(channel.durations, {
      for (var seconds = 4; seconds <= 30; seconds++) seconds,
    });
    expect(channel.requestDefaults.audio, isTrue);
    expect(channel.supportsAdaptiveTextRatio, isTrue);
    expect(capabilities.framesRequireAdaptiveRatio, isTrue);
    expect(capabilities.supportsAudioOnlyReference, isTrue);
    expect(capabilities.supportsCertifiedAssets, isTrue);
    expect(capabilities.draft, isNull);
    expect(channel.protocolOptions.supportsOmniReferenceTaskType, isTrue);
    expect(capabilities.maxReferences, 50);
    expect(
      capabilities.references.map(
        (kind, limits) => MapEntry(kind, limits.maxCount),
      ),
      {
        VideoMediaKind.image: 30,
        VideoMediaKind.video: 10,
        VideoMediaKind.audio: 10,
      },
    );
    final video = capabilities.references[VideoMediaKind.video]!;
    expect(video.maxSizeMb, 200);
    expect(video.minPixels, 407696);
    expect(video.maxPixels, 4096 * 2160);
    expect(
      capabilities.references[VideoMediaKind.image]!.exclusiveMaxSize,
      isTrue,
    );
    expect(lookupVideoChannelModel('api88', id)!.model, same(channel.model));
    final caps = VideoCapabilities('volcengine');
    VideoRequest request(String resolution, int duration) => VideoRequest(
      modelId: id,
      prompt: 'A bird flying',
      mode: VideoMode.text,
      resolution: resolution,
      ratio: '16:9',
      durationSeconds: duration,
      audio: true,
    );
    caps.validateParameters(request('4k', 30), []);
    expect(
      () => caps.validateParameters(request('480p', 5), []),
      throwsA(
        isA<VideoException>().having((e) => e.field, 'field', 'resolution'),
      ),
    );
    expect(
      () => caps.validateParameters(request('720p', 3), []),
      throwsA(
        isA<VideoException>().having((e) => e.field, 'field', 'duration'),
      ),
    );
  });

  test('Ark lists Seedance 2.6 Flash below the flagship limits', () {
    const id = 'doubao-seedance-2-6-flash-261215';
    expect(videoModelsForProvider('volcengine'), contains(id));
    final channel = lookupVideoChannelModel('volcengine', id)!;
    final capabilities = channel.capabilities;
    expect(channel.model, same(lookupVideoModel('seedance-2.6-flash')));
    expect(channel.model, isNot(same(lookupVideoModel('seedance-2.6'))));
    expect(channel.resolutions, {'720p', '1080p'});
    expect(channel.durations, {
      for (var seconds = 4; seconds <= 30; seconds++) seconds,
    });
    expect(channel.requestDefaults.audio, isTrue);
    expect(capabilities.draft, isNull);
    expect(capabilities.maxReferences, 20);
    expect(
      capabilities.references.map(
        (kind, limits) => MapEntry(kind, limits.maxCount),
      ),
      {
        VideoMediaKind.image: 10,
        VideoMediaKind.video: 5,
        VideoMediaKind.audio: 5,
      },
    );
    expect(lookupVideoChannelModel('api88', id)!.model, same(channel.model));
    final caps = VideoCapabilities('volcengine');
    VideoRequest request(String resolution) => VideoRequest(
      modelId: id,
      prompt: 'A bird flying',
      mode: VideoMode.text,
      resolution: resolution,
      ratio: '16:9',
      durationSeconds: 5,
      audio: true,
    );
    caps.validateParameters(request('1080p'), []);
    for (final resolution in ['480p', '4k']) {
      expect(
        () => caps.validateParameters(request(resolution), []),
        throwsA(
          isA<VideoException>().having((e) => e.field, 'field', 'resolution'),
        ),
      );
    }
  });

  test('Ark lists Seedance 2.5 Flash with its own generation limits', () {
    const id = 'doubao-seedance-2-5-flash-261115';
    expect(videoModelsForProvider('volcengine'), contains(id));
    final channel = lookupVideoChannelModel('volcengine', id)!;
    final capabilities = channel.capabilities;
    expect(channel.resolutions, {'480p', '720p'});
    expect(channel.durations, {
      for (var seconds = 4; seconds <= 30; seconds++) seconds,
    });
    expect(channel.requestDefaults.audio, isTrue);
    expect(capabilities.supportsAudioOnlyReference, isTrue);
    expect(capabilities.framesRequireAdaptiveRatio, isTrue);
    expect(capabilities.supportsCertifiedAssets, isTrue);
    expect(capabilities.draft, isNull);
    expect(channel.protocolOptions.supportsOmniReferenceTaskType, isTrue);
    expect(capabilities.maxReferences, 20);
    expect(
      capabilities.references.map(
        (kind, limits) => MapEntry(kind, limits.maxCount),
      ),
      {
        VideoMediaKind.image: 10,
        VideoMediaKind.video: 5,
        VideoMediaKind.audio: 5,
      },
    );
  });

  test('Seedance 2.5 Flash shares its catalog with 88API and OpenRouter', () {
    const id = 'doubao-seedance-2-5-flash-261115';
    final gateway = lookupVideoChannelModel(
      'api88',
      'doubao-seedance-2.5-flash',
    )!;
    final router = lookupVideoChannelModel(
      'openrouter',
      'bytedance/seedance-2.5-flash',
    )!;
    expect(gateway.model, same(lookupVideoModel(id)));
    expect(router.model, same(gateway.model));
    expect(
      gateway.capabilities.references.keys,
      unorderedEquals(VideoMediaKind.values),
    );
    expect(gateway.capabilities.supportsAudioOnlyReference, isFalse);
    expect(gateway.capabilities.framesRequireAdaptiveRatio, isTrue);
    expect(
      router.capabilities.references.keys,
      unorderedEquals(VideoMediaKind.values),
    );
    expect(router.capabilities.maxReferences, 10);
    expect(router.ratios, isNot(contains('adaptive')));
    expect(router.capabilities.framesRequireAdaptiveRatio, isFalse);
  });

  test(
    'unregistered channel variants do not borrow another model configuration',
    () {
      expect(
        lookupVideoChannelModel(
          videoProviderType(VideoProtocol.openrouter_video),
          'bytedance/seedance-2.0-fastest',
        ),
        isNull,
      );
      expect(
        lookupVideoChannelModel(
          videoProviderType(VideoProtocol.openrouter_video),
          'doubao-seedance-2-5-260628',
        ),
        isNull,
      );
      expect(
        lookupVideoChannelModel(
          videoProviderType(VideoProtocol.ark_video),
          'google/veo-3.1',
        ),
        isNull,
      );
      expect(
        lookupVideoModel('alibaba/wan-3.0'),
        isNot(same(lookupVideoModel('alibaba/wan-3.0-prime'))),
      );
    },
  );

  test(
    'channel capabilities replace configured fields without mutating catalog',
    () {
      const route = VideoChannelModel(
        catalogId: 'veo-3.1',
        capabilities: VideoModelCapabilities(
          resolutions: {'720p', '8K'},
          ratios: {'16:9', '100:1'},
          durations: {4, 5, 6, 99},
          frameRoles: {VideoInputRole.first_frame},
        ),
      );
      expect(route.resolutions, {'720p', '8K'});
      expect(route.ratios, {'16:9', '100:1'});
      expect(route.durations, {4, 5, 6, 99});
      expect(route.frameRoles, {VideoInputRole.first_frame});
      expect(route.model.capabilities.resolutions, isNot(contains('8K')));
      expect(
        route.capabilities.maxReferences,
        route.model.capabilities.maxReferences,
      );
    },
  );

  test(
    'reference overrides merge by kind and field; empty and null are explicit',
    () {
      const base = VideoModelCapabilities(
        maxPromptCharacters: ConfigValue(100),
        supportsAudioOnlyReference: true,
        references: {
          VideoMediaKind.image: VideoReferenceLimits(
            maxCount: 2,
            maxSizeMb: ConfigValue(10),
          ),
          VideoMediaKind.audio: VideoReferenceLimits(
            maxCount: 3,
            maxDurationMs: ConfigValue(30000),
          ),
        },
      );
      final resolved = base.merge(
        const VideoModelCapabilities(
          maxPromptCharacters: ConfigValue(null),
          supportsAudioOnlyReference: false,
          resolutions: {},
          references: {
            VideoMediaKind.audio: VideoReferenceLimits(
              maxCount: 1,
              maxDurationMs: ConfigValue(null),
            ),
          },
        ),
      );
      expect(resolved.maxPromptCharacters, isNull);
      expect(resolved.supportsAudioOnlyReference, isFalse);
      expect(resolved.resolutions, isEmpty);
      expect(resolved.references[VideoMediaKind.image]!.maxSizeMb, 10);
      expect(resolved.references[VideoMediaKind.audio]!.maxCount, 1);
      expect(resolved.references[VideoMediaKind.audio]!.maxDurationMs, isNull);
      expect(
        base.merge(const VideoModelCapabilities(references: {})).references,
        isEmpty,
      );
    },
  );

  test('request defaults preserve false and explicit parameter omission', () {
    const base = VideoRequestDefaults(
      audio: ConfigValue(true),
      promptExtend: ConfigValue(true),
    );
    final merged = base.merge(
      const VideoRequestDefaults(
        audio: ConfigValue(false),
        promptExtend: ConfigValue(null),
      ),
    );
    expect(merged.audio, isFalse);
    expect(merged.promptExtend, isNull);
    expect(base.audio, isTrue);
  });
}
