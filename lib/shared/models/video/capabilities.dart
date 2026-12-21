// 职责: 在收费提交前按实例声明或任务快照校验视频模型的模式、规格和参考媒体限制。
// 关联文件:
//   lib/shared/models/video/catalog.dart
//   lib/shared/models/video/request.dart
//   lib/shared/models/video/task_result.dart
//   lib/shared/services/ai/video/client.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json

import '../../localization/locale_keys.dart';
import 'catalog.dart';
import '../ai_provider.dart';
import '../provider_model.dart';
import 'channels.dart';
import 'request.dart';
import 'task_result.dart';

/// 编辑源视频的时长窗口。目录里的参考视频最短 2 秒，编辑另有这条下限。
const videoEditSourceMinDurationMs = 5000;
const videoEditSourceMaxDurationMs = 15000;

/// 探测时长经常比标称时长短几十毫秒。刚好 5 秒或 15 秒的成片仍可编辑。
const videoEditDurationSlackMs = 100;

bool videoEditSourceDurationAllowed(int durationMs) =>
    durationMs >= videoEditSourceMinDurationMs - videoEditDurationSlackMs &&
    durationMs <= videoEditSourceMaxDurationMs + videoEditDurationSlackMs;

/// 共享画布预检与上传前校验。按参考规格编辑时，单独检查更严格的源片门槛。
String? videoEditSourceDurationError(
  VideoModelCapabilities model,
  int durationMs,
) {
  final minimum = model.minEditSourceDurationMs;
  if (minimum != null) {
    final maximum = model.references[VideoMediaKind.video]?.maxDurationMs;
    if (durationMs < minimum || (maximum != null && durationMs > maximum)) {
      return LocaleKeys.productionVideoEditSeedanceDuration;
    }
  } else if (!model.editUsesReferenceVideoLimits &&
      !videoEditSourceDurationAllowed(durationMs)) {
    return LocaleKeys.productionVideoEditDuration;
  }
  return null;
}

/// 按渠道声明或任务快照校验视频参数和参考素材。
class VideoCapabilities {
  const VideoCapabilities(this.providerType, {this.providerId})
    : _provider = null,
      _snapshot = null,
      _defaults = null;
  VideoCapabilities.forProvider(
    AiProvider provider, {
    VideoModelCapabilities? capabilities,
    this._defaults,
  }) : providerType = provider.type,
       providerId = provider.id,
       _provider = provider,
       _snapshot = capabilities;
  final String providerType;
  final String? providerId;
  final AiProvider? _provider;
  final VideoModelCapabilities? _snapshot;
  final VideoRequestDefaults? _defaults;
  VideoModelSpec? _model(String id) {
    if (_snapshot case final caps?) {
      return (
        capabilities: caps,
        requestDefaults: _defaults ?? const VideoRequestDefaults(),
        rawDefaults: _defaults?.toJson() ?? {},
      );
    }
    if (_provider case final provider?) {
      return resolveVideoModel(provider, id);
    }
    final channel = lookupVideoChannelModel(
      providerType,
      id,
      providerId: providerId,
    );
    return channel == null
        ? null
        : (
            capabilities: channel.capabilities,
            requestDefaults: channel.requestDefaults,
            rawDefaults: channel.requestDefaults.toJson(),
          );
  }

  static const ratios = videoRatios;

  /// 校验无需读取媒体文件的参数，供编辑器与提交前校验共用。
  void validateParameters(VideoRequest request, List<VideoInputRole> roles) {
    final channel = _model(request.modelId);
    if (channel == null) {
      if (requiresVideoModelMapping(providerType)) {
        throw const VideoException(
          VideoErrorCode.configuration_required,
          field: 'model',
        );
      }
      _check(request.prompt.trim().isNotEmpty, 'prompt');
      _check(!roles.contains(VideoInputRole.middle_frame), 'references');
      _check(!request.mode.usesSourceVideo, 'references');
      return;
    }
    _validateParameters(channel, request, roles);
  }

