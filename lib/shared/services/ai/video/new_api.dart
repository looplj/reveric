// 职责: 编解码 New API 视频任务并限定成片下载的鉴权边界。
// 关联文件:
//   lib/shared/services/ai/video/client.dart
//   lib/shared/models/video/channels.dart
//   lib/shared/services/ai/new_api.dart
import 'package:http/http.dart' as http;
import '../../../logger/app_logger.dart';
import '../media_diagnostics.dart';
import '../../../models/video/channels.dart';
import '../../../models/video/request.dart';
import '../../../models/video/task_result.dart';
import 'client.dart';
import 'wan.dart' show wanReferenceTaskType;

final _log = AppLogger.forModule('NewApiVideo');

class NewApiVideoClient extends VideoClient {
  NewApiVideoClient({
    required super.httpClient,
    required super.providerType,
    required super.endpoint,
    required super.apiKey,
    super.timeout,
    this.submitTimeout = const Duration(minutes: 3),
  });

  @override
  final Duration submitTimeout;

  @override
  String get createPath => 'videos';
  @override
  String queryPath(String id) => 'videos/$id';
  @override
  String submissionId(Map<String, dynamic> json) => json['id'] as String;

  @override
  Future<Map<String, dynamic>> prepareSubmission(
    VideoRequest request,
    List<VideoReference> references, {
    bool draft = false,
    String? draftId,
  }) async {
    final body = encodeSubmission(
      request,
      references,
      draft: draft,
      draftId: draftId,
    );
    final catalogId = lookupVideoChannelModel(
      providerType,
      request.modelId,
    )!.catalogId;
    if (catalogId.startsWith('veo-') && references.isNotEmpty) {
      final ref = references.single;
      final referenceUrl = Uri.parse(ref.url);
      if (referenceUrl.scheme != 'data') {
        if (!{'http', 'https'}.contains(referenceUrl.scheme) ||
            referenceUrl.host.isEmpty ||
            referenceUrl.userInfo.isNotEmpty) {
          throw const VideoException(
            VideoErrorCode.invalid_request,
            field: 'references',
          );
        }
        try {
          final bytes = await (() async {
            final response = await httpClient.send(
              http.Request('GET', referenceUrl),
            );
            if (response.statusCode != 200) {
              await response.stream.drain<void>();
              throw StateError(
                'Reference download HTTP ${response.statusCode}',
              );
            }
            final bytes = <int>[];
            await for (final chunk in response.stream) {
              if (bytes.length + chunk.length > 20 * 1024 * 1024) {
                throw const FormatException('Veo reference exceeds 20 MB');
              }
              bytes.addAll(chunk);
            }
            if (bytes.isEmpty) {
              throw const FormatException('Empty Veo reference');
            }
            return bytes;
          })().timeout(timeout);
          body['images'] = [
            Uri.dataFromBytes(bytes, mimeType: ref.mimeType).toString(),
          ];
        } catch (error) {
          _log.warning(
            'reference GET ${referenceUrl.origin}${referenceUrl.path} '
            'type=${error.runtimeType} message=${safeMediaDiagnostic(error, apiKey)}',
          );
          throw const VideoException(VideoErrorCode.unavailable);
        }
      }
    }
    return body;
  }

