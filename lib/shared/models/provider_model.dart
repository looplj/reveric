// 职责: 按供应商实例解析图片和视频能力，隔离插件声明与内置渠道目录。
// 关联文件:
//   lib/shared/models/ai_provider.dart
//   lib/shared/models/image/channels.dart
//   lib/shared/models/video/channels.dart
//   lib/shared/models/plugin/provider_registry.dart
import 'ai_provider.dart';
import 'image/channels.dart';
import 'video/channels.dart';
import 'video/config.dart';
import 'video/request.dart';
import 'plugin/provider_registry.dart';

typedef ImageModelSpec = ({
  ImageModelCapabilities capabilities,
  ImageRequestDefaults requestDefaults,
  Map<String, dynamic> rawDefaults,
});
typedef VideoModelSpec = ({
  VideoModelCapabilities capabilities,
  VideoRequestDefaults requestDefaults,
  Map<String, dynamic> rawDefaults,
});

ImageModelSpec? resolveImageModel(AiProvider provider, String? modelId) {
  if (modelId == null) {
    return null;
  }
  if (provider.isComfy) {
    final workflow = provider.providerConfig.workflows[modelId];
    if (workflow == null || workflow.video || !workflow.valid) {
      return null;
    }
    return (
      capabilities: workflow.imageCapabilities,
      requestDefaults: const ImageRequestDefaults(),
      rawDefaults: workflow.defaults,
    );
  }
  if (provider.isPluginProvider) {
    final model = pluginProviderModels.find(
      provider,
      AiModelKind.image,
      modelId,
    );
    return model == null
        ? null
        : (
            capabilities: model.image!,
            requestDefaults: model.imageDefaults,
            rawDefaults: model.requestDefaults,
          );
  }
  final channel = lookupProviderImageChannel(provider, modelId);
  return channel == null
      ? null
      : (
          capabilities: channel.capabilities,
          requestDefaults: channel.requestDefaults,
          rawDefaults: channel.requestDefaults.toJson(),
        );
}

VideoModelSpec? resolveVideoModel(AiProvider provider, String? modelId) {
  if (modelId == null) {
    return null;
  }
  if (provider.isComfy) {
    final workflow = provider.providerConfig.workflows[modelId];
    if (workflow == null || !workflow.video || !workflow.valid) {
      return null;
    }
    return (
      capabilities: workflow.videoCapabilities,
      requestDefaults: workflow.videoDefaults,
      rawDefaults: workflow.defaults,
    );
  }
  if (provider.isPluginProvider) {
    final model = pluginProviderModels.find(
      provider,
      AiModelKind.video,
      modelId,
    );
    return model == null
        ? null
        : (
            capabilities: model.video!,
            requestDefaults: model.videoDefaults,
            rawDefaults: model.requestDefaults,
          );
  }
  final channel = lookupVideoChannelModel(
    provider.type,
    modelId,
    providerId: provider.id,
  );
  return channel == null
      ? null
      : (
          capabilities: channel.capabilities,
          requestDefaults: channel.requestDefaults,
          rawDefaults: channel.requestDefaults.toJson(),
        );
}

// New API 的 /v1/videos 由各任务插件分别解析，参考素材和音频字段没有统一格式。
// 只有匹配到渠道型号或别名才能选择编码方式，不能按名称前缀猜测未知型号的协议。
bool requiresVideoModelMapping(String type) =>
    type == 'comfyui' ||
    type == 'apibar' ||
    type.startsWith('plugin:') ||
    aiProviderTypeConfigFor(type)?.videoProtocol == VideoProtocol.new_api_video;

/// 自定义型号只在通用请求能表达音频开关时提供选择。未设置时交给服务端决定。
bool supportsUnlistedVideoAudio(AiProvider provider) =>
    switch (provider.typeConfig.videoProtocol) {
      VideoProtocol.ark_video ||
      VideoProtocol.tokendance_video ||
      VideoProtocol.modelgo_video ||
      VideoProtocol.wan_video ||
      VideoProtocol.openrouter_video ||
      VideoProtocol.atlascloud_video ||
      VideoProtocol.bach_video => true,
      VideoProtocol.minimax_video_v2 => provider.type == 'compshare',
      _ => false,
    };

/// 仅供编辑和参数提示。提交校验和任务快照只使用已登记的能力。
VideoModelSpec? videoModelOptions(AiProvider provider, String? modelId) {
  if (modelId == null ||
      modelId.trim().isEmpty ||
      !provider.supportsModelKind(AiModelKind.video)) {
    return null;
  }
  final spec = resolveVideoModel(provider, modelId);
  if (spec != null || requiresVideoModelMapping(provider.type)) {
    return spec;
  }
  final protocol = provider.typeConfig.videoProtocol;
  final uppercase =
      protocol == VideoProtocol.wan_video ||
      protocol == VideoProtocol.minimax_video_v2;
  return (
    capabilities: VideoModelCapabilities(
      resolutions: uppercase
          ? const {'720P', '480P', '1080P', '4K'}
          : const {'720p', '480p', '1080p', '4k'},
      ratios: const {'16:9', '9:16', '1:1', '4:3', '3:4', '21:9'},
      durations: _videoDurationChoices,
      references: const {
        VideoMediaKind.image: VideoReferenceLimits(),
        VideoMediaKind.video: VideoReferenceLimits(),
        VideoMediaKind.audio: VideoReferenceLimits(),
      },
    ),
    requestDefaults: const VideoRequestDefaults(),
    rawDefaults: const <String, dynamic>{},
  );
}

final _videoDurationChoices = Set<int>.unmodifiable([
  for (var seconds = 1; seconds <= 60; seconds++) seconds,
]);

extension VideoModelSpecOptions on VideoModelSpec {
  Set<String> get resolutions => capabilities.resolutions;
  Set<String> get ratios => capabilities.ratios;
  Set<int> get durations => capabilities.durations;
  Set<VideoInputRole> get frameRoles => capabilities.frameRoles;
  bool get requiresAudio => requestDefaults.audio != null;
  bool get requiresPromptExtend => requestDefaults.promptExtend != null;
  bool get supportsAdaptiveTextRatio =>
      capabilities.supportsAdaptiveTextRatio && ratios.contains('adaptive');
  Map<String, int> get maxDurationByResolution =>
      capabilities.maxDurationByResolution;
  Set<int> durationsForResolution(String resolution) {
    final maximum = maxDurationByResolution[resolution];
    return maximum == null
        ? durations
        : durations.where((value) => value <= maximum).toSet();
  }

  int get minDurationSeconds => durations.reduce((a, b) => a < b ? a : b);
  int get maxDurationSeconds => durations.reduce((a, b) => a > b ? a : b);
}
