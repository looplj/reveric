// 职责: 将 TokenDance 分任务的型号映射到视频规格，限制可选的生成模式。
// 关联文件:
//   lib/shared/models/video/channels.dart
//   lib/shared/models/video/catalog.dart
//   lib/shared/services/ai/video/tokendance.dart
import 'catalog.dart';
import 'channels.dart';
import 'request.dart';

const _fixedRatios = {'16:9', '9:16', '1:1', '4:3', '3:4'};
const _image = VideoMediaKind.image;
const _video = VideoMediaKind.video;
const _audio = VideoMediaKind.audio;

/// 优先在 [videoModelsCatalog] 维护通用规格。渠道 ID 能直接匹配且规格一致时，
/// 由 [lookupVideoChannelModel] 自动复用，无需在此登记。这里只配置渠道差异。
final tokenDanceVideos = <String, VideoChannelModel>{
  'minimax-h3':
      videoChannelModels[VideoProtocol.minimax_video_v2]!['MiniMax-H3']!,
  'minimax-h3-max': const VideoChannelModel(
    catalogId: 'MiniMax-H3',
    capabilities: VideoModelCapabilities(
      modes: [
        VideoMode.text,
        VideoMode.first_frame,
        VideoMode.first_last_frame,
      ],
      resolutions: {'480P', '768P'},
      durations: {5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15},
      framesRequireAdaptiveRatio: true,
    ),
  ),
  'happywan-prime': const VideoChannelModel(
    catalogId: 'happywan',
    capabilities: VideoModelCapabilities(
      resolutions: {'480P', '720P', '1080P', '4K'},
    ),
    protocolOptions: VideoProtocolOptions(supportsReferenceTaskType: true),
  ),
  for (final version in ['1.0', '1.1'])
    for (final (suffix, mode) in [
      ('t2v', VideoMode.text),
      ('i2v', VideoMode.first_frame),
      ('r2v', VideoMode.reference),
      if (version == '1.0') ('video-edit', VideoMode.video_edit),
    ])
      'happyhorse-$version-$suffix': VideoChannelModel(
        catalogId: version == '1.0'
            ? 'alibaba-happyhorse-1.0'
            : 'happyhorse-1.1',
        capabilities: VideoModelCapabilities(
          modes: [mode],
          resolutions: {if (version == '1.1') '480P', '720P', '1080P'},
          ratios: mode == VideoMode.first_frame
              ? const {'adaptive'}
              : _fixedRatios,
          maxReferences: mode == VideoMode.reference ? 9 : 1,
          references: {
            _image: mode == VideoMode.video_edit
                ? null
                : VideoReferenceLimits(
                    maxCount: mode == VideoMode.reference ? 9 : 1,
                  ),
            _video: mode == VideoMode.video_edit
                ? const VideoReferenceLimits(maxCount: 1)
                : null,
            _audio: null,
          },
        ),
        requestDefaults: const VideoRequestDefaults(audio: ConfigValue(null)),
      ),
  for (final (suffix, mode) in [
    ('t2v', VideoMode.text),
    ('i2v', VideoMode.first_frame),
    ('r2v', VideoMode.reference),
  ])
    'pixverse-v7-$suffix': _pixVerse('pixverse-v7-$suffix', mode),
  for (final id in [
    'kling-3.0',
    'kling-3.0-turbo',
    'kling-3.0-omni',
    'kling-4.0',
    'kling-4.0-flash',
  ])
    id: _kling(id),
};

VideoChannelModel _pixVerse(String id, VideoMode mode) => VideoChannelModel(
  catalogId: id,
  catalogEntry: VideoModelCatalogEntry(
    requestDefaults: const VideoRequestDefaults(audio: ConfigValue(false)),
    capabilities: VideoModelCapabilities(
      modes: [mode],
      ratios: mode == VideoMode.first_frame ? const {'adaptive'} : _fixedRatios,
      resolutions: const {'480p', '720p', '1080p', '2k'},
      durations: {for (var i = 3; i <= 15; i++) i},
      maxReferences: mode == VideoMode.reference ? 10 : 1,
      references: const {
        _image: VideoReferenceLimits(maxCount: 10),
        _video: VideoReferenceLimits(maxCount: 10),
        _audio: VideoReferenceLimits(maxCount: 10),
      },
    ),
  ),
);

VideoChannelModel _kling(String id) {
  final v2 = id.startsWith('kling-4.0');
  final omni = id.endsWith('-omni');
  final maxSeconds = v2 ? 30 : 15;
  return VideoChannelModel(
    catalogId: id,
    catalogEntry: VideoModelCatalogEntry(
      capabilities: VideoModelCapabilities(
        modes: [
          VideoMode.text,
          if (!omni) VideoMode.first_frame,
          if (!omni) VideoMode.first_last_frame,
          if (v2 || omni) VideoMode.reference,
        ],
        ratios: const {'16:9', '9:16', '1:1'},
        resolutions: {'720p', '1080p', if (v2) '4k'},
        durations: {for (var i = 3; i <= maxSeconds; i++) i},
        maxReferences: 7,
        references: const {_image: VideoReferenceLimits(maxCount: 7)},
      ),
    ),
  );
}
