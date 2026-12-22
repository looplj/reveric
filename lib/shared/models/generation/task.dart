// 职责: 定义生成任务类型、公共状态与图片/视频的不可变请求快照。
// 关联文件:
//   lib/shared/database/app_database.dart
//   lib/shared/database/type_converters.dart
//   lib/shared/models/production/image_request.dart
//   lib/shared/models/video/request.dart
import '../production/image_request.dart';
import '../audio/request.dart';
import '../video/request.dart';
import '../video/config.dart';

enum GenerationKind { image, video, audio, transcription }

enum GenerationTaskStatus {
  prepared,
  uploading,
  submitting,
  submission_unknown,
  running,
  saving,
  action_required,
  reconciliation_required,
  completed,
  failed,
  cancelled,
  expired;

  bool get isTerminal =>
      const {completed, failed, cancelled, expired}.contains(this);
}

sealed class GenerationRequest {
  const GenerationRequest();
  GenerationKind get kind;
  String get modelId;
  Map<String, dynamic> toJson();

  factory GenerationRequest.fromJson(Map<String, dynamic> json) {
    if (json['version'] != 1) {
      throw const FormatException('Unsupported generation request');
    }
    final request = json['request'] as Map<String, dynamic>;
    return switch (GenerationKind.values.byName(json['kind'] as String)) {
      GenerationKind.transcription => TranscriptionGenerationRequest.fromJson(
        request,
      ),
      GenerationKind.audio => AudioGenerationRequest(
        AudioRequest.fromJson(request),
      ),
      GenerationKind.image => ImageGenerationRequest(
        ProductionImageRequest.fromJson(request),
      ),
      GenerationKind.video => VideoGenerationRequest(
        VideoRequest.fromJson(request),
        capabilities: json['capabilities'] == null
            ? null
            : VideoModelCapabilities.fromJson(
                json['capabilities'] as Map<String, dynamic>,
              ),
        requestDefaults: json['requestDefaults'] as Map<String, dynamic>?,
        inputs: (json['inputs'] as List)
            .map((value) => VideoInput.fromJson(value as Map<String, dynamic>))
            .toList(),
      ),
    };
  }
}

final class ImageGenerationRequest extends GenerationRequest {
  const ImageGenerationRequest(this.request);
  final ProductionImageRequest request;
  @override
  GenerationKind get kind => GenerationKind.image;
  @override
  String get modelId => request.modelId;
  @override
  Map<String, dynamic> toJson() => {
    'version': 1,
    'kind': kind.name,
    'request': request.toJson(),
  };
}

final class VideoGenerationRequest extends GenerationRequest {
  VideoGenerationRequest(
    this.request, {
    List<VideoInput> inputs = const [],
    this.capabilities,
    this.requestDefaults,
  }) : inputs = List.unmodifiable(inputs);
  final VideoRequest request;
  final List<VideoInput> inputs;
  final VideoModelCapabilities? capabilities;
  final Map<String, dynamic>? requestDefaults;
  @override
  GenerationKind get kind => GenerationKind.video;
  @override
  String get modelId => request.modelId;
  @override
  Map<String, dynamic> toJson() => {
    'version': 1,
    'kind': kind.name,
    'request': request.toJson(),
    'inputs': inputs.map((input) => input.toJson()).toList(),
    if (capabilities != null) 'capabilities': capabilities!.toJson(),
    'requestDefaults': ?requestDefaults,
  };
}

final class AudioGenerationRequest extends GenerationRequest {
  const AudioGenerationRequest(this.request);
  final AudioRequest request;
  @override
  GenerationKind get kind => GenerationKind.audio;
  @override
  String get modelId => request.modelId;
  @override
  Map<String, dynamic> toJson() => {
    'version': 1,
    'kind': kind.name,
    'request': request.toJson(),
  };
}

final class TranscriptionGenerationRequest extends GenerationRequest {
  const TranscriptionGenerationRequest({
    required this.modelId,
    required this.assetId,
    required this.audioOffsetUs,
    required this.channelFingerprint,
    this.nodeId,
    this.canvasId,
    this.episodeId,
    this.assetVersion,
  });

  @override
  GenerationKind get kind => GenerationKind.transcription;
  @override
  final String modelId;
  final String assetId;
  final String? nodeId;

  /// 旧回执只有节点和素材 ID，新任务同时固定发起画布、集和素材版本。
  final String? canvasId, episodeId, assetVersion;
  final int audioOffsetUs;
  final String channelFingerprint;

  factory TranscriptionGenerationRequest.fromJson(Map<String, dynamic> json) =>
      TranscriptionGenerationRequest(
        modelId: json['model_id'] as String,
        assetId: json['asset_id'] as String,
        nodeId: json['node_id'] as String?,
        canvasId: json['canvas_id'] as String?,
        episodeId: json['episode_id'] as String?,
        assetVersion: json['asset_version'] as String?,
        audioOffsetUs: json['audio_offset_us'] as int,
        channelFingerprint: json['channel_fingerprint'] as String,
      );

  @override
  Map<String, dynamic> toJson() => {
    'version': 1,
    'kind': kind.name,
    'request': {
      'model_id': modelId,
      'asset_id': assetId,
      'node_id': ?nodeId,
      'canvas_id': ?canvasId,
      'episode_id': ?episodeId,
      'asset_version': ?assetVersion,
      'audio_offset_us': audioOffsetUs,
      'channel_fingerprint': channelFingerprint,
    },
  };
}

/// 一张候选图当前的保存阶段；入库后只保留资产身份。
class ImageTaskOutput {
  const ImageTaskOutput({this.url, this.path, this.hash, this.assetId});
  final String? url;
  final String? path;
  final String? hash;
  final String? assetId;
  Map<String, dynamic> toJson() => {
    if (url != null) 'url': url,
    if (path != null) 'path': path,
    if (hash != null) 'hash': hash,
    if (assetId != null) 'asset_id': assetId,
  };
  factory ImageTaskOutput.fromJson(Map<String, dynamic> json) {
    final output = ImageTaskOutput(
      url: json['url'] as String?,
      path: json['path'] as String?,
      hash: json['hash'] as String?,
      assetId: json['asset_id'] as String?,
    );
    final stages = [
      output.assetId,
      output.path,
      output.url,
    ].where((value) => value != null).length;
    if (stages != 1 ||
        (output.path == null) != (output.hash == null) ||
        [
          output.assetId,
          output.path,
          output.hash,
          output.url,
        ].whereType<String>().any((value) => value.trim().isEmpty)) {
      throw const FormatException('Invalid image output');
    }
    return output;
  }
}

class ImageTaskOutputs {
  ImageTaskOutputs(Iterable<ImageTaskOutput> items)
    : items = List.unmodifiable(items) {
    if (this.items.isEmpty) {
      throw const FormatException('Empty image outputs');
    }
  }
  final List<ImageTaskOutput> items;
  Map<String, dynamic> toJson() => {
    'version': 1,
    'items': items.map((item) => item.toJson()).toList(),
  };
  factory ImageTaskOutputs.fromJson(Map<String, dynamic> json) {
    if (json['version'] != 1) {
      throw const FormatException('Unsupported image outputs');
    }
    return ImageTaskOutputs(
      (json['items'] as List).map(
        (item) => ImageTaskOutput.fromJson(item as Map<String, dynamic>),
      ),
    );
  }
}