  @override
  Map<String, dynamic> encode(
    VideoRequest request,
    List<VideoReference> references,
  ) {
    final channel =
        lookupVideoChannelModel(providerType, request.modelId) ??
        (throw const VideoException(
          VideoErrorCode.configuration_required,
          field: 'model',
        ));
    final catalogId = channel.catalogId;
    final supportsReferenceTaskType =
        channel.protocolOptions.supportsReferenceTaskType;
    final edit =
        request.mode == VideoMode.video_edit &&
        (supportsReferenceTaskType ||
            channel.protocolOptions.supportsOmniReferenceTaskType);
    if (request.prompt.trim().isEmpty ||
        (!edit && request.durationSeconds <= 0)) {
      throw const VideoException(
        VideoErrorCode.invalid_request,
        field: 'prompt',
      );
    }
    if (providerType == 'api88' && request.modelId == 'magi-2') {
      for (final ref in references) {
        final uri = Uri.tryParse(ref.url);
        if (uri == null ||
            uri.scheme != 'https' ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty ||
            ref.url.length > 8192) {
          throw const VideoException(
            VideoErrorCode.invalid_request,
            field: 'reference_url',
          );
        }
      }
      return {
        'model': request.modelId,
        'prompt': request.prompt,
        'seconds': request.durationSeconds,
        'aspect_ratio': request.ratio,
        'generate_audio': ?request.audio,
        for (final (role, field) in const [
          (VideoInputRole.reference_image, 'images'),
          (VideoInputRole.reference_video, 'videos'),
          (VideoInputRole.reference_audio, 'audios'),
        ])
          if (references.any((ref) => ref.role == role))
            field: [
              for (final ref in references)
                if (ref.role == role) ref.url,
            ],
      };
    }
    if (supportsReferenceTaskType) {
      return {
        'model': request.modelId,
        'prompt': request.prompt,
        'resolution': request.resolution,
        'ratio': edit ? 'adaptive' : request.ratio,
        'duration': edit ? -1 : request.durationSeconds,
        'audio': ?request.audio,
        'reference_task_type': wanReferenceTaskType(request.mode),
        if (references.isNotEmpty)
          'media': [
            for (final ref in references)
              {'type': ref.role.name, 'url': ref.url},
          ],
      };
    }
    if (catalogId.startsWith('doubao-seedance-')) {
      if (request.promptExtend != null) {
        throw const VideoException(
          VideoErrorCode.invalid_request,
          field: 'prompt_extend',
        );
      }
      final task = seedanceTask(
        request,
        supportsOmniReferenceTaskType:
            channel.protocolOptions.supportsOmniReferenceTaskType,
      );
      return {
        'model': request.modelId,
        'prompt': request.prompt,
        'seconds': task.duration.toString(),
        'metadata': {
          'content': videoContent(request, references),
          'resolution': request.resolution,
          'ratio': task.ratio,
          if (request.audio != null) 'generate_audio': request.audio,
          'omni_reference_task_type': ?task.type,
        },
      };
    }
    if (catalogId.toLowerCase().startsWith('minimax-h3')) {
      return {
        'model': request.modelId,
        'prompt': request.prompt,
        'seconds': request.durationSeconds.toString(),
        'metadata': {
          'content': videoContent(request, references),
          'resolution': request.resolution,
          'ratio': request.ratio,
        },
      };
    }
    if (catalogId.startsWith('wan3')) {
      return {
        'model': request.modelId,
        'prompt': request.prompt,
        'seconds': request.durationSeconds.toString(),
        'metadata': {
          'input': {
            'prompt': request.prompt,
            if (references.isNotEmpty)
              'media': [
                for (final ref in references)
                  {'type': ref.role.name, 'url': ref.url},
              ],
          },
          'parameters': {
            'resolution': request.resolution,
            'ratio': request.ratio,
            'duration': request.durationSeconds,
            if (request.audio != null) 'audio': request.audio,
            if (request.promptExtend != null)
              'prompt_extend': request.promptExtend,
          },
        },
      };
    }
    if (catalogId.startsWith('vidu')) {
      final images = request.mode == VideoMode.first_last_frame
          ? [
              references
                  .singleWhere((r) => r.role == VideoInputRole.first_frame)
                  .url,
              references
                  .singleWhere((r) => r.role == VideoInputRole.last_frame)
                  .url,
            ]
          : [
              for (final ref in references.where(
                (r) => r.role.kind == VideoMediaKind.image,
              ))
                ref.url,
            ];
      return {
        'model': request.modelId,
        'prompt': request.prompt,
        'seconds': request.durationSeconds.toString(),
        'resolution': request.resolution,
        if (request.mode != VideoMode.reference && images.isNotEmpty)
          'images': images,
        'metadata': {
          'action': switch (request.mode) {
            VideoMode.text => 'text_to_video',
            VideoMode.first_frame => 'image_to_video',
            VideoMode.first_last_frame => 'first_tail_to_video',
            VideoMode.reference => 'reference_to_video',
            VideoMode.video_edit ||
            VideoMode.video_extend => throw const VideoException(
              VideoErrorCode.invalid_request,
              field: 'references',
            ),
          },
          'aspect_ratio': request.ratio,
          if (request.audio != null) 'audio': request.audio,
          if (request.mode == VideoMode.reference)
            'subjects': [
              for (var i = 0; i < references.length; i++)
                {
                  'name': 'subject_${i + 1}',
                  switch (references[i].role.kind) {
                    VideoMediaKind.image => 'images',
                    VideoMediaKind.video => 'videos',
                    VideoMediaKind.audio => throw const VideoException(
                      VideoErrorCode.invalid_request,
                      field: 'audio_reference',
                    ),
                  }: [
                    references[i].url,
                  ],
                },
            ],
        },
      };
    }
    if (catalogId.contains('grok-imagine-video')) {
      if (request.mode == VideoMode.first_last_frame ||
          references.any((r) => r.role.kind != VideoMediaKind.image) ||
          (request.mode == VideoMode.reference &&
              request.durationSeconds > 10)) {
        throw const VideoException(
          VideoErrorCode.invalid_request,
          field: 'references',
        );
      }
      return {
        'model': request.modelId,
        'prompt': request.prompt,
        'seconds': request.durationSeconds.toString(),
        'resolution': request.resolution,
        'aspect_ratio': request.ratio,
        if (request.mode == VideoMode.first_frame)
          'input_reference': references.single.url,
        if (request.mode == VideoMode.reference)
          'reference_images': [for (final ref in references) ref.url],
      };
    }
    if ((request.mode != VideoMode.text &&
            request.mode != VideoMode.first_frame) ||
        references.length > 1 ||
        references.any((ref) => ref.role != VideoInputRole.first_frame) ||
        (request.mode == VideoMode.text && references.isNotEmpty) ||
        (request.mode == VideoMode.first_frame && references.length != 1)) {
      throw const VideoException(
        VideoErrorCode.invalid_request,
        field: 'references',
      );
    }
    if (request.audio != null || request.promptExtend != null) {
      throw const VideoException(
        VideoErrorCode.invalid_request,
        field: 'audio',
      );
    }
    return {
      'model': request.modelId,
      'prompt': request.prompt,
      'seconds': request.durationSeconds.toString(),
      'size': _size(request.resolution, request.ratio),
      if (references.isNotEmpty)
        if (catalogId.startsWith('veo-'))
          'images': [references.single.url]
        else
          'input_reference': references.single.url,
      if (catalogId.startsWith('veo-'))
        'metadata': {
          'resolution': request.resolution.toLowerCase(),
          'aspectRatio': request.ratio,
        },
    };
  }

