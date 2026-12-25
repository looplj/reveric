// 职责: 定义并严格校验代码合成引擎的配置、每帧 DrawList 与 AudioPlan 数据模型。
// 关联文件:
//   lib/shared/services/compose/js_runtime.dart
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/audio_mixer.dart
//   lib/shared/services/compose/render_orchestrator.dart

import 'dart:math' as math;

const composeMaxSourceBytes = 256 * 1024;
const composeMaxDurationFrames = 3600;
const composeMinFps = 12;
const composeMaxFps = 60;
const composeMinDimension = 160;
const composeMaxDimension = 3840;
const composeMaxOpsPerFrame = 1024;
const composeMaxAudioEvents = 2048;

class ComposeException implements Exception {
  const ComposeException(this.code, this.message, {this.details});

  final String code;
  final String message;
  final Map<String, dynamic>? details;

  @override
  String toString() => 'ComposeException($code): $message';
}

class ComposeSourceSpec {
  const ComposeSourceSpec({
    required this.key,
    this.assetId,
    this.path,
  });

  final String key;
  final String? assetId;
  final String? path;

  factory ComposeSourceSpec.fromJson(String key, Object? raw) {
    if (raw is! Map) {
      throw ComposeException(
        'invalid_script',
        'Source "$key" must be an object with asset_id or path.',
      );
    }
    final assetId = raw['asset_id'];
    final path = raw['path'];
    final hasAsset = assetId is String && assetId.trim().isNotEmpty;
    final hasPath = path is String && path.trim().isNotEmpty;
    if (hasAsset == hasPath) {
      throw ComposeException(
        'invalid_script',
        'Source "$key" must specify exactly one of asset_id or path.',
      );
    }
    return ComposeSourceSpec(
      key: key,
      assetId: hasAsset ? assetId.trim() : null,
      path: hasPath ? path.trim() : null,
    );
  }

  Map<String, dynamic> toJson() => {
    if (assetId != null) 'asset_id': assetId,
    if (path != null) 'path': path,
  };
}

class ComposeConfig {
  const ComposeConfig({
    required this.width,
    required this.height,
    required this.fps,
    required this.durationFrames,
    required this.sources,
  });

  final int width;
  final int height;
  final int fps;
  final int durationFrames;
  final Map<String, ComposeSourceSpec> sources;

  double get durationSeconds => durationFrames / fps;

  factory ComposeConfig.fromJson(Object? raw) {
    if (raw is! Map) {
      throw const ComposeException(
        'invalid_script',
        'compose() requires a config object.',
      );
    }
    final width = _reqInt(raw['width'], 'config.width');
    final height = _reqInt(raw['height'], 'config.height');
    final fps = _reqInt(raw['fps'], 'config.fps');
    final durationFrames = _reqInt(
      raw['durationFrames'],
      'config.durationFrames',
    );
    if (width < composeMinDimension ||
        width > composeMaxDimension ||
        width.isOdd ||
        height < composeMinDimension ||
        height > composeMaxDimension ||
        height.isOdd) {
      throw const ComposeException(
        'invalid_script',
        'config.width and config.height must be even integers in $composeMinDimension..$composeMaxDimension.',
      );
    }
    if (fps < composeMinFps || fps > composeMaxFps) {
      throw const ComposeException(
        'invalid_script',
        'config.fps must be an integer in $composeMinFps..$composeMaxFps.',
      );
    }
    if (durationFrames < 1 || durationFrames > composeMaxDurationFrames) {
      throw const ComposeException(
        'invalid_script',
        'config.durationFrames must be an integer in 1..$composeMaxDurationFrames.',
      );
    }
    final rawSources = raw['sources'];
    final sources = <String, ComposeSourceSpec>{};
    if (rawSources != null) {
      if (rawSources is! Map) {
        throw const ComposeException(
          'invalid_script',
          'config.sources must be an object mapping source keys to specs.',
        );
      }
      for (final entry in rawSources.entries) {
        final key = entry.key;
        if (key is! String || key.trim().isEmpty) {
          throw const ComposeException(
            'invalid_script',
            'Source keys must be non-empty strings.',
          );
        }
        sources[key] = ComposeSourceSpec.fromJson(key, entry.value);
      }
    }
    return ComposeConfig(
      width: width,
      height: height,
      fps: fps,
      durationFrames: durationFrames,
      sources: Map.unmodifiable(sources),
    );
  }

  Map<String, dynamic> toJson() => {
    'width': width,
    'height': height,
    'fps': fps,
    'duration_frames': durationFrames,
    'duration_seconds': durationSeconds,
    'sources': {
      for (final entry in sources.entries) entry.key: entry.value.toJson(),
    },
  };
}

class ComposeFramePlan {
  const ComposeFramePlan({
    required this.frame,
    required this.ops,
  });

  final int frame;
  final List<Map<String, dynamic>> ops;

  factory ComposeFramePlan.fromJson(int frame, Object? raw) {
    if (raw is! List) {
      throw ComposeException(
        'invalid_script',
        'Frame $frame draw list must be an array.',
      );
    }
    if (raw.length > composeMaxOpsPerFrame) {
      throw ComposeException(
        'resource_limit',
        'Frame $frame exceeded maximum $composeMaxOpsPerFrame draw operations.',
      );
    }
    final ops = <Map<String, dynamic>>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) {
        throw ComposeException(
          'invalid_script',
          'Frame $frame op[$i] must be an object.',
        );
      }
      final op = Map<String, dynamic>.from(item);
      final type = op['op'];
      if (type is! String || !_knownDrawOps.contains(type)) {
        throw ComposeException(
          'invalid_script',
          'Frame $frame op[$i] has unsupported op "$type".',
        );
      }
      _validateFinite(op, 'frame[$frame].op[$i]');
      ops.add(op);
    }
    return ComposeFramePlan(frame: frame, ops: List.unmodifiable(ops));
  }
}

