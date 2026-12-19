// 职责: 解析并缓存 OpenRouter 公开媒体目录提供的模型规格。
// 关联文件:
//   lib/shared/models/image/channels.dart
//   lib/shared/models/audio/channels.dart
//   lib/shared/models/video/channels.dart
//   lib/shared/widgets/settings/provider_config_panel.dart

import 'package:flutter/foundation.dart';

import '../services/ai/media_catalog_cache.dart';
import 'ai_provider.dart';
import 'audio/config.dart';
import 'image/config.dart';
import 'video/config.dart';
import 'video/request.dart';

const _kinds = [AiModelKind.image, AiModelKind.audio, AiModelKind.video];

final openRouterImages = <String, Map<String, ImageModelCapabilities>>{};
final openRouterAudio = <String, Map<String, OpenRouterSpeechSpec>>{};
final openRouterVideos = <String, Map<String, OpenRouterVideoSpec>>{};
final openRouterMediaModelRevision = ValueNotifier(0);

typedef OpenRouterSpeechSpec = ({
  AudioModelCapabilities capabilities,
  AudioRequestDefaults defaults,
  bool hasVoice,
});

typedef OpenRouterVideoSpec = ({
  VideoModelCapabilities capabilities,
  VideoRequestDefaults defaults,
  List<VideoMode> modes,
  int maxReferences,
});

Future<void> restoreOpenRouterMediaModels(
  Iterable<AiProvider> providers,
  MediaCatalogCache cache,
) async {
  for (final provider in providers) {
    if (provider.type != 'openrouter') {
      continue;
    }
    for (final kind in _kinds) {
      await cache.read(provider, kind.name, (models) {
        final registered = switch (kind) {
          AiModelKind.image => openRouterImages.containsKey(provider.id),
          AiModelKind.audio => openRouterAudio.containsKey(provider.id),
          AiModelKind.video => openRouterVideos.containsKey(provider.id),
          _ => false,
        };
        if (!registered) {
          _register(provider.id, kind, models);
        }
      });
    }
  }
}

Future<List<String>> cacheOpenRouterMediaModels(
  AiProvider provider,
  AiModelKind kind,
  List<dynamic> data,
  MediaCatalogCache? cache,
) async {
  final matched = _register(provider.id, kind, data);
  await cache?.write(provider, kind.name, data);
  return matched;
}

List<String> _register(
  String providerId,
  AiModelKind kind,
  List<dynamic> data,
) {
  final images = <String, ImageModelCapabilities>{};
  final audio = <String, OpenRouterSpeechSpec>{};
  final videos = <String, OpenRouterVideoSpec>{};
  final ids = <String>[];
  for (final row in data.whereType<Map<String, dynamic>>()) {
    if (row['id'] is! String || (row['id'] as String).isEmpty) {
      continue;
    }
    final id = row['id'] as String;
    switch (kind) {
      case AiModelKind.image:
        if (_image(row) case final spec?) {
          images[id] = spec;
        }
      case AiModelKind.audio:
        if (row['architecture'] case {
          'output_modalities': final List outputs,
        } when outputs.isNotEmpty && !outputs.contains('speech')) {
          continue;
        }
        if (_speech(row) case final spec?) {
          audio[id] = spec;
        }
      case AiModelKind.video:
        if (_video(row) case final spec?) {
          videos[id] = spec;
        }
      default:
        throw ArgumentError.value(kind);
    }
    ids.add(id);
  }
  switch (kind) {
    case AiModelKind.image:
      openRouterImages[providerId] = images;
    case AiModelKind.audio:
      openRouterAudio[providerId] = audio;
    case AiModelKind.video:
      openRouterVideos[providerId] = videos;
    default:
      throw ArgumentError.value(kind);
  }
  openRouterMediaModelRevision.value++;
  return ids;
}

Iterable<Map> _entries(Object? value) =>
    value is List ? value.whereType<Map>() : const [];

Set<String>? _strings(Object? value) =>
    value is List ? value.whereType<String>().toSet() : null;

Map _inputs(Map row, String type) =>
    _entries(row['input_modalities'])
            .where((entry) => entry['type'] == type)
            .firstOrNull?['supported_inputs']
        as Map? ??
    const {};

