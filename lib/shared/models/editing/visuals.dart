// 职责: 约束剪辑工程的脚本引用、转场窗口、调色和文字属性。
// 关联文件:
//   lib/shared/models/editing/document.dart
//   lib/shared/services/editing/agent_commands.dart
part of 'document.dart';

void _require(bool ok, String message) {
  if (!ok) {
    throw FormatException(message);
  }
}

Map<String, dynamic> _fields(Object? value, [Set<String>? allowed]) {
  if (value is! Map) {
    throw const FormatException('Expected object');
  }
  final map = Map<String, dynamic>.from(value);
  if (allowed != null) {
    final unknown = map.keys.toSet().difference(allowed);
    _require(unknown.isEmpty, 'Unknown fields: ${unknown.join(', ')}');
  }
  return map;
}

Map<String, double> _numbers(Object? value) => Map.unmodifiable(
  _fields(value ?? const {}).map((k, v) => MapEntry(k, (v as num).toDouble())),
);

List<double> _vector(Object? value) =>
    List.unmodifiable((value as List).map((v) => (v as num).toDouble()));

class EditingComposeRef {
  const EditingComposeRef({
    required this.composeId,
    required this.revision,
    this.params = const {},
    this.enabled = true,
    this.keyframes = const {},
  });
  final String composeId;

  /// null 表示跟随最新版本。导出时固定本次使用的版本。
  final int? revision;
  final Map<String, dynamic> params;
  final bool enabled;
  final Map<String, List<EditingKeyframe>> keyframes;
  Map<String, dynamic> paramsAt(int frame) => keyframes.isEmpty
      ? params
      : {
          ...params,
          for (final entry in keyframes.entries)
            entry.key: EditingKeyframe.sample(entry.value, frame),
        };
  EditingComposeRef copyWith({
    Map<String, dynamic>? params,
    bool? enabled,
    Object? revision = _keepOrigin,
    Map<String, List<EditingKeyframe>>? keyframes,
  }) => EditingComposeRef(
    composeId: composeId,
    revision: identical(revision, _keepOrigin)
        ? this.revision
        : revision as int?,
    params: params ?? this.params,
    enabled: enabled ?? this.enabled,
    keyframes: keyframes ?? this.keyframes,
  );
  Map<String, dynamic> toJson() => {
    'compose_id': composeId,
    'revision': revision ?? 'latest',
    'params': params,
    'enabled': enabled,
    if (keyframes.isNotEmpty) 'keyframes': EditingKeyframe.encode(keyframes),
  };
  factory EditingComposeRef.fromJson(Object? raw) {
    final j = _fields(raw, {
      'compose_id',
      'revision',
      'params',
      'enabled',
      'keyframes',
    });
    final r = j['revision'];
    _require(
      r == 'latest' || (r is int && r > 0),
      'revision must be a positive integer or latest',
    );
    final id = j['compose_id'];
    _require(id is String && id.isNotEmpty, 'Missing compose_id');
    return EditingComposeRef(
      composeId: id as String,
      revision: r == 'latest' ? null : r as int,
      params: Map.unmodifiable(_fields(j['params'] ?? const {})),
      enabled: j['enabled'] as bool? ?? true,
      keyframes: EditingKeyframe.decode(j['keyframes']),
    );
  }
  void validate(int duration) {
    _require(
      composeId.isNotEmpty && (revision == null || revision! > 0),
      'Invalid Compose reference',
    );
    EditingKeyframe.validate(keyframes, duration, parameters: true);
  }
}

