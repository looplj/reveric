// 职责: 保存版本化剪辑工程与固定媒体引用，并校验帧区间、轨道角色及内容结构。
// 关联文件:
//   lib/shared/services/editing/commands.dart
//   lib/shared/database/type_converters.dart
import 'dart:math' as math;
import 'subject.dart';
import 'transitions.dart';
export 'subject.dart';
import 'auto_mix.dart';

export 'auto_mix.dart';

part 'visuals.dart';
part 'keyframes.dart';

const editingFps = 24;
const editingFrameRates = {24, 30, 48, 60};
const editingSampleRate = 48000;
const editingSamplesPerFrame = editingSampleRate ~/ editingFps;
double editingSeconds(int frames, [int fps = editingFps]) => frames / fps;
int editingFrames(int microseconds, [int fps = editingFps]) =>
    microseconds * fps ~/ 1000000;
int editingMicroseconds(int frames, [int fps = editingFps]) =>
    (frames * 1000000 / fps).round();

/// 轨道角色决定显示名、配色和能放的素材；主轨是唯一的磁吸视频轨。
abstract final class EditingRole {
  static const main = 'main';
  static const overlay = 'overlay';
  static const subtitle = 'subtitle';
  static const dialogue = 'dialogue';
  static const sfx = 'sfx';
  static const music = 'music';
  static const audio = 'audio';

  /// 普通文字轨：导出时总是烧录进画面，不参与字幕导出方式。
  static const text = 'text';
  static const byKind = {
    'video': [main, overlay],
    'audio': [dialogue, sfx, music, audio],
    'text': [subtitle, text],
  };
}

class EditingSource {
  const EditingSource({
    required this.assetId,
    required this.mediaType,
    required this.durationUs,
    this.hasAudio = false,
  });

  /// 源媒体资产；文件路径从资产读取。
  final String assetId;
  final String mediaType;
  final int durationUs;

  /// 视频是否带音轨；视频片段的原声直接从源文件混音。
  final bool hasAudio;
  Map<String, dynamic> toJson() => {
    if (mediaType == 'compose') 'compose_id': assetId else 'asset_id': assetId,
    'media_type': mediaType,
    'duration_us': durationUs,
    'has_audio': hasAudio,
  };
  factory EditingSource.fromJson(Map<String, dynamic> j) => EditingSource(
    assetId:
        j[j['media_type'] == 'compose' ? 'compose_id' : 'asset_id'] as String,
    mediaType: j['media_type'] as String,
    durationUs: j['duration_us'] as int,
    hasAudio: j['has_audio'] as bool,
  );
}

class EditingTrack {
  const EditingTrack({
    required this.id,
    required this.kind,
    required this.role,
    required this.order,
    this.name = '',
    this.locked = false,
    this.hidden = false,
    this.muted = false,
  });
  final String id, kind, role, name;
  final int order;
  final bool locked, hidden, muted;
  bool get main => role == EditingRole.main;
  EditingTrack copyWith({
    int? order,
    String? name,
    bool? locked,
    bool? hidden,
    bool? muted,
  }) => EditingTrack(
    id: id,
    kind: kind,
    role: role,
    order: order ?? this.order,
    name: name ?? this.name,
    locked: locked ?? this.locked,
    hidden: hidden ?? this.hidden,
    muted: muted ?? this.muted,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    'role': role,
    'order': order,
    'name': name,
    'locked': locked,
    'hidden': hidden,
    'muted': muted,
  };
  factory EditingTrack.fromJson(Map<String, dynamic> j) => EditingTrack(
    id: j['id'] as String,
    kind: j['kind'] as String,
    role: j['role'] as String,
    order: j['order'] as int,
    name: j['name'] as String,
    locked: j['locked'] as bool,
    hidden: j['hidden'] as bool,
    muted: j['muted'] as bool,
  );
}

