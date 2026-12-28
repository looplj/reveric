// 职责: 为 APIBar 的模型发现、视频提交和资源查询测试提供同一份公开目录。
// 关联文件:
//   lib/shared/services/ai/apibar.dart
//   lib/shared/models/video/channels.dart
//   lib/shared/models/image/channels.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/image/channels.dart';
import 'package:reveric/shared/models/video/channels.dart';
import 'package:reveric/shared/services/ai/apibar.dart';

Map<String, Object> apiBarVideo(
  String id, {
  int min = 5,
  bool audio = true,
  int videos = 10,
  List<String> resolutions = const ['720p'],
}) => {
  'id': id,
  'name': id,
  'kind': 'video',
  'capabilities': {
    'resolution': resolutions,
    'seconds': {'min': min, 'max': 30},
    'aspect_ratio': ['16:9', '9:16', 'adaptive'],
    'generate_audio': audio,
    'references': {'image': 30, 'video': videos, 'audio': 10},
  },
};

final apiBarRows = [
  {'id': 'glm-5.3', 'kind': 'chat'},
  {'id': 'seedream-5.5', 'kind': 'image', 'image_edits': true},
  {'id': 'gpt-image-2.6-sunburst', 'kind': 'image', 'image_edits': false},
  apiBarVideo('seedance-2.5', resolutions: ['480p', '720p', '1080p']),
  apiBarVideo('seedance-2.6', videos: 0, resolutions: ['720p', '1080p', '4k']),
  apiBarVideo('seedance-2.6-per-call', min: 4),
  apiBarVideo('future-video', min: 6, audio: false, videos: 0),
];

void registerApiBarFixture() {
  ApiBarModelCatalog.fromRows(apiBarRows).register('apibar');
  addTearDown(() {
    apiBarVideoModels.remove('apibar');
    apiBarImageModels.remove('apibar');
  });
}