  void _validateParameters(
    VideoModelSpec channel,
    VideoRequest request,
    List<VideoInputRole> roles,
  ) {
    final model = channel.capabilities;
    _check(model.modes.contains(request.mode), 'references');
    _check(request.prompt.trim().isNotEmpty, 'prompt');
    if (model.maxPromptCharacters != null) {
      _check(
        request.prompt.runes.length <= model.maxPromptCharacters!,
        'prompt',
      );
    }
    _check(channel.resolutions.contains(request.resolution), 'resolution');
    if (request.mode != VideoMode.video_edit) {
      _check(
        channel
            .durationsForResolution(request.resolution)
            .contains(request.durationSeconds),
        'duration',
      );
      _check(channel.ratios.contains(request.ratio), 'ratio');
    }
    _check(
      roles
          .where(
            (r) =>
                r == VideoInputRole.first_frame ||
                r == VideoInputRole.last_frame ||
                r == VideoInputRole.middle_frame,
          )
          .every(channel.frameRoles.contains),
      'references',
    );
    final middleCount = roles
        .where((r) => r == VideoInputRole.middle_frame)
        .length;
    _check(middleCount <= model.maxMiddleFrames, 'middle_frame_count');
    _check((request.audio != null) == channel.requiresAudio, 'audio');
    _check(
      (request.promptExtend != null) == channel.requiresPromptExtend,
      'prompt_extend',
    );
    switch (request.mode) {
      case VideoMode.text:
        _check(roles.isEmpty, 'references');
        _check(
          channel.supportsAdaptiveTextRatio || request.ratio != 'adaptive',
          'ratio',
        );
      case VideoMode.first_frame:
        _check(
          roles.length == 1 && roles.single == VideoInputRole.first_frame,
          'references',
        );
        _check(
          !channel.capabilities.framesRequireAdaptiveRatio ||
              request.ratio == 'adaptive',
          'ratio',
        );
      case VideoMode.first_last_frame:
        _check(
          (middleCount > 0 &&
                  roles.every(channel.frameRoles.contains) &&
                  roles.where((r) => r == VideoInputRole.first_frame).length ==
                      1 &&
                  roles.where((r) => r == VideoInputRole.last_frame).length <=
                      1) ||
              (roles.length == 2 &&
                  roles.toSet().containsAll({
                    VideoInputRole.first_frame,
                    VideoInputRole.last_frame,
                  })) ||
              (model.supportsLastFrameOnly &&
                  roles.length == 1 &&
                  roles.single == VideoInputRole.last_frame),
          'references',
        );
        _check(
          !channel.capabilities.framesRequireAdaptiveRatio ||
              request.ratio == 'adaptive',
          'ratio',
        );
      case VideoMode.video_edit || VideoMode.video_extend:
        final extending = request.mode == VideoMode.video_extend;
        final allowOtherReferences =
            !extending || model.supportsExtensionReferences;
        _check(
          roles
                      .where((role) => role == VideoInputRole.reference_video)
                      .length ==
                  1 &&
              roles.every(
                (role) =>
                    role == VideoInputRole.reference_video ||
                    (allowOtherReferences &&
                        (role == VideoInputRole.reference_image ||
                            role == VideoInputRole.reference_audio)),
              ),
          'references',
        );
        if (extending) {
          _check(request.ratio == 'adaptive', 'ratio');
        }
      case VideoMode.reference:
        _check(
          channel.capabilities.modes.contains(VideoMode.reference),
          'references',
        );
        _check(
          roles.isNotEmpty &&
              !roles.contains(VideoInputRole.first_frame) &&
              !roles.contains(VideoInputRole.last_frame) &&
              !roles.contains(VideoInputRole.middle_frame),
          'references',
        );
        _check(
          model.supportsAudioOnlyReference ||
              roles.any((role) => role.kind != VideoMediaKind.audio),
          'audio_reference',
        );
    }
    for (final kind in VideoMediaKind.values) {
      _check(
        roles.where((role) => role.kind == kind).length <=
            (model.references[kind]?.maxCount ?? 0),
        '${kind.name}_count',
      );
    }
    _check(roles.length <= model.maxReferences, 'reference_count');
  }

  void validate(VideoRequest request, List<VideoReference> references) {
    for (final ref in references) {
      if (providerType == 'purefox_media' && isPurefoxUploadKey(ref.url)) {
        continue;
      }
      if (ref.url.startsWith('data:')) {
        _check(
          isVideoInlineReference(ref, allowVideo: providerType == 'compshare'),
          'reference_url',
        );
      } else if (ref.url.startsWith('mm_file://')) {
        _check(
          providerType == 'metaso' && ref.url.length > 'mm_file://'.length,
          'reference_url',
        );
      } else {
        final uri = Uri.tryParse(ref.url);
        _check(
          uri != null &&
              (uri.scheme == 'http' ||
                  uri.scheme == 'https' ||
                  (uri.scheme == 'asset' && providerType != 'compshare')) &&
              uri.host.isNotEmpty &&
              uri.userInfo.isEmpty,
          'reference_url',
        );
      }
    }
    validateLocal(request, references);
  }