class EditingRangeEffect {
  const EditingRangeEffect({
    required this.id,
    required this.startFrame,
    required this.durationFrames,
    required this.compose,
  });
  final String id;
  final int startFrame, durationFrames;
  final EditingComposeRef compose;
  int get endFrame => startFrame + durationFrames;
  Map<String, dynamic> toJson() => {
    'id': id,
    'start_frame': startFrame,
    'duration_frames': durationFrames,
    'compose': compose.toJson(),
  };
  factory EditingRangeEffect.fromJson(Map<String, dynamic> j) =>
      EditingRangeEffect(
        id: j['id'] as String,
        startFrame: j['start_frame'] as int,
        durationFrames: j['duration_frames'] as int,
        compose: EditingComposeRef.fromJson(j['compose']),
      );
}

class EditingMarker {
  const EditingMarker({
    required this.frame,
    this.label = '',
    this.kind = 'marker',
  });
  final int frame;
  final String label, kind;
  Map<String, dynamic> toJson() => {
    'frame': frame,
    'label': label,
    'kind': kind,
  };
  factory EditingMarker.fromJson(Object? raw) {
    final j = _fields(raw, {'frame', 'label', 'kind'});
    return EditingMarker(
      frame: j['frame'] as int,
      label: j['label'] as String? ?? '',
      kind: j['kind'] as String? ?? 'marker',
    );
  }
}