/// 图层框上的锚点 (anchorX, anchorY) 落在画面的 (x, y)，坐标都按宽高归一化到 0..1。
class EditingTransform {
  const EditingTransform({
    this.scale = 1,
    this.x = .5,
    this.y = .5,
    this.anchorX = .5,
    this.anchorY = .5,
    this.rotationDeg = 0,
    this.flipX = false,
    this.flipY = false,
    this.crop,
  });
  final double scale, x, y, anchorX, anchorY, rotationDeg;
  final bool flipX, flipY;
  final List<double>? crop;
  bool samePlacement(EditingTransform other) =>
      x == other.x &&
      y == other.y &&
      anchorX == other.anchorX &&
      anchorY == other.anchorY;
  EditingTransform copyWith({
    double? scale,
    double? x,
    double? y,
    double? anchorX,
    double? anchorY,
    double? rotationDeg,
    bool? flipX,
    bool? flipY,
    Object? crop = _keepOrigin,
  }) => EditingTransform(
    scale: scale ?? this.scale,
    x: x ?? this.x,
    y: y ?? this.y,
    anchorX: anchorX ?? this.anchorX,
    anchorY: anchorY ?? this.anchorY,
    rotationDeg: rotationDeg ?? this.rotationDeg,
    flipX: flipX ?? this.flipX,
    flipY: flipY ?? this.flipY,
    crop: identical(crop, _keepOrigin) ? this.crop : crop as List<double>?,
  );
  Map<String, dynamic> toJson() => {
    'scale': scale,
    'x': x,
    'y': y,
    'anchor_x': anchorX,
    'anchor_y': anchorY,
    if (rotationDeg != 0) 'rotation_deg': rotationDeg,
    if (flipX) 'flip_x': true,
    if (flipY) 'flip_y': true,
    if (crop != null) 'crop': crop,
  };
  factory EditingTransform.fromJson(Map<String, dynamic> j) => EditingTransform(
    scale: (j['scale'] as num).toDouble(),
    x: (j['x'] as num).toDouble(),
    y: (j['y'] as num).toDouble(),
    anchorX: (j['anchor_x'] as num? ?? .5).toDouble(),
    anchorY: (j['anchor_y'] as num? ?? .5).toDouble(),
    rotationDeg: (j['rotation_deg'] as num? ?? 0).toDouble(),
    flipX: j['flip_x'] as bool? ?? false,
    flipY: j['flip_y'] as bool? ?? false,
    crop: j['crop'] == null ? null : _vector(j['crop']),
  );
}

/// 时间线来源附带最后一次渲染的版本。固定模式始终播放片段中登记的快照素材。
class EditingOrigin {
  const EditingOrigin({
    required this.type,
    required this.id,
    this.revision,
    this.follow = false,
    this.digest,
  });
  final String type, id;
  final int? revision;
  final bool follow;
  final String? digest;

  Map<String, dynamic> toJson() => {
    'type': type,
    'id': id,
    if (type == 'timeline') ...{
      'revision': revision,
      'follow': follow,
      'digest': digest,
    },
  };
  factory EditingOrigin.fromJson(Map<String, dynamic> j) => EditingOrigin(
    type: j['type'] as String,
    id: j['id'] as String,
    revision: j['revision'] as int?,
    follow: j['follow'] as bool? ?? false,
    digest: j['digest'] as String?,
  );
}

sealed class EditingContent {
  const EditingContent();
  String get kind;
  Map<String, dynamic> toJson();
  factory EditingContent.fromJson(Map<String, dynamic> j) =>
      switch (j['kind']) {
        'video' => EditingVideoContent.fromJson(j),
        'audio' => EditingAudioContent.fromJson(j),
        'text' => EditingTextContent.fromJson(j),
        _ => throw const FormatException('Unknown editing content kind'),
      };
}

/// 有源内容共用源时间和音量包络，视频画面与原声使用相同淡入淡出区间。
sealed class EditingSourceContent extends EditingContent {
  const EditingSourceContent({
    required this.source,
    this.sourceInUs = 0,
    this.gainDb = 0,
    this.fadeInFrames = 0,
    this.fadeOutFrames = 0,
    this.speed = 1,
  });
  static const minSpeed = .25;
  static const maxSpeed = 4.0;
  final EditingSource source;
  final int sourceInUs, fadeInFrames, fadeOutFrames;
  final double gainDb;

  /// 时间线每过一帧消耗 speed 帧源素材；声音变速不变调。图片固定为 1。
  final double speed;
  int sourceUsAt(int offsetFrames, [int fps = editingFps]) =>
      sourceInUs + (editingMicroseconds(offsetFrames, fps) * speed).round();