  String _size(String resolution, String ratio) {
    final height = switch (resolution.toLowerCase()) {
      '480p' => 480,
      '720p' => 720,
      '1080p' => 1080,
      '4k' => 2160,
      _ => throw const VideoException(
        VideoErrorCode.invalid_request,
        field: 'resolution',
      ),
    };
    final parts = ratio.split(':').map(int.tryParse).toList();
    if (parts.length != 2 ||
        parts.any((value) => value == null || value <= 0)) {
      throw const VideoException(
        VideoErrorCode.invalid_request,
        field: 'ratio',
      );
    }
    final a = parts[0]!, b = parts[1]!;
    final long = (height * (a > b ? a / b : b / a) / 2).round() * 2;
    return a >= b ? '${long}x$height' : '${height}x$long';
  }

  @override
  Future<VideoTaskResult> queryNative(VideoSubmission task) async {
    final expected = queryUrl(task.taskId, task.modelId);
    if (task.pollingUrl == expected) {
      return super.queryNative(task);
    }
    final root = endpoint.replace(
      path: endpoint.path.replaceFirst(RegExp(r'/v1/?$'), ''),
    );
    final id = Uri.encodeComponent(task.taskId);
    final knownPaths = {
      '/doubao/api/v3/contents/generations/tasks/$id',
      '/api/v3/contents/generations/tasks/$id',
      '/ali/api/v1/tasks/$id',
      '/api/v1/tasks/$id',
      '/v2/query/video_generation/$id',
      '/hailuo/v2/query/video_generation/$id',
      '/v1/ent/v2/tasks/$id/creations',
      '/vidu/ent/v2/tasks/$id/creations',
      '/ent/v2/tasks/$id/creations',
      '/v1/video/generations/$id',
    };
    if (!knownPaths.any(
      (path) => root.replace(path: '${root.path}$path') == task.pollingUrl,
    )) {
      throw const VideoException(VideoErrorCode.configuration_required);
    }
    // Resume an existing native receipt through the unified query; never resubmit it.
    return super.queryNative(
      VideoSubmission(
        taskId: task.taskId,
        modelId: task.modelId,
        pollingUrl: expected,
      ),
    );
  }