class EditingTransition {
  const EditingTransition({
    required this.id,
    required this.trackId,
    required this.fromClipId,
    required this.toClipId,
    required this.type,
    required this.durationFrames,
    required this.timeMode,
    this.easing = 'linear',
    this.direction,
    this.focus,
    this.params = const {},
    this.effects = const {},
    this.audioCrossfade = false,
    this.compose,
  });
  final String id, trackId, fromClipId, toClipId, type, timeMode;
  final int durationFrames;
  final Object easing;
  final String? direction;
  final List<double>? focus;
  final Map<String, dynamic> params;
  final Map<String, double> effects;
  final bool audioCrossfade;
  final EditingComposeRef? compose;
  int get overlapFrames => timeMode == 'overlap' ? durationFrames : 0;
  int startAt(EditingClip to) =>
      to.startFrame - (timeMode == 'overlap' ? 0 : durationFrames ~/ 2);
  static const types = {
    'spin',
    'tunnel',
    'swirl',
    'ripple',
    'stretch',
    'cube',
    'flip',
    'split',
    'shutter',
    'lumaDissolve',
    'iris',
    'filmBurn',
    'inkSpread',
    'paperTear',
    'brushReveal',
    'particleDissolve',
    'fade',
    'wipe',
    'mask',
    'whipPan',
    'push',
    'zoom',
    'matchZoom',
    'glitch',
    'lightLeak',
    'defocus',
    'flashWhite',
    'flashBlack',
    'dipColor',
    'zoomIn',
    'zoomOut',
    'radialBlur',
    'impact',
    'rgbSplit',
    'compose',
  };
  static const options = {
    'type',
    'duration_frames',
    'time_mode',
    'easing',
    'direction',
    'focus',
    'params',
    'effects',
    'audio_crossfade',
    'compose',
  };
  Map<String, dynamic> toJson() => {
    'id': id,
    'track_id': trackId,
    'from_clip_id': fromClipId,
    'to_clip_id': toClipId,
    'type': type,
    'duration_frames': durationFrames,
    'time_mode': timeMode,
    'easing': easing,
    if (direction != null) 'direction': direction,
    if (focus != null) 'focus': focus,
    'params': params,
    'effects': effects,
    'audio_crossfade': audioCrossfade,
    if (compose != null) 'compose': compose!.toJson(),
  };
  factory EditingTransition.fromJson(Map<String, dynamic> j) =>
      EditingTransition(
        id: j['id'] as String,
        trackId: j['track_id'] as String,
        fromClipId: j['from_clip_id'] as String,
        toClipId: j['to_clip_id'] as String,
        type: j['type'] as String,
        durationFrames: j['duration_frames'] as int,
        timeMode: j['time_mode'] as String,
        easing: j['easing'] ?? 'linear',
        direction: j['direction'] as String?,
        focus: j['focus'] == null ? null : _vector(j['focus']),
        params: Map.unmodifiable(_fields(j['params'] ?? const {})),
        effects: _numbers(j['effects']),
        audioCrossfade: j['audio_crossfade'] as bool? ?? false,
        compose: j['compose'] == null
            ? null
            : EditingComposeRef.fromJson(j['compose']),
      );
  void validate(EditingClip from, EditingClip to, int fps) {
    _require(
      types.contains(type) && (type == 'compose') == (compose != null),
      'Invalid transition type: $type',
    );
    _require(
      compose == null || effects.isEmpty,
      'Set custom transition effects in compose.params',
    );
    _require(
      const {'handles', 'freeze', 'overlap'}.contains(timeMode),
      'Specify time_mode: handles, freeze, or overlap',
    );
    _require(
      id.isNotEmpty && durationFrames >= 2,
      'Transition requires at least 2 frames',
    );
    _require(
      from.content is EditingVideoContent &&
          to.content is EditingVideoContent &&
          from.trackId == trackId &&
          to.trackId == trackId &&
          from.endFrame == to.startFrame + overlapFrames,
      'Transition must join adjacent video clips',
    );
    final start = startAt(to);
    _require(
      start >= from.startFrame && start + durationFrames <= to.endFrame,
      'Transition exceeds clip bounds',
    );
    if (timeMode == 'handles') {
      final left = from.media!, right = to.media!;
      final tail = left.source.mediaType == 'image'
          ? durationFrames
          : left.framesToSourceEndAt(fps) - from.durationFrames;
      final head = right.source.mediaType == 'image'
          ? durationFrames
          : right.framesFromSourceStartAt(fps);
      _require(
        tail >= durationFrames - durationFrames ~/ 2 &&
            head >= durationFrames ~/ 2,
        'Insufficient handles: from_tail_frames=$tail, to_head_frames=$head',
      );
    }
    _validateEase(easing, transition: true);
    if (direction != null) {
      _require(
        const {'up', 'down', 'left', 'right'}.contains(direction) &&
            (effects.containsKey('motionBlur') ||
                const {
                  'push',
                  'whipPan',
                  'wipe',
                  'spin',
                  'tunnel',
                  'swirl',
                  'stretch',
                  'cube',
                  'flip',
                  'split',
                  'shutter',
                  'filmBurn',
                  'paperTear',
                  'brushReveal',
                  'particleDissolve',
                }.contains(type)),
        'Invalid direction for $type',
      );
    }
    if (focus != null) {
      _require(
        focus!.length == 2 &&
            focus!.every((v) => v.isFinite) &&
            (effects.containsKey('radialBlur') ||
                const {
                  'zoom',
                  'matchZoom',
                  'zoomIn',
                  'zoomOut',
                  'radialBlur',
                  'spin',
                  'tunnel',
                  'swirl',
                  'ripple',
                  'stretch',
                  'shutter',
                  'iris',
                  'inkSpread',
                }.contains(type)),
        'Invalid focus for $type',
      );
    }
    _fields(effects, {
      'motionBlur',
      'radialBlur',
      'rgbSplit',
      'flash',
      'shake',
    });
    _require(
      effects.values.every((v) => v >= 0 && v <= 1),
      'Invalid transition intensity',
    );
    _fields(params, switch (type) {
      'mask' => {'mask'},
      'lightLeak' || 'dipColor' => {'color'},
      'defocus' => {'blur'},
      'zoom' || 'matchZoom' || 'zoomOut' => {'zoom', 'toFocus'},
      'zoomIn' => {'zoom'},
      _ => {},
    });
    if (type == 'mask') {
      _require(
        params['mask'] is String &&
            (params['mask'] as String).trim().isNotEmpty,
        'mask requires a path',
      );
    }
    if (type == 'dipColor' || params.containsKey('color')) {
      _color(params['color']);
    }
    if (params.containsKey('zoom')) {
      _require((params['zoom'] as num) >= .001, 'Invalid zoom');
    }
    if (params.containsKey('blur')) {
      _require((params['blur'] as num) >= 0, 'Invalid blur');
    }
    if (params.containsKey('toFocus')) {
      _require(_vector(params['toFocus']).length == 2, 'Invalid toFocus');
    }
    compose?.validate(durationFrames);
  }
}

