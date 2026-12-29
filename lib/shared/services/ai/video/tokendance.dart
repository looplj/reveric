// 职责: 按 TokenDance 协议分发视频请求，并根据已保存的查询地址恢复任务。
// 关联文件:
//   lib/shared/models/tokendance.dart
//   lib/shared/models/video/tokendance.dart
//   lib/shared/services/ai/video/task_service.dart
//   lib/shared/services/ai/video/client.dart
import 'package:http/http.dart' as http;

import '../../../models/ai_provider.dart';
import '../../../models/tokendance.dart';
import '../../../models/video/request.dart';
import '../../../models/video/task_result.dart';
import 'ark.dart';
import 'client.dart';
import 'minimax.dart';
import 'wan.dart';

const _invalid = VideoException(
  VideoErrorCode.configuration_required,
  field: 'model',
);

// 仅恢复受支持的路径，主机、查询参数和任务 ID 由 queryNative 再校验。
String _resume(String url) => switch (Uri.parse(url).pathSegments) {
  ['gateway', 'ark', 'v3', 'generations', 'tasks', _] => 'ark',
  ['gateway', 'minimax', 'v2', 'query', 'video_generation', _] => 'minimax',
  ['gateway', 'alibaba', final name, 'v1', 'tasks', _]
      when const {'wan3', 'happywan', 'happyhorse'}.contains(name) =>
    name,
  ['gateway', 'pixverse', 'openapi', 'v2', 'video', 'result', _] => 'pixverse',
  ['gateway', 'kling', final version, final op, _]
      when const {'v1', 'v2', 'v3'}.contains(version) &&
          const {'text2video', 'image2video', 'omni-video'}.contains(op) =>
    'kling/$version/$op',
  _ => throw _invalid,
};

VideoClient tokenDanceVideoClient(
  AiProvider provider,
  VideoRequest request,
  http.Client transport, {
  String? pollingUrl,
}) {
  final route = pollingUrl == null
      ? tokenDanceVideoRoute(provider, request.modelId, request.mode) ??
            (throw _invalid)
      : _resume(pollingUrl);
  final root = Uri.parse(provider.effectiveBaseUrl).resolve('.');
  final key = provider.effectiveApiKey;
  return switch (route) {
    'ark' => _Seedance(transport, root.resolve('ark/v3'), key),
    'minimax' => _MiniMax(transport, root.resolve('minimax'), key),
    'wan3' || 'happywan' || 'happyhorse' => _Wan(
      transport,
      root.resolve('alibaba/$route/v1'),
      key,
      route,
    ),
    'pixverse' => _PixVerse(
      transport,
      root.resolve('pixverse/openapi/v2/video'),
      key,
      request.mode,
    ),
    _ => _Kling(transport, root, key, route),
  };
}

class _Seedance extends ArkVideoClient {
  _Seedance(http.Client client, Uri endpoint, String key)
    : super(
        httpClient: client,
        providerType: 'tokendance',
        endpoint: endpoint,
        apiKey: key,
      );
  @override
  String get createPath => 'generations/tasks';
}

class _MiniMax extends MinimaxVideoClient {
  _MiniMax(http.Client client, Uri endpoint, String key)
    : super(
        httpClient: client,
        providerType: 'tokendance',
        endpoint: endpoint,
        apiKey: key,
      );

  @override
  Map<String, dynamic> encode(
    VideoRequest request,
    List<VideoReference> references,
  ) {
    final body = super.encode(request, references);
    if (request.mode == VideoMode.first_frame ||
        request.mode == VideoMode.first_last_frame) {
      body.remove('ratio');
    }
    return body;
  }
}

class _Wan extends WanVideoClient {
  _Wan(http.Client client, Uri endpoint, String key, this.family)
    : super(
        httpClient: client,
        providerType: 'tokendance',
        endpoint: endpoint,
        apiKey: key,
      );
  final String family;
  @override
  String get createPath => 'video-synthesis';
  @override
  String queryPath(String id) => 'tasks/$id';
  @override
  Map<String, String> get submitHeaders =>
      family == 'happyhorse' ? super.submitHeaders : const {};