  @override
  VideoTaskResult decodeResult(Map<String, dynamic> json) {
    final status = json['status'] as String;
    return videoResult(
      switch (status) {
        'in_progress' => 'running',
        'completed' => 'succeeded',
        _ => status,
      },
      status == 'completed'
          ? url(
              'videos/${Uri.encodeComponent(json['id'] as String)}/content',
            ).toString()
          : null,
    );
  }

  bool _usesPublicVideoUrl(VideoSubmission task) =>
      providerType == 'api88' &&
      (task.modelId == 'happywan' || task.modelId == 'magi-2');

  @override
  VideoTaskResult decodeTaskResult(
    Map<String, dynamic> json,
    VideoSubmission task,
  ) {
    if (_usesPublicVideoUrl(task) && json['status'] == 'completed') {
      final mediaUrl = json['url'] ?? json['video_url'] ?? json['result_url'];
      if (mediaUrl is! String || Uri.tryParse(mediaUrl)?.scheme != 'https') {
        throw const FormatException('Missing HTTPS video URL');
      }
      return videoResult('succeeded', mediaUrl);
    }
    return super.decodeTaskResult(json, task);
  }

  @override
  Map<String, String> outputHeaders(Uri url, VideoSubmission task) {
    if (_usesPublicVideoUrl(task)) {
      return const {};
    }
    final expected = this.url(
      'videos/${Uri.encodeComponent(task.taskId)}/content',
    );
    if (url != expected || apiKey.trim().isEmpty) {
      throw const VideoException(VideoErrorCode.configuration_required);
    }
    return {'Authorization': 'Bearer $apiKey'};
  }

  @override
  Future<http.StreamedResponse> download(
    http.Client transport,
    Uri url,
    VideoSubmission task,
  ) async {
    if (_usesPublicVideoUrl(task)) {
      return super.download(transport, url, task);
    }
    var target = url;
    final expected = this.url(
      'videos/${Uri.encodeComponent(task.taskId)}/content',
    );
    if (target != expected) {
      throw const VideoException(VideoErrorCode.configuration_required);
    }
    for (var redirects = 0; redirects <= 5; redirects++) {
      final request = http.Request('GET', target)..followRedirects = false;
      if (redirects == 0) {
        request.headers['Authorization'] = 'Bearer $apiKey';
      }
      final response = await transport.send(request);
      if (!{301, 302, 303, 307, 308}.contains(response.statusCode)) {
        return response;
      }
      final location = response.headers['location'];
      await response.stream.drain<void>();
      if (location == null) {
        break;
      }
      target = target.resolve(location);
      if (target.scheme != 'https' ||
          target.host.isEmpty ||
          target.userInfo.isNotEmpty) {
        break;
      }
    }
    throw const VideoException(VideoErrorCode.invalid_response);
  }
}