void _validateGrade(Map<String, double> grade) {
  for (final e in grade.entries) {
    final (min, max) = switch (e.key) {
      'brightness' || 'temperature' || 'tint' => (-1, 1),
      'contrast' || 'saturation' => (0, 2),
      's_curve' || 'sharpen' || 'vignette' || 'grain' => (0, 1),
      _ => throw FormatException('Unknown color grade: ${e.key}'),
    };
    _require(
      e.value >= min && e.value <= max,
      '${e.key} must be within $min..$max',
    );
  }
}

void _color(Object? v) {
  _require(
    v is String &&
        RegExp(r'^#(?:[\da-fA-F]{3}|[\da-fA-F]{6}|[\da-fA-F]{8})$').hasMatch(v),
    'Invalid hex color: $v',
  );
}

Map<String, dynamic> _appearance(Object? value) {
  final j = _fields(value, {
    'font_family',
    'weight',
    'color',
    'gradient',
    'stroke_color',
    'stroke_width',
    'shadow',
    'background_color',
    'background_radius',
    'keywords',
    'highlight_color',
    'animation',
  });
  for (final k in [
    'color',
    'stroke_color',
    'background_color',
    'highlight_color',
  ]) {
    if (j.containsKey(k)) {
      _color(j[k]);
    }
  }
  if (j.containsKey('gradient')) {
    final colors = List<String>.from(j['gradient'] as List);
    _require(colors.length >= 2, 'gradient needs two or more colors');
    colors.forEach(_color);
    j['gradient'] = colors;
  }
  if (j.containsKey('keywords')) {
    j['keywords'] = List<String>.from(j['keywords'] as List);
  }
  if (j.containsKey('font_family')) {
    _require(j['font_family'] is String, 'Invalid font_family');
  }
  if (j.containsKey('weight')) {
    final weight = j['weight'] as int;
    _require(
      weight >= 100 && weight <= 900 && weight % 100 == 0,
      'Invalid font weight',
    );
  }
  void distance(Map<String, dynamic> map, String key, {bool signed = false}) {
    if (map.containsKey(key)) {
      final v = (map[key] as num).toDouble();
      _require(v.isFinite && (signed || v >= 0), 'Invalid $key');
      map[key] = v;
    }
  }

  distance(j, 'stroke_width');
  distance(j, 'background_radius');
  if (j.containsKey('shadow')) {
    final shadow = _fields(j['shadow'], {'color', 'dx', 'dy', 'blur'});
    if (shadow.containsKey('color')) {
      _color(shadow['color']);
    }
    distance(shadow, 'dx', signed: true);
    distance(shadow, 'dy', signed: true);
    distance(shadow, 'blur');
    j['shadow'] = shadow;
  }
  if (j.containsKey('animation')) {
    final a = _fields(j['animation'], {
      'type',
      'split',
      'enter_frames',
      'exit_frames',
      'stagger_frames',
      'easing',
    });
    _require(
      const {'fade', 'slide', 'scale', 'typewriter'}.contains(a['type']),
      'Invalid animation type',
    );
    _require(
      const {'grapheme', 'word', 'line'}.contains(a['split'] ?? 'grapheme'),
      'Invalid animation split',
    );
    for (final k in ['enter_frames', 'exit_frames', 'stagger_frames']) {
      if (a.containsKey(k)) {
        _require((a[k] as int) >= 0, 'Invalid $k');
      }
    }
    if (a.containsKey('easing')) {
      _validateEase(a['easing'] as String);
    }
    j['animation'] = a;
  }
  return Map.unmodifiable(j);
}