  @override
  Map<String, dynamic> encode(
    VideoRequest request,
    List<VideoReference> references,
  ) {
    if (family == 'happyhorse' && request.mode == VideoMode.video_edit) {
      return {
        'model': request.modelId,
        'input': {
          'prompt': request.prompt,
          'media': [
            {'type': 'video', 'url': references.single.url},
          ],
        },
        'parameters': {'resolution': request.resolution},
      };
    }
    return super.encode(request, references);
  }
}

class _Kling extends VideoClient {
  _Kling(http.Client client, Uri endpoint, String key, this.createPath)
    : super(
        httpClient: client,
        providerType: 'tokendance',
        endpoint: endpoint,
        apiKey: key,
      );

  @override
  final String createPath;
  @override
  String queryPath(String id) => '$createPath/$id';

  @override
  Map<String, dynamic> encode(
    VideoRequest request,
    List<VideoReference> references,
  ) => {
    'model_name': request.modelId,
    if (createPath.endsWith('/text2video'))
      'prompt': request.prompt
    else
      'contents': [
        {'type': 'prompt', 'text': request.prompt},
        for (final (index, ref) in references.indexed)
          {
            if (ref.role == VideoInputRole.reference_image) ...{
              'type': 'refer_image',
              'id': 'ref${index + 1}',
            } else
              'type': ref.role.name,
            'url': ref.url,
          },
      ],
    'settings': {
      'resolution': request.resolution,
      'duration': request.durationSeconds,
      if (createPath != 'kling/v3/image2video') 'aspect_ratio': request.ratio,
    },
  };

  @override
  String submissionId(Map<String, dynamic> json) =>
      json['data']['id'] as String;

  @override
  VideoTaskResult decodeResult(Map<String, dynamic> json) {
    final task = json['data'][0] as Map;
    final output = (task['outputs'] as List?)
        ?.whereType<Map>()
        .where((o) => o['type'] == 'video')
        .firstOrNull;
    return videoResult(switch (task['status']) {
      'submitted' => 'queued',
      'processing' => 'running',
      final String status => status,
      _ => throw const FormatException('Missing Kling video status'),
    }, output?['url']);
  }
}

class _PixVerse extends VideoClient {
  _PixVerse(http.Client client, Uri endpoint, String key, this.mode)
    : super(
        httpClient: client,
        providerType: 'tokendance',
        endpoint: endpoint,
        apiKey: key,
      );
  final VideoMode mode;
  @override
  String get createPath => switch (mode) {
    VideoMode.text => 'text/generate',
    VideoMode.first_frame => 'img/generate',
    VideoMode.reference => 'fusion/generate',
    _ => throw _invalid,
  };
  @override
  String queryPath(String id) => 'result/$id';

  @override
  Map<String, dynamic> encode(
    VideoRequest request,
    List<VideoReference> references,
  ) {
    final body = <String, dynamic>{
      'model': request.modelId,
      'prompt': request.prompt,
      'duration': request.durationSeconds,
      'quality': request.resolution,
      'generate_audio_switch': ?request.audio,
      if (mode == VideoMode.first_frame)
        'img_url': references.single.url
      else
        'aspect_ratio': request.ratio,
    };
    if (mode == VideoMode.reference) {
      final names = <String>[];
      final groups = <String, List<Map<String, String>>>{};
      for (final (index, ref) in references.indexed) {
        final kind = ref.role.kind;
        final name = 'ref${index + 1}';
        names.add('@$name');
        final items = groups.putIfAbsent('${kind.name}_references', () => []);
        items.add({
          'ref_name': name,
          kind == VideoMediaKind.image ? 'img_url' : '${kind.name}_url':
              ref.url,
        });
      }
      body.addAll(groups);
      body['prompt'] = "${names.join(' ')} ${request.prompt}";
    }
    return body;
  }

  @override
  String submissionId(Map<String, dynamic> json) =>
      switch (json['Resp']?['video_id']) {
        final int id => id.toString(),
        final String id => id,
        _ => throw const FormatException('Missing PixVerse video ID'),
      };

  @override
  VideoTaskResult decodeResult(Map<String, dynamic> json) {
    final data = json['Resp'] as Map;
    if (json['ErrCode'] != 0) {
      throw const FormatException('Invalid PixVerse response');
    }
    return videoResult(switch (data['status']) {
      1 => 'succeeded',
      3 || 4 || 5 || 9 || 10 => 'running',
      0 || 7 || 8 => 'failed',
      _ => 'unknown',
    }, data['url']);
  }
}