  /// 从入点往后，源素材还能铺满的时间线帧数。
  int get framesToSourceEnd => framesToSourceEndAt(editingFps);
  int framesToSourceEndAt(int fps) {
    var frames = editingFrames(
      ((source.durationUs - sourceInUs) / speed).floor(),
      fps,
    );
    if (sourceUsAt(frames + 1, fps) <= source.durationUs + 1) {
      frames++;
    }
    while (frames > 0 && sourceUsAt(frames, fps) > source.durationUs + 1) {
      frames--;
    }
    return frames;
  }

  /// 入点之前的源素材能往前铺的时间线帧数。
  int get framesFromSourceStart => framesFromSourceStartAt(editingFps);
  int framesFromSourceStartAt(int fps) {
    var frames = editingFrames((sourceInUs / speed).floor(), fps);
    if (sourceUsAt(-frames - 1, fps) >= 0) {
      frames++;
    }
    while (frames > 0 && sourceUsAt(-frames, fps) < 0) {
      frames--;
    }
    return frames;
  }

  EditingSourceContent copyWith({
    EditingSource? source,
    int? sourceInUs,
    double? gainDb,
    int? fadeInFrames,
    int? fadeOutFrames,
    double? speed,
  });
  @override
  Map<String, dynamic> toJson() => {
    'kind': kind,
    'source': source.toJson(),
    'source_in_us': sourceInUs,
    'gain_db': gainDb,
    'fade_in_frames': fadeInFrames,
    'fade_out_frames': fadeOutFrames,
    'speed': speed,
  };
}

final class EditingVideoContent extends EditingSourceContent {
  const EditingVideoContent({
    required super.source,
    super.sourceInUs,
    super.gainDb,
    super.fadeInFrames,
    super.fadeOutFrames,
    super.speed,
    this.transform = const EditingTransform(),
    this.opacity = 1,
    this.audioDetached = false,
    this.subject,
    this.compose,
  });
  final EditingTransform transform;
  final double opacity;
  final bool audioDetached;
  final EditingSubject? subject;
  final EditingComposeRef? compose;
  @override
  String get kind => 'video';
  @override
  EditingVideoContent copyWith({
    EditingSource? source,
    int? sourceInUs,
    double? gainDb,
    int? fadeInFrames,
    int? fadeOutFrames,
    double? speed,
    EditingTransform? transform,
    double? opacity,
    bool? audioDetached,
    Object? subject = _keepOrigin,
    Object? compose = _keepOrigin,
  }) => EditingVideoContent(
    source: source ?? this.source,
    sourceInUs: sourceInUs ?? this.sourceInUs,
    gainDb: gainDb ?? this.gainDb,
    fadeInFrames: fadeInFrames ?? this.fadeInFrames,
    fadeOutFrames: fadeOutFrames ?? this.fadeOutFrames,
    speed: speed ?? this.speed,
    transform: transform ?? this.transform,
    opacity: opacity ?? this.opacity,
    audioDetached: audioDetached ?? this.audioDetached,
    subject: source != null && source.assetId != this.source.assetId
        ? null
        : identical(subject, _keepOrigin)
        ? this.subject
        : subject as EditingSubject?,
    compose: identical(compose, _keepOrigin)
        ? this.compose
        : compose as EditingComposeRef?,
  );
  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'transform': transform.toJson(),
    'opacity': opacity,
    'audio_detached': audioDetached,
    if (subject != null) 'subject': subject!.toJson(),
    if (compose != null) 'compose': compose!.toJson(),
  };
  factory EditingVideoContent.fromJson(Map<String, dynamic> j) =>
      EditingVideoContent(
        source: EditingSource.fromJson(j['source'] as Map<String, dynamic>),
        sourceInUs: j['source_in_us'] as int,
        gainDb: (j['gain_db'] as num).toDouble(),
        fadeInFrames: j['fade_in_frames'] as int,
        fadeOutFrames: j['fade_out_frames'] as int,
        speed: _speedFromJson(j),
        transform: EditingTransform.fromJson(
          j['transform'] as Map<String, dynamic>,
        ),
        opacity: (j['opacity'] as num).toDouble(),
        audioDetached: j['audio_detached'] as bool,
        subject: j['subject'] == null
            ? null
            : EditingSubject.fromJson(j['subject'] as Map<String, dynamic>),
        compose: j['compose'] == null
            ? null
            : EditingComposeRef.fromJson(j['compose']),
      );
}