Map _parameters(Map row, String type) {
  final declared = _entries(row['output_modalities'])
      .where((entry) => entry['type'] == type)
      .firstOrNull?['supported_parameters'];
  final legacy = row['supported_parameters'];
  return declared is Map
      ? declared
      : legacy is Map
      ? legacy
      : const {};
}

Set<String>? _options(Map parameters, String field) =>
    _strings((parameters[field] as Map?)?['values']);

int? _count(Map inputs) {
  final maximum = (inputs['references'] as Map?)?['max'];
  return maximum is int && maximum >= 0 ? maximum : null;
}

ImageModelCapabilities? _image(Map row) {
  final params = _parameters(row, 'image');
  final range = params['input_references'] as Map?;
  final maxReferences = _count(_inputs(row, 'image')) ?? range?['max'] as int?;
  final ratios = _options(params, 'aspect_ratio');
  final resolutions = _options(params, 'resolution');
  if (ratios == null && resolutions == null && maxReferences == null) {
    return null;
  }
  return ImageModelCapabilities(
    ratios: ratios,
    resolutions: resolutions,
    maxReferences: maxReferences,
    unlimitedReferences: maxReferences == null ? null : false,
  );
}

OpenRouterSpeechSpec? _speech(Map row) {
  final params = _parameters(row, 'speech');
  final formats = _options(params, 'response_format');
  final format = [
    'mp3',
    'pcm',
  ].where((value) => formats?.contains(value) == true).firstOrNull;
  if (format == null) {
    return null;
  }
  final voices = _options(params, 'voice');
  final refs = {
    for (final kind in ['audio', 'image'])
      if (_count(_inputs(row, kind)) case final count?)
        kind: AudioReferenceLimits(maxCount: count),
  };
  return (
    capabilities: AudioModelCapabilities(
      voices: voices?.toList(),
      references: refs.isEmpty ? null : refs,
      supportsInstructions: params.containsKey('instructions') ? true : null,
    ),
    defaults: AudioRequestDefaults(responseFormat: ConfigValue(format)),
    hasVoice: params.containsKey('voice'),
  );
}

OpenRouterVideoSpec? _video(Map row) {
  final resolutions = _strings(row['supported_resolutions']);
  final ratios = _strings(row['supported_aspect_ratios']);
  final durations = row['supported_durations'];
  final seconds = durations is List
      ? durations.whereType<int>().where((value) => value > 0).toSet()
      : const <int>{};
  if (resolutions == null ||
      resolutions.isEmpty ||
      ratios == null ||
      ratios.isEmpty ||
      seconds.isEmpty) {
    return null;
  }
  final frameRoles = switch (_strings(row['supported_frame_images'])) {
    final frames? => {
      if (frames.contains('first_frame')) VideoInputRole.first_frame,
      if (frames.contains('last_frame')) VideoInputRole.last_frame,
    },
    null => null,
  };
  final types = _entries(row['input_modalities']).map((entry) => entry['type']);
  final references = {
    for (final kind in VideoMediaKind.values)
      if (_count(_inputs(row, kind.name)) case final count? when count > 0)
        kind: VideoReferenceLimits(maxCount: count),
  };
  final modes = [
    if (types.contains('text')) VideoMode.text,
    if (frameRoles?.contains(VideoInputRole.first_frame) == true)
      VideoMode.first_frame,
    if (frameRoles?.containsAll({
          VideoInputRole.first_frame,
          VideoInputRole.last_frame,
        }) ==
        true)
      VideoMode.first_last_frame,
    if (references.isNotEmpty) VideoMode.reference,
  ];
  if (modes.isEmpty) {
    return null;
  }
  return (
    capabilities: VideoModelCapabilities(
      resolutions: resolutions,
      ratios: ratios,
      durations: seconds,
      frameRoles: frameRoles,
      references: references.isEmpty ? null : references,
    ),
    defaults: VideoRequestDefaults(
      audio: row['generate_audio'] == true ? const ConfigValue(true) : null,
    ),
    modes: modes,
    maxReferences: references.values.fold<int>(
      0,
      (total, limits) => total + limits.maxCount,
    ),
  );
}