const _knownDrawOps = <String>{
  'clear',
  'save',
  'restore',
  'translate',
  'rotate',
  'scale',
  'skew',
  'transform',
  'clipRect',
  'clipRRect',
  'clipPath',
  'saveLayer',
  'drawRect',
  'drawRRect',
  'drawOval',
  'drawLine',
  'drawPath',
  'drawText',
  'drawVideo',
  'drawImage',
  'drawShader',
  'drawParticles',
  'drawVertices',
};

class ComposeAudioPlan {
  const ComposeAudioPlan({
    required this.events,
    this.limiterDrive = 1.0,
    this.limiterCeiling = 0.96,
    this.crossfadeCut,
  });

  final List<Map<String, dynamic>> events;
  final double limiterDrive;
  final double limiterCeiling;
  final Map<String, dynamic>? crossfadeCut;

  bool get isEmpty => events.isEmpty;

  factory ComposeAudioPlan.fromJson(Object? raw) {
    if (raw == null) {
      return const ComposeAudioPlan(events: []);
    }
    if (raw is! Map) {
      throw const ComposeException(
        'invalid_script',
        'Audio plan must be an object.',
      );
    }
    final rawEvents = raw['events'];
    if (rawEvents is! List) {
      throw const ComposeException(
        'invalid_script',
        'Audio plan events must be an array.',
      );
    }
    if (rawEvents.length > composeMaxAudioEvents) {
      throw const ComposeException(
        'resource_limit',
        'Audio plan exceeded maximum $composeMaxAudioEvents events.',
      );
    }
    final events = <Map<String, dynamic>>[];
    for (var i = 0; i < rawEvents.length; i++) {
      final item = rawEvents[i];
      if (item is! Map) {
        throw ComposeException(
          'invalid_script',
          'Audio event[$i] must be an object.',
        );
      }
      final event = Map<String, dynamic>.from(item);
      final kind = event['kind'];
      if (kind is! String || !_knownAudioEvents.contains(kind)) {
        throw ComposeException(
          'invalid_script',
          'Audio event[$i] has unsupported kind "$kind".',
        );
      }
      _validateFinite(event, 'audio.events[$i]');
      events.add(event);
    }
    final limiter = raw['limiter'];
    var drive = 1.0;
    var ceiling = 0.96;
    if (limiter is Map) {
      drive = _optDouble(limiter['drive'], 1.0).clamp(0.1, 10.0);
      ceiling = _optDouble(limiter['ceiling'], 0.96).clamp(0.1, 1.0);
    }
    final cut = raw['crossfadeCut'];
    Map<String, dynamic>? parsedCut;
    if (cut is Map) {
      parsedCut = Map<String, dynamic>.from(cut);
      _validateFinite(parsedCut, 'audio.crossfadeCut');
    }
    return ComposeAudioPlan(
      events: List.unmodifiable(events),
      limiterDrive: drive,
      limiterCeiling: ceiling,
      crossfadeCut: parsedCut,
    );
  }
}

const _knownAudioEvents = <String>{
  'clip',
  'tap',
  'sweep',
  'subImpact',
  'sparkle',
  'pcm',
};

int _reqInt(Object? value, String path) {
  if (value is int) {
    return value;
  }
  if (value is double && value.isFinite && value == value.roundToDouble()) {
    return value.round();
  }
  throw ComposeException('invalid_script', '$path must be an integer.');
}

double _optDouble(Object? value, double fallback) {
  if (value is num && value.isFinite) {
    return value.toDouble();
  }
  return fallback;
}

void _validateFinite(Object? value, String path) {
  if (value is num) {
    if (!value.isFinite) {
      throw ComposeException(
        'invalid_script',
        '$path contains a non-finite number.',
      );
    }
    return;
  }
  if (value is List) {
    for (var i = 0; i < value.length; i++) {
      _validateFinite(value[i], '$path[$i]');
    }
    return;
  }
  if (value is Map) {
    for (final entry in value.entries) {
      _validateFinite(entry.value, '$path.${entry.key}');
    }
  }
}

/// 抽取指定帧集合中所有 `drawVideo` / `drawImage` 依赖的源采样点（去重并排序）。
Map<String, List<double>> collectFrameMediaRequests(
  Iterable<ComposeFramePlan> frames,
) {
  final bySource = <String, Set<int>>{};
  for (final frame in frames) {
    for (final op in frame.ops) {
      final kind = op['op'];
      if (kind != 'drawVideo' && kind != 'drawImage') {
        continue;
      }
      final source = op['source'];
      if (source is! String || source.isEmpty) {
        continue;
      }
      final timeSec = kind == 'drawImage'
          ? 0.0
          : ((op['timeSec'] as num?)?.toDouble() ?? 0.0);
      final quantizedUs = math.max(0, (timeSec * 1000000).round());
      bySource.putIfAbsent(source, () => <int>{}).add(quantizedUs);
    }
  }
  return {
    for (final entry in bySource.entries)
      entry.key: (entry.value.toList()..sort())
          .map((us) => us / 1000000.0)
          .toList(growable: false),
  };
}