  /// 上传之前只校验本地媒体属性，不要求已有远端地址。
  void validateLocal(VideoRequest request, List<VideoReference> references) {
    if (providerType == 'purefox_media') {
      for (final ref in references) {
        final limit = switch (ref.role.kind) {
          VideoMediaKind.image => 20,
          VideoMediaKind.audio => 25,
          VideoMediaKind.video => 64,
        };
        _check(
          ref.fileSize > 0 && ref.fileSize <= limit * 1024 * 1024,
          'file_size',
        );
      }

      _check(
        references.fold<int>(0, (sum, ref) => sum + ref.fileSize) <=
            128 * 1024 * 1024,
        'file_size',
      );
    }
    final channel = _model(request.modelId);
    if (channel == null) {
      validateParameters(request, references.map((r) => r.role).toList());
      return;
    }
    final model = channel.capabilities;
    final fixedEditWindow =
        request.mode == VideoMode.video_edit &&
        !model.editUsesReferenceVideoLimits;
    final roles = references.map((r) => r.role).toList();
    _validateParameters(channel, request, roles);
    final durations = <VideoMediaKind, int>{};
    final sizes = <VideoMediaKind, int>{};
    for (final ref in references) {
      final kind = ref.role.kind;
      final limits = model.references[kind]!;
      sizes[kind] = (sizes[kind] ?? 0) + ref.fileSize;
      final info = ref.mediaInfo;
      final maxBytes = limits.maxSizeMb == null
          ? null
          : limits.maxSizeMb! * 1024 * 1024;
      _check(
        ref.fileSize > 0 &&
            (maxBytes == null ||
                (limits.exclusiveMaxSize
                    ? ref.fileSize < maxBytes
                    : ref.fileSize <= maxBytes)),
        'file_size',
      );
      _check(
        limits.mimeTypes == null || limits.mimeTypes!.contains(ref.mimeType),
        'mime_type',
      );
      if (kind != VideoMediaKind.audio) {
        final width = info.width ?? 0;
        final height = info.height ?? 0;
        _check(
          _within(width, limits.minDimension, limits.maxDimension) &&
              _within(height, limits.minDimension, limits.maxDimension),
          'dimensions',
        );
        _check(
          _within(width / height, limits.minRatio, limits.maxRatio),
          'input_ratio',
        );
        _check(
          _within(width * height, limits.minPixels, limits.maxPixels),
          'dimensions',
        );
      }
      if (kind != VideoMediaKind.image) {
        final duration = info.durationMs ?? 0;
        if (request.mode == VideoMode.video_edit &&
            kind == VideoMediaKind.video) {
          if (videoEditSourceDurationError(model, duration) case final key?) {
            throw VideoException(
              VideoErrorCode.invalid_request,
              field: 'input_duration',
              messageKey: key,
            );
          }
        }
        if (!fixedEditWindow || kind != VideoMediaKind.video) {
          _check(
            _within(duration, limits.minDurationMs, limits.maxDurationMs),
            'input_duration',
          );
        }
        durations[kind] = (durations[kind] ?? 0) + duration;
        if (kind == VideoMediaKind.video) {
          final fps = info.frameRate ?? 0;
          _check(
            fps.isFinite &&
                _within(fps, limits.minFrameRate, limits.maxFrameRate),
            'frame_rate',
          );
        }
      }
    }
    for (final kind in VideoMediaKind.values) {
      final limits = model.references[kind];
      if (limits == null) {
        continue;
      }
      final maxBytes = limits.maxTotalSizeMb;
      if (maxBytes != null) {
        final total = sizes[kind] ?? 0;
        _check(
          limits.exclusiveMaxSize
              ? total < maxBytes * 1024 * 1024
              : total <= maxBytes * 1024 * 1024,
          '${kind.name}_size',
        );
      }
      final totalMax = limits.maxTotalDurationMs;
      _check(
        _within(
          durations[kind] ?? 0,
          durations.containsKey(kind) ? limits.minTotalDurationMs : null,
          fixedEditWindow && kind == VideoMediaKind.video && totalMax != null
              ? totalMax + videoEditDurationSlackMs
              : totalMax,
        ),
        '${kind.name}_duration',
      );
    }
    if (model.maxInputOutputDurationMs != null &&
        durations.containsKey(VideoMediaKind.video)) {
      _check(
        durations[VideoMediaKind.video]! + request.durationSeconds * 1000 <=
            model.maxInputOutputDurationMs!,
        'total_duration',
      );
    }
  }

  static bool _within(num value, num? min, num? max) =>
      (min == null || value >= min) && (max == null || value <= max);

  static void _check(bool condition, String field) {
    if (!condition) {
      throw VideoException(VideoErrorCode.invalid_request, field: field);
    }
  }
}