final class EditingAudioContent extends EditingSourceContent {
  const EditingAudioContent({
    required super.source,
    super.sourceInUs,
    super.gainDb,
    super.fadeInFrames,
    super.fadeOutFrames,
    super.speed,
  });
  @override
  String get kind => 'audio';
  @override
  EditingAudioContent copyWith({
    EditingSource? source,
    int? sourceInUs,
    double? gainDb,
    int? fadeInFrames,
    int? fadeOutFrames,
    double? speed,
  }) => EditingAudioContent(
    source: source ?? this.source,
    sourceInUs: sourceInUs ?? this.sourceInUs,
    gainDb: gainDb ?? this.gainDb,
    fadeInFrames: fadeInFrames ?? this.fadeInFrames,
    fadeOutFrames: fadeOutFrames ?? this.fadeOutFrames,
    speed: speed ?? this.speed,
  );
  factory EditingAudioContent.fromJson(Map<String, dynamic> j) =>
      EditingAudioContent(
        source: EditingSource.fromJson(j['source'] as Map<String, dynamic>),
        sourceInUs: j['source_in_us'] as int,
        gainDb: (j['gain_db'] as num).toDouble(),
        fadeInFrames: j['fade_in_frames'] as int,
        fadeOutFrames: j['fade_out_frames'] as int,
        speed: _speedFromJson(j),
      );
}

/// 加倍速之前保存的工程没有 speed，按原速读取。
double _speedFromJson(Map<String, dynamic> j) =>
    (j['speed'] as num? ?? 1).toDouble();

final class EditingTextContent extends EditingContent {
  const EditingTextContent({
    required this.text,
    this.style = 'subtitle',
    this.transform = bottom,
    this.appearance = const {},
    this.opacity = 1,
  });
  static const styles = ['subtitle', 'title'];

  /// 底部居中，文字块下沿留出 9% 边距。
  static const bottom = EditingTransform(y: .91, anchorY: 1);
  final String text, style;
  final Map<String, dynamic> appearance;

  /// scale 是相对样式基准字号的倍数；多行文字按 anchorX 对齐。
  final EditingTransform transform;
  final double opacity;
  @override
  String get kind => 'text';
  EditingTextContent copyWith({
    String? text,
    String? style,
    Map<String, dynamic>? appearance,
    EditingTransform? transform,
    double? opacity,
  }) => EditingTextContent(
    text: text ?? this.text,
    style: style ?? this.style,
    appearance: appearance == null ? this.appearance : _appearance(appearance),
    transform: transform ?? this.transform,
    opacity: opacity ?? this.opacity,
  );
  @override
  Map<String, dynamic> toJson() => {
    'kind': kind,
    'text': text,
    'style': style,
    if (appearance.isNotEmpty) 'appearance': appearance,
    'transform': transform.toJson(),
    'opacity': opacity,
  };
  factory EditingTextContent.fromJson(Map<String, dynamic> j) =>
      EditingTextContent(
        text: j['text'] as String,
        style: j['style'] as String,
        appearance: _appearance(j['appearance'] ?? const {}),
        transform: j['transform'] == null
            // 早期工程只存 top/center/bottom，按当时的版面换算成等价锚点。
            ? switch (j['position']) {
                'top' => const EditingTransform(y: .09, anchorY: 0),
                'center' => const EditingTransform(),
                _ => bottom,
              }
            : EditingTransform.fromJson(j['transform'] as Map<String, dynamic>),
        opacity: (j['opacity'] as num? ?? 1).toDouble(),
      );
}

const _keepOrigin = Object();

class EditingClip {
  const EditingClip({
    required this.id,
    required this.trackId,
    required this.startFrame,
    required this.durationFrames,
    required this.content,
    this.name = '',
    this.origin,
    this.effects = const [],
    this.blendMode = "srcOver",
    this.colorGrade = const {},
    this.keyframes = const {},
  });
  final String id, trackId, name;
  final int startFrame, durationFrames;
  final EditingOrigin? origin;
  final EditingContent content;
  final String blendMode;
  final List<EditingComposeRef> effects;
  final Map<String, double> colorGrade;
  final Map<String, List<EditingKeyframe>> keyframes;
  double valueAt(String property, int localFrame, double fallback) {
    final points = keyframes[property];
    if (points == null) {
      return fallback;
    }
    final range = EditingKeyframe.limits[property]!;
    return EditingKeyframe.sample(points, localFrame).clamp(range.$1, range.$2);
  }

  int get endFrame => startFrame + durationFrames;
  EditingSourceContent? get media => switch (content) {
    EditingSourceContent media => media,
    EditingTextContent() => null,
  };
  int? get sourceEndUs => sourceEndUsAt(editingFps);
  int? sourceEndUsAt(int fps) => media?.sourceUsAt(durationFrames, fps);
  EditingClip copyWith({
    String? id,
    String? trackId,
    String? name,
    int? startFrame,
    int? durationFrames,
    EditingContent? content,
    Object? origin = _keepOrigin,
    String? blendMode,
    List<EditingComposeRef>? effects,
    Map<String, double>? colorGrade,
    Map<String, List<EditingKeyframe>>? keyframes,
  }) => EditingClip(
    id: id ?? this.id,
    trackId: trackId ?? this.trackId,
    name: name ?? this.name,
    startFrame: startFrame ?? this.startFrame,
    durationFrames: durationFrames ?? this.durationFrames,
    content: content ?? this.content,
    blendMode: blendMode ?? this.blendMode,
    effects: effects ?? this.effects,
    colorGrade: colorGrade ?? this.colorGrade,
    keyframes: keyframes ?? this.keyframes,
    origin: identical(origin, _keepOrigin)
        ? this.origin
        : origin as EditingOrigin?,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'track_id': trackId,
    'name': name,
    'start_frame': startFrame,
    'duration_frames': durationFrames,
    'origin': origin?.toJson(),
    'content': content.toJson(),
    if (blendMode != 'srcOver') 'blend_mode': blendMode,
    if (effects.isNotEmpty) 'effects': effects.map((e) => e.toJson()).toList(),
    if (colorGrade.isNotEmpty) 'color_grade': colorGrade,
    if (keyframes.isNotEmpty) 'keyframes': EditingKeyframe.encode(keyframes),
  };
  factory EditingClip.fromJson(Map<String, dynamic> j) => EditingClip(
    id: j['id'] as String,
    trackId: j['track_id'] as String,
    name: j['name'] as String,
    startFrame: j['start_frame'] as int,
    durationFrames: j['duration_frames'] as int,
    origin: j['origin'] == null
        ? null
        : EditingOrigin.fromJson(j['origin'] as Map<String, dynamic>),
    content: EditingContent.fromJson(j['content'] as Map<String, dynamic>),
    blendMode: j['blend_mode'] as String? ?? 'srcOver',
    effects: List.unmodifiable(
      (j['effects'] as List? ?? const []).map(EditingComposeRef.fromJson),
    ),
    colorGrade: _numbers(j['color_grade']),
    keyframes: EditingKeyframe.decode(j['keyframes']),
  );
}

class EditingDocument {
  EditingDocument({
    required this.ratio,
    this.autoMix,
    required List<EditingTrack> tracks,
    required List<EditingClip> clips,
    this.fps = editingFps,
    List<EditingTransition> transitions = const [],
    List<EditingRangeEffect> effects = const [],
    List<EditingMarker> markers = const [],
    Map<String, double> colorGrade = const {},
  }) : tracks = List.unmodifiable(tracks),
       clips = List.unmodifiable(clips),
       transitions = List.unmodifiable(transitions),
       effects = List.unmodifiable(effects),
       markers = List.unmodifiable(markers),
       colorGrade = Map.unmodifiable(colorGrade);
  final int fps;
  final EditingAutoMix? autoMix;
  final List<EditingTransition> transitions;
  final List<EditingRangeEffect> effects;
  final Map<String, double> colorGrade;
  final List<EditingMarker> markers;
  final String ratio;
  final List<EditingTrack> tracks;
  final List<EditingClip> clips;
  int get totalFrames => clips.fold(0, (n, c) => math.max(n, c.endFrame));
  EditingTrack track(String id) => tracks.singleWhere((t) => t.id == id);
  EditingTrack get mainTrack => tracks.singleWhere((t) => t.main);

  /// 自上而下排列字幕、视频叠层、主轨和音轨。
  List<EditingTrack> get timelineTracks {
    int rank(EditingTrack track) => switch (track.kind) {
      'text' => 0,
      'video' => 1,
      _ => 2,
    };
    return tracks.toList()..sort((a, b) {
      final byKind = rank(a).compareTo(rank(b));
      if (byKind != 0) return byKind;
      return a.kind == 'video'
          ? b.order.compareTo(a.order)
          : a.order.compareTo(b.order);
    });
  }

  /// 主轨片段按时间先后排列；磁吸保证它们从 0 起首尾相接。
  List<EditingClip> get mainClips =>
      clips.where((c) => c.trackId == mainTrack.id).toList()
        ..sort((a, b) => a.startFrame.compareTo(b.startFrame));
  EditingDocument copyWith({
    String? ratio,
    EditingAutoMix? autoMix,
    bool clearAutoMix = false,
    List<EditingTrack>? tracks,
    List<EditingClip>? clips,
    int? fps,
    List<EditingTransition>? transitions,
    List<EditingRangeEffect>? effects,
    List<EditingMarker>? markers,
    Map<String, double>? colorGrade,
  }) => EditingDocument(
    ratio: ratio ?? this.ratio,
    autoMix: clearAutoMix
        ? null
        : autoMix ??
              (clips == null
                  ? this.autoMix
                  : this.autoMix?.retain({
                      for (final c in clips)
                        if (c.content is EditingAudioContent)
                          c.media!.source.assetId,
                    })),
    tracks: tracks ?? this.tracks,
    clips: clips ?? this.clips,
    fps: fps ?? this.fps,
    transitions: transitions ?? this.transitions,
    effects: effects ?? this.effects,
    markers: markers ?? this.markers,
    colorGrade: colorGrade ?? this.colorGrade,
  );

  /// 自上而下：字幕 T1、叠加 V2、主轨 V1、对白 A1、音效 A2、音乐 A3。
  factory EditingDocument.empty(
    String ratio, {
    int fps = editingFps,
  }) => EditingDocument(
    fps: fps,
    ratio: ratio,
    tracks: const [
      EditingTrack(
        id: 'T1',
        kind: 'text',
        role: EditingRole.subtitle,
        order: 0,
      ),
      EditingTrack(
        id: 'V2',
        kind: 'video',
        role: EditingRole.overlay,
        order: 1,
      ),
      EditingTrack(id: 'V1', kind: 'video', role: EditingRole.main, order: 0),
      EditingTrack(
        id: 'A1',
        kind: 'audio',
        role: EditingRole.dialogue,
        order: 0,
      ),
      EditingTrack(id: 'A2', kind: 'audio', role: EditingRole.sfx, order: 1),
      EditingTrack(id: 'A3', kind: 'audio', role: EditingRole.music, order: 2),
    ],
    clips: const [],
  );
  Map<String, dynamic> toJson() => {
    'format': 'reveric.editing',
    'version': 1,
    if (autoMix != null) 'auto_mix': autoMix!.toJson(),
    'fps': fps,
    if (transitions.isNotEmpty)
      'transitions': transitions.map((t) => t.toJson()).toList(),
    if (effects.isNotEmpty) 'effects': effects.map((e) => e.toJson()).toList(),
    if (markers.isNotEmpty) 'markers': markers.map((m) => m.toJson()).toList(),
    if (colorGrade.isNotEmpty) 'color_grade': colorGrade,
    'ratio': ratio,
    'tracks': tracks.map((t) => t.toJson()).toList(),
    'clips': clips.map((c) => c.toJson()).toList(),
  };
  factory EditingDocument.fromJson(Map<String, dynamic> j) {
    if (j['format'] != 'reveric.editing' ||
        j['version'] != 1 ||
        !editingFrameRates.contains(j['fps'])) {
      throw const FormatException('Unsupported editing document');
    }
    final doc = EditingDocument(
      ratio: j['ratio'] as String,
      autoMix: j['auto_mix'] == null
          ? null
          : EditingAutoMix.fromJson(_fields(j['auto_mix'])),
      fps: j['fps'] as int,
      transitions: (j['transitions'] as List? ?? const [])
          .map((t) => EditingTransition.fromJson(_fields(t)))
          .toList(),
      effects: (j['effects'] as List? ?? const [])
          .map((e) => EditingRangeEffect.fromJson(_fields(e)))
          .toList(),
      markers: (j['markers'] as List? ?? const [])
          .map(EditingMarker.fromJson)
          .toList(),
      colorGrade: _numbers(j['color_grade']),
      tracks: (j['tracks'] as List)
          .map((t) => EditingTrack.fromJson(t as Map<String, dynamic>))
          .toList(),
      clips: (j['clips'] as List)
          .map((c) => EditingClip.fromJson(c as Map<String, dynamic>))
          .toList(),
    );
    doc.validate();
    return doc;
  }
  void validate() {
    void require(bool value, String reason) {
      if (!value) {
        throw FormatException(reason);
      }
    }

    void placement(EditingTransform t, double opacity) {
      bool unit(double n) => n >= 0 && n <= 1;
      require(t.rotationDeg.isFinite, 'Invalid rotation');
      final crop = t.crop;
      require(
        crop == null ||
            (crop.length == 4 &&
                crop.every(unit) &&
                crop[0] < crop[2] &&
                crop[1] < crop[3]),
        'Invalid crop rectangle',
      );
      require(
        t.scale.isFinite && t.scale > 0,
        'Invalid scale ${t.scale}: must be positive',
      );
      require(
        [t.x, t.y, t.anchorX, t.anchorY].every(unit),
        'Invalid position: x, y, anchor_x and anchor_y must be within 0..1',
      );
      require(unit(opacity), 'Invalid opacity $opacity: must be within 0..1');
    }

    require(
      const ['21:9', '16:9', '4:3', '1:1', '3:4', '9:16'].contains(ratio),
      'Invalid ratio',
    );
    require(
      tracks.map((t) => t.id).toSet().length == tracks.length,
      'Duplicate track',
    );
    require(
      clips.map((c) => c.id).toSet().length == clips.length,
      'Duplicate clip',
    );
    require(
      tracks.where((t) => t.main).length == 1 && mainTrack.kind == 'video',
      'Invalid main track',
    );
    for (final kind in EditingRole.byKind.keys) {
      final orders =
          tracks.where((t) => t.kind == kind).map((t) => t.order).toList()
            ..sort();
      require(
        List.generate(orders.length, (i) => orders[i] == i).every((v) => v),
        'Invalid track order',
      );
    }
    require(editingFrameRates.contains(fps), 'Invalid frame rate');
    _validateGrade(colorGrade);
    require(
      markers.every((m) => m.frame >= 0 && m.kind.isNotEmpty),
      'Invalid marker',
    );
    require(
      effects.map((e) => e.id).toSet().length == effects.length,
      'Duplicate range effect',
    );
    for (final e in effects) {
      require(
        e.id.isNotEmpty && e.startFrame >= 0 && e.durationFrames > 0,
        'Invalid range effect',
      );
      e.compose.validate(e.durationFrames);
    }
    final joins = {for (final t in transitions) (t.fromClipId, t.toClipId): t};
    require(
      joins.length == transitions.length &&
          transitions.map((t) => t.id).toSet().length == transitions.length,
      'Duplicate transition',
    );
    for (final t in tracks) {
      require(t.id.isNotEmpty, 'Invalid track: id must be nonempty');
      require(
        EditingRole.byKind[t.kind]?.contains(t.role) ?? false,
        'Invalid track ${t.id}: kind ${t.kind} with role ${t.role}. '
        'Valid roles: ${EditingRole.byKind.entries.map((e) => '${e.key}: ${e.value.join('/')}').join(', ')}',
      );
      final ordered = clips.where((c) => c.trackId == t.id).toList()
        ..sort((a, b) => a.startFrame.compareTo(b.startFrame));
      var windowEnd = 0;
      for (var i = 1; i < ordered.length; i++) {
        final a = ordered[i - 1], b = ordered[i];
        final tr = joins.remove((a.id, b.id));
        if (tr != null) {
          tr.validate(a, b, fps);
          final start = tr.startAt(b);
          require(start >= windowEnd, 'Overlapping transition windows');
          windowEnd = start + tr.durationFrames;
          continue;
        }
        require(
          ordered[i - 1].endFrame <= ordered[i].startFrame,
          'Overlapping clips',
        );
      }
    }
    require(joins.isEmpty, 'Transition must join adjacent clips');
    for (final c in clips) {
      require(
        const {
          'srcOver',
          'screen',
          'multiply',
          'overlay',
          'plus',
          'softLight',
          'hardLight',
          'darken',
          'lighten',
          'difference',
        }.contains(c.blendMode),
        'Invalid blend mode',
      );
      _validateGrade(c.colorGrade);
      if (c.origin case final origin? when origin.type == 'timeline') {
        require(
          origin.id.isNotEmpty &&
              (origin.revision ?? -1) >= 0 &&
              c.media?.source.mediaType == 'video',
          'Invalid timeline snapshot',
        );
      }
      EditingKeyframe.validate(c.keyframes, c.durationFrames);
      if (c.content is EditingAudioContent) {
        require(
          c.keyframes.keys.every((k) => k == 'gain_db') &&
              c.effects.isEmpty &&
              c.colorGrade.isEmpty &&
              c.blendMode == 'srcOver',
          'Audio only supports gain keyframes',
        );
      }
      for (final ref in c.effects) {
        ref.validate(c.durationFrames);
      }
      require(
        c.id.isNotEmpty && tracks.any((t) => t.id == c.trackId),
        'Missing track',
      );
      require(c.startFrame >= 0 && c.durationFrames > 0, 'Invalid interval');
      final content = c.content;
      require(content.kind == track(c.trackId).kind, 'Wrong track type');
      if (content is EditingTextContent) {
        require(!c.keyframes.containsKey('gain_db'), 'Text has no gain');
        _appearance(content.appearance);
        require(
          EditingTextContent.styles.contains(content.style),
          'Invalid text style ${content.style}. '
          'Valid styles: ${EditingTextContent.styles.join(', ')}',
        );
        placement(content.transform, content.opacity);
        continue;
      }
      final media = content as EditingSourceContent;
      final source = media.source;
      if (media is EditingVideoContent && media.subject != null) {
        require(
          source.mediaType == 'video' && c.origin?.type != 'timeline',
          'Subject effects require source video',
        );
      }
      require(source.assetId.isNotEmpty, 'Invalid source identity');
      require(
        media.sourceInUs >= 0 && source.durationUs >= 0,
        'Invalid source interval',
      );
      require(media.gainDb.isFinite, 'Invalid gain');
      require(
        media.speed >= EditingSourceContent.minSpeed &&
            media.speed <= EditingSourceContent.maxSpeed &&
            (source.mediaType != 'image' || media.speed == 1),
        'Invalid speed ${media.speed}: must be within '
        '${EditingSourceContent.minSpeed}..${EditingSourceContent.maxSpeed}, '
        'and 1 for images',
      );
      require(
        media.fadeInFrames >= 0 &&
            media.fadeOutFrames >= 0 &&
            media.fadeInFrames + media.fadeOutFrames <= c.durationFrames,
        'Invalid fades',
      );
      require(
        source.mediaType == 'image'
            ? media.sourceInUs == 0
            : c.sourceEndUsAt(fps)! <= source.durationUs + 1,
        'Source interval exceeds media',
      );
      if (media is EditingVideoContent) {
        final transform = media.transform;
        media.compose?.validate(c.durationFrames);
        require(
          ['video', 'image', 'compose'].contains(source.mediaType) &&
              (media.compose != null) == (source.mediaType == 'compose') &&
              (media.compose == null ||
                  media.compose!.composeId == source.assetId),
          'Invalid video source',
        );
        placement(transform, media.opacity);
        require(
          !media.audioDetached ||
              (source.mediaType == 'video' && source.hasAudio),
          'Source has no audio to detach',
        );
      } else {
        require(
          source.mediaType == 'audio' ||
              (source.mediaType == 'video' && source.hasAudio),
          'Invalid audio source',
        );
      }
    }
  }
}
