// 职责: 按文档快照确定性求值稀疏属性、姿态、路径、运镜与切镜。
// 关联文件:
//   lib/shared/models/director/document.dart
//   lib/shared/models/director/pose.dart
//   lib/shared/models/director/rig.dart
//   lib/shared/models/director/animation_math.dart
//   lib/shared/services/director/scene_builder.dart
import 'dart:math' as math;
import 'document.dart';
import 'pose.dart';
import 'path.dart';
import 'entities.dart';
import 'rig.dart';
import 'properties.dart';
import 'animation_math.dart';
export 'animation_math.dart';
export 'pose.dart' show humanoidBones;

class FrameSample {
  final List<Json> objects;
  final Map<String, Json> cameras;
  final Map<String, Map<String, List<double>>> joints;
  final Json lighting;
  final String cameraId;
  FrameSample(
    this.objects,
    this.cameras,
    this.joints,
    this.lighting,
    this.cameraId,
  );
}

/// 使用二分查找；首键前由调用方保留基础值，单键不补零帧。
int trackKeyAt(Json track, num frame) {
  final keys = track['keys'] as List;
  var low = 0, high = keys.length;
  while (low < high) {
    final middle = (low + high) ~/ 2;
    if (keys[middle]['frame'] <= frame) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low - 1;
}

String _color(String a, String b, double u) {
  double linear(int value) {
    final c = value / 255;
    return c <= 0.04045
        ? c / 12.92
        : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  int srgb(double value) =>
      ((value <= 0.0031308
                  ? 12.92 * value
                  : 1.055 * math.pow(value, 1 / 2.4) - 0.055) *
              255)
          .round()
          .clamp(0, 255);
  final x = int.parse(a.substring(1), radix: 16),
      y = int.parse(b.substring(1), radix: 16);
  return '#${[16, 8, 0].map((shift) {
    final first = linear((x >> shift) & 255), second = linear((y >> shift) & 255);
    return srgb(first + (second - first) * u).toRadixString(16).padLeft(2, '0');
  }).join().toUpperCase()}';
}

dynamic sampleTrack(
  Json track,
  num frame, {
  dynamic base,
  List<double> Function(Json)? targetAt,
}) {
  final keys = track['keys'] as List;
  final index = trackKeyAt(track, frame);
  if (index < 0) {
    return base;
  }
  return _sampleSegment(
    track['property'],
    keys[index],
    index + 1 < keys.length ? keys[index + 1] : null,
    frame,
    targetAt: targetAt,
  );
}

dynamic _sampleSegment(
  String property,
  Json a,
  Json? b,
  num frame, {
  List<double> Function(Json)? targetAt,
}) {
  dynamic resolved(dynamic value) =>
      property == 'camera_target' && targetAt != null ? targetAt(value) : value;
  if (b == null || frame == a['frame'] || a['easing'] == 'hold') {
    return resolved(a['value']);
  }
  var u = ((frame - a['frame']) / (b['frame'] - a['frame'])).toDouble();
  if (a['easing'] == 'smoothstep') {
    u = smooth(u);
  }
  final x = resolved(a['value']), y = resolved(b['value']);
  switch (property) {
    case 'rotation':
      return slerp(x, y, u);
    case 'lighting.key_direction':
      return directionSlerp(x, y, u);
    case 'pose':
      return {
        for (final p in poseParameters) p.id: x[p.id] + (y[p.id] - x[p.id]) * u,
      };
    case 'color' || 'lighting.key_color':
      return _color(x, y, u);
    case 'visible':
      return x;
    case 'camera_target':
      if (targetAt == null) {
        invalid('camera_target', 'world_resolver_required');
      }
  }
  if (x is num) {
    return x + (y - x) * u;
  }
  return [
    for (var i = 0; i < (x as List).length; i++) x[i] + (y[i] - x[i]) * u,
  ];
}

dynamic samplePropertyTrack(
  PropertyTrack track,
  num frame, {
  dynamic base,
  List<double> Function(Json)? targetAt,
}) {
  final index = track.keyAt(frame);
  if (index < 0) {
    return base;
  }
  return _sampleSegment(
    track.property,
    track.keys[index].toJson(),
    index + 1 < track.keys.length ? track.keys[index + 1].toJson() : null,
    frame,
    targetAt: targetAt,
  );
}

List<double> _scaledPoint(List local, List scale) => [
  for (var i = 0; i < 3; i++) (local[i] as num).toDouble() * scale[i],
];

/// 位置轨记录未旋转时的原点；轴心随缩放和平移，但不随旋转移动。
List objectWorldPivot(Json object) {
  final pivot = object['pivot_m'];
  return pivot == null
      ? object['position']
      : _add(object['position'], _scaledPoint(pivot, object['scale']));
}

/// 将绕轴心的旋转折算为根节点平移，保持共享网格与原有局部坐标不变。
List objectWorldOrigin(Json object) {
  final pivot = object['pivot_m'];
  if (pivot == null) {
    return object['position'];
  }
  final offset = _scaledPoint(pivot, object['scale']);
  return _add(
    object['position'],
    _sub(offset, rotateVector(object['rotation'], offset)),
  );
}

List<double> objectWorldPoint(Json object, List<double> local) => _add(
  objectWorldOrigin(object),
  rotateVector(object['rotation'], _scaledPoint(local, object['scale'])),
);

final _plans = Expando<AnimationPlan>();
AnimationPlan animationPlan(DirectorDocument document) =>
    _plans[document.animationIdentity] ??= AnimationPlan(document);
FrameSample sampleDocument(DirectorDocument document, num frame) =>
    animationPlan(document).sample(frame);
Json sampleCamera(DirectorDocument document, String cameraId, num frame) =>
    animationPlan(document).camera(cameraId, frame);

class AnimationPlan {
  final DirectorDocument document;
  late final Map<String, Json> _baseObjects = {
    for (final object in document.objects) object['id']: object,
  };
  late final Map<String, Json> _baseCameras = {
    for (final camera in document.cameras) camera['id']: camera,
  };
  late final tracks = _indexTracks();
  late final _paths = _indexPaths();

  Map<String, List<PropertyTrack>> _indexTracks() {
    final index = <String, List<PropertyTrack>>{
      for (final id in [
        document.id,
        ..._baseObjects.keys,
        ..._baseCameras.keys,
      ])
        id: [],
    };
    for (final track in document.propertyTracks) {
      index[track.targetId]!.add(track);
    }
    return index;
  }

  Map<String, List<MotionPath>> _indexPaths() {
    final index = <String, List<MotionPath>>{};
    for (final path in document.samplingPaths) {
      (index[path.targetId] ??= []).add(path);
    }
    for (final paths in index.values) {
      paths.sort((a, b) => a.start.compareTo(b.start));
    }
    return index;
  }

  // 只保留每个目标最近一次求值，避免长时间播放的内存随帧数增长。
  final Map<String, (num, Json)> _objects = {};
  final _rigs = <String, RigPose>{};
  final _releases = <String, (int, Json)>{};
  bool stationaryProp(String id) =>
      _baseObjects[id]!['kind'] == 'prop' &&
      !_baseObjects[id]!.containsKey('attachments') &&
      tracks[id]!.isEmpty &&
      !_paths.containsKey(id);
  late final _cameras = {
    for (final entry in _baseCameras.entries)
      entry.key: _CameraPlan(this, entry.value),
  };

  // 所有路径和关键帧在末端保持最后一个值。按目标共享不变的尾段，
  // 同一角色的姿态轨不影响只引用其对象原点或局部偏移的镜头。
  int _objectEnd(String id, {bool transformOnly = false}) {
    var last = 0;
    for (final t in tracks[id]!) {
      if (!transformOnly ||
          const {'position', 'rotation', 'scale'}.contains(t.property)) {
        last = math.max(last, t.keys.last.frame);
      }
    }
    for (final p in _paths[id] ?? const <MotionPath>[]) {
      last = math.max(last, p.end);
    }
    for (final link in _baseObjects[id]!['attachments'] ?? const []) {
      // 即使只追踪道具原点，持有者姿态变化也会移动机位目标。
      final end = link['end_frame'] as int?;
      last = math.max(
        last,
        end ?? math.max<int>(link['start_frame'], _objectEnd(link['actor_id'])),
      );
    }
    return last;
  }

  late final _objectEnds = {
    for (final id in _baseObjects.keys) id: _objectEnd(id),
  };
  late final _animatedObjects = [
    for (final e in _objectEnds.entries)
      if (e.value > 0) e.key,
  ];
  late final _animatedCameras = [
    for (final e in _cameras.entries)
      if (e.value.lastChange > 0) e.key,
  ];
  int cameraLastChange(String id) => _cameras[id]!.lastChange;
  late final int lastChange = [
    0,
    ..._objectEnds.values,
    for (final camera in _cameras.values) camera.lastChange,
    for (final track in tracks[document.id]!) track.keys.last.frame,
  ].reduce(math.max);
  AnimationPlan(this.document);
  List<Json> objects(num frame) => [
    for (final id in _baseObjects.keys) object(id, frame),
  ];

  /// 求值单个对象；相机只依赖实际引用的对象，不受无关对象错误阻塞。
  Json object(String id, num frame) {
    if (stationaryProp(id)) {
      return _baseObjects[id]!;
    }
    frame = math.min(frame, _objectEnds[id]!);
    final cached = _objects[id];
    if (cached != null && cached.$1 == frame) {
      return cached.$2;
    }
    final object = cloneJson(_baseObjects[id]!);
    for (final track in tracks[object['id']]!) {
      final property = track.property;
      object[property] = samplePropertyTrack(
        track,
        frame,
        base: object[property],
      );
    }
    for (final path in _paths[id] ?? const <MotionPath>[]) {
      if (path.start > frame) {
        break;
      }
      final initial = objectsBeforePath(object['id'], path.start, path.id);
      final sampled = path.sample(frame, quaternionYaw(initial['rotation']));
      bool manualAfter(String property) => tracks[object['id']]!.any(
        (t) =>
            t.property == property &&
            t.keys.any((k) => k.frame >= path.end && k.frame <= frame),
      );
      if (!manualAfter('position')) {
        object['position'] = sampled.position;
      }
      if (path.orient && !manualAfter('rotation')) {
        object['rotation'] = yawQuaternion(sampled.yaw);
      }
    }
    if (object.containsKey('attachments')) {
      _applyAttachment(object, frame);
    }
    vector(
      object['position'],
      'frame[$frame].${object['id']}.position',
      objectPositionLimit,
    );
    if (object['kind'] == 'actor') {
      final rig = sampleRig(
        object['geometry_key'],
        ActorPose.fromJson(object['pose']),
      );
      for (final bone in humanoidBones) {
        final local = rig.localPoint(bone, [0, 0, 0]);
        vector(
          objectWorldPoint(object, [local.x, local.y, local.z]),
          'frame[$frame].${object['id']}.pose.$bone.world_position',
          objectPositionLimit,
        );
      }
      _rigs[id] = rig;
    }
    _objects[id] = (frame, object);
    return object;
  }

  void _applyAttachment(Json prop, num frame) {
    final id = prop['id'] as String;
    final links = prop['attachments'] as List;
    final link =
        links.lastWhere((a) => a['start_frame'] <= frame, orElse: () => null)
            as Json?;
    if (link == null) {
      return;
    }
    Json transform(num at) {
      final actor = object(link['actor_id'], at);
      final result = attachedTransform(actor, _rigs[actor['id']]!, link);
      if (prop['pivot_m'] case final List pivot) {
        // 挂点锁定道具轴心。随机跳到松手之后时，要用松手帧的缩放还原交接位置。
        var scale = prop['scale'];
        if (at != frame) {
          final track = tracks[id]!
              .where((t) => t.property == 'scale')
              .firstOrNull;
          if (track != null) {
            scale = samplePropertyTrack(
              track,
              at,
              base: _baseObjects[id]!['scale'],
            );
          }
        }
        result['position'] = _sub(
          result['position'],
          _scaledPoint(pivot, scale),
        );
      }
      return result;
    }

    final end = link['end_frame'] as int?;
    if (end == null || frame < end) {
      prop.addAll(transform(frame));
      return;
    }
    // 把松手时的世界变换视作隐式线性首键。改演员姿态后自动重算，
    // 不向手工轨插入会影响拾取前插值的关键帧。
    if (_releases[id]?.$1 != end) {
      _releases[id] = (end, transform(end));
    }
    final release = _releases[id]!.$2;
    for (final field in ['position', 'rotation']) {
      final track = tracks[id]!.where((t) => t.property == field).firstOrNull;
      final index = track?.keyAt(frame) ?? -1;
      if (index >= 0 && track!.keys[index].frame >= end) {
        continue;
      }
      final keys = track?.keys;
      prop[field] = _sampleSegment(
        field,
        {'frame': end, 'value': release[field], 'easing': 'linear'},
        keys != null && index + 1 < keys.length
            ? keys[index + 1].toJson()
            : null,
        frame,
      );
    }
  }

  Json objectsBeforePath(String id, num frame, String excluded) {
    final object = cloneJson(_baseObjects[id]!);
    for (final track in tracks[id]!) {
      object[track.property] = samplePropertyTrack(
        track,
        frame,
        base: object[track.property],
      );
    }
    for (final path in _paths[id] ?? const <MotionPath>[]) {
      if (path.id == excluded || path.end > frame) {
        continue;
      }
      final manualRotation = tracks[id]!.any(
        (t) =>
            t.property == 'rotation' &&
            t.keys.any((k) => k.frame >= path.end && k.frame <= frame),
      );
      if (path.orient && !manualRotation) {
        object['rotation'] = yawQuaternion(
          path.sample(path.end, quaternionYaw(object['rotation'])).yaw,
        );
      }
    }
    return object;
  }

  List<double> target(Json descriptor, num frame) {
    switch (descriptor['type']) {
      case 'point':
        return _list(descriptor['position']);
      case 'object':
        return objectWorldPoint(
          object(descriptor['object_id'], frame),
          _list(descriptor['offset']),
        );
      case 'bone':
        return boneWorldPoint(
          object(descriptor['actor_id'], frame),
          descriptor['bone'],
          descriptor['offset'],
        );
      default:
        invalid('camera_target.type', 'unknown_value');
    }
  }

  Json camera(String id, num frame) => cloneJson(_camera(id, frame));

  Json _camera(String id, num frame) {
    number(frame, 'frame', 0, document.durationFrames);
    try {
      return _cameras[id]!.sample(frame);
    } on DocumentError catch (error) {
      invalid('frame[$frame].cameras.$id.${error.path}', error.reason);
    }
  }

  FrameSample sample(num frame) {
    number(frame, 'frame', 0, document.durationFrames);
    final os = objects(frame);
    final light = lighting(frame);
    return FrameSample(
      // 隔离道具的可变向量和材质，逐帧无需经 JSON 编解码复制。
      [
        for (final o in os)
          if (o['kind'] == 'prop' && !o.containsKey('attachments'))
            {
              ...o,
              for (final key in const [
                'position',
                'rotation',
                'scale',
                'pivot_m',
                'local_size_m',
              ])
                if (o[key] case final List values) key: List.of(values),
              if (o['model_lights'] case final Json lights)
                'model_lights': {
                  ...lights,
                  'overrides': [
                    for (final entry in lights['overrides']) Json.of(entry),
                  ],
                },
              if (o['material'] case final Json m) 'material': Json.of(m),
            }
          else
            cloneJson(o),
      ],
      {for (final id in _baseCameras.keys) id: camera(id, frame)},
      {
        for (final o in os.where((o) => o['kind'] == 'actor'))
          o['id']: poseBones(ActorPose.fromJson(o['pose'])),
      },
      light,
      document.cameraAt(frame),
    );
  }

  Json lighting(num frame) {
    final lighting = document.lighting;
    for (final t in tracks[document.id]!) {
      final key = t.property.substring('lighting.'.length);
      lighting[key] = samplePropertyTrack(t, frame, base: lighting[key]);
    }
    return lighting;
  }

  // 校验不需要生成可编辑的帧副本。静态目标只在首帧验证；末次变化后
  // 所有依赖（含未启用机位及其动态目标）都保持，对余下帧结论相同。
  void auditFrame(int frame) {
    for (final id in frame == 0 ? _baseObjects.keys : _animatedObjects) {
      if (frame <= _objectEnds[id]!) {
        object(id, frame);
      }
    }
    if (frame == 0 || tracks[document.id]!.isNotEmpty) {
      lighting(frame);
    }
    for (final id in frame == 0 ? _baseCameras.keys : _animatedCameras) {
      if (frame <= cameraLastChange(id)) {
        _camera(id, frame);
      }
    }
  }

  void audit() {
    for (var frame = 0; frame <= lastChange; frame++) {
      auditFrame(frame);
    }
  }
}

List<double> _list(List value) => [
  for (final n in value) (n as num).toDouble(),
];
List<double> _add(List a, List b) => [
  for (var i = 0; i < 3; i++) (a[i] as num).toDouble() + b[i],
];
List<double> _sub(List a, List b) => [
  for (var i = 0; i < 3; i++) (a[i] as num).toDouble() - b[i],
];
List<double> _scale(List a, double scale) => [
  for (final n in a) (n as num) * scale,
];

class _CameraPlan {
  final AnimationPlan plan;
  final Json base;
  late final List<CameraMove> moves =
      plan.document.cameraMoves.where((m) => m.cameraId == base['id']).toList()
        ..sort((a, b) => a.start.compareTo(b.start));
  final List<Json> _anchors = [];
  // 每台机位最多保留 32 个未滚转朝向和一个完整的最近帧。
  // 只从整数帧传递朝向，分数帧预览不参与后续采样。
  final _checkpoints = <Json>[];
  late final int _step = math.max(1, (lastChange / 32).ceil());
  int _latest = -1;
  Json? _last;
  late final int lastChange = _lastChange();

  int _lastChange() {
    int targetEnd(Json descriptor) => switch (descriptor['type']) {
      'object' => plan._objectEnd(descriptor['object_id'], transformOnly: true),
      'bone' => plan._objectEnds[descriptor['actor_id']]!,
      _ => 0,
    };
    var end = base['orientation_mode'] == 'look_at'
        ? targetEnd(base['camera_target'])
        : 0;
    for (final track in tracks) {
      end = math.max(end, track.keys.last.frame);
      if (track.property == 'camera_target') {
        for (final key in track.keys) {
          end = math.max(end, targetEnd(key.value));
        }
      }
    }
    for (final move in moves) {
      end = math.max(end, move.end);
    }
    return end;
  }

  final Map<String, Json> _focusEnds = {};
  _CameraPlan(this.plan, this.base);
  List<PropertyTrack> get tracks => plan.tracks[base['id']]!;
  Json _manual(num frame) {
    final result = Json.of(base);
    for (final t in tracks) {
      final property = t.property;
      if (property == 'camera_target') {
        result['target'] = samplePropertyTrack(
          t,
          frame,
          base: plan.target(base['camera_target'], frame),
          targetAt: (v) => plan.target(v, frame),
        );
      } else {
        result[property] = samplePropertyTrack(
          t,
          frame,
          base: result[property],
        );
      }
    }
    if (base['orientation_mode'] == 'look_at') {
      result['target'] ??= plan.target(base['camera_target'], frame);
    } else {
      result['target'] = _add(
        result['position'],
        rotateVector(result['rotation'], [0, 0, -1]),
      );
    }
    return result;
  }

  Json _raw(num frame, int count) {
    final result = _manual(frame);
    for (var i = 0; i < count; i++) {
      final move = moves[i];
      if (move.start > frame) {
        break;
      }
      final value = move.kind == 'rack_focus' && frame >= move.end
          ? _focusEnds.putIfAbsent(
              move.id,
              () => _apply(move, _anchors[i], move.end, _raw(move.end, i)),
            )
          : _apply(move, _anchors[i], math.min(frame, move.end), result);
      for (final channel in moveChannels(move.kind, base['orientation_mode'])) {
        final overridden = tracks.any(
          (t) =>
              t.property == channel &&
              t.keys.any((k) => k.frame >= move.end && k.frame <= frame),
        );
        if (!overridden) {
          result[channel == 'camera_target' ? 'target' : channel] =
              value[channel == 'camera_target' ? 'target' : channel];
        }
      }
    }
    if (base['orientation_mode'] == 'free') {
      result['target'] = _add(
        result['position'],
        rotateVector(result['rotation'], [0, 0, -1]),
      );
    }
    return result;
  }

  Json sample(num frame) {
    final at = math.min(frame, lastChange);
    final integer = at.floor();
    if (_latest != integer) {
      var start = math.min(integer ~/ _step, _checkpoints.length) * _step;
      Json? previous = start == 0 ? null : _checkpoints[start ~/ _step - 1];
      if (_latest >= start && _latest < integer) {
        start = _latest + 1;
        previous = _last;
      }
      for (var f = start; f <= integer; f++) {
        // 只在运镜起点编译锚点；此前的整数帧与未加入本段运镜时完全一致。
        while (_anchors.length < moves.length &&
            moves[_anchors.length].start == f) {
          final anchor = _raw(f, _anchors.length);
          _orient(anchor, previous);
          _anchors.add(anchor);
        }
        final raw = _raw(f, _anchors.length);
        _orient(raw, previous);
        validateCamera(raw, 'frame[$f].cameras.${base['id']}');
        if (f + 1 == (_checkpoints.length + 1) * _step && f < lastChange) {
          _checkpoints.add({
            '_forward': raw['_forward'],
            '_reference_up': raw['_reference_up'],
          });
        }
        previous = raw;
      }
      _latest = integer;
      _last = previous!;
    }
    if (at == integer) {
      return _last!;
    }
    final raw = _raw(at, _anchors.length);
    _orient(raw, _last);
    validateCamera(raw, 'frame[$at].cameras.${base['id']}');
    return raw;
  }

  void _orient(Json camera, Json? previous) {
    if (base['orientation_mode'] == 'free') {
      camera['up'] = rotateVector(camera['rotation'], [0, 1, 0]);
      return;
    }
    final forward = unitDirection(
      _sub(camera['target'], camera['position']),
      'camera.forward',
    );
    List<double> up;
    if (previous == null) {
      up = _list(base['reference_up']);
    } else {
      // Transport the unrolled frame along the shortest forward-vector arc.
      final prior = _list(previous['_forward']);
      final cross = [
        prior[1] * forward[2] - prior[2] * forward[1],
        prior[2] * forward[0] - prior[0] * forward[2],
        prior[0] * forward[1] - prior[1] * forward[0],
      ];
      final dot = List.generate(
        3,
        (i) => prior[i] * forward[i],
      ).reduce((a, b) => a + b).clamp(-1.0, 1.0);
      up = _list(previous['_reference_up']);
      if (dot > -0.999999 && cross.any((v) => v.abs() > 1e-12)) {
        up = rotateVector(
          normalizeQuaternion([...cross, 1 + dot], 'camera.transport'),
          up,
        );
      }
    }
    final unrolled = lookQuaternion(forward, up);
    camera['_forward'] = forward;
    camera['_reference_up'] = rotateVector(unrolled, [0, 1, 0]);
    final roll = (camera['roll'] as num) * math.pi / 180;
    camera['rotation'] = multiplyQuaternion(unrolled, [
      0,
      0,
      -math.sin(roll / 2),
      math.cos(roll / 2),
    ]);
    camera['up'] = rotateVector(camera['rotation'], [0, 1, 0]);
    vector(camera['target'], 'camera.target', cameraPositionLimit);
  }

  Json _apply(CameraMove move, Json anchor, num frame, Json current) {
    final result = Json.of(anchor);
    final start = move.start;
    final t = ((frame - start) / (move.end - start)).clamp(0, 1).toDouble();
    final u = smooth(t);
    var p = _list(anchor['position']), target = _list(anchor['target']);
    final forward = rotateVector(anchor['rotation'], [0, 0, -1]);
    final up = rotateVector(anchor['rotation'], [0, 1, 0]);
    final right = rotateVector(anchor['rotation'], [1, 0, 0]);
    void turn(List<double> axis, double angle) {
      final q = [..._scale(axis, math.sin(angle / 2)), math.cos(angle / 2)];
      target = _add(p, rotateVector(q, _sub(target, p)));
      result['rotation'] = multiplyQuaternion(q, anchor['rotation']);
    }

    Json subjectDescriptor() {
      final targetTrack = tracks
          .where((t) => t.property == 'camera_target')
          .firstOrNull;
      final index = targetTrack == null ? -1 : targetTrack.keyAt(frame);
      return index < 0 ? base['camera_target'] : targetTrack!.keys[index].value;
    }

    List<double> subject(num f) {
      final descriptor = subjectDescriptor();
      if (descriptor['type'] == 'point') {
        invalid('camera_moves.${move.id}', 'subject_target_required');
      }
      return _list(_manual(f)['target']);
    }

    switch (move.kind) {
      case 'static':
        break;
      case 'pan_l' || 'pan_r':
        turn(up, (move.kind == 'pan_l' ? 1 : -1) * u * math.pi / 6);
      case 'tilt_u' || 'tilt_d':
        turn(right, (move.kind == 'tilt_u' ? 1 : -1) * u * math.pi / 12);
      case 'dolly_in' || 'dolly_out':
        final step = _scale(
          forward,
          (move.kind == 'dolly_in' ? 1.5 : -1.5) * u,
        );
        p = _add(p, step);
        target = _add(target, step);
      case 'truck_l' || 'truck_r' || 'slide_reveal':
        final step = _scale(right, (move.kind == 'truck_l' ? -1.5 : 1.5) * u);
        p = _add(p, step);
        target = _add(target, step);
      case 'foreground_pass':
        p = _add(p, _scale(right, 1.5 * u));
        target = subject(frame);
      case 'fly_through':
        final step = _scale(forward, 5 * t * t);
        p = _add(p, step);
        target = _add(target, step);
      case 'whip_pan':
        turn(up, -smooth((t / 0.35).clamp(0, 1)) * math.pi / 2);
      case 'handheld':
        // Analytic noise keeps seeks reproducible and settles at both boundaries.
        final envelope = math.pow(math.sin(math.pi * t), 2).toDouble();
        final seconds = (frame - start) / plan.document.fps;
        final sway = envelope * math.sin(seconds * 7.3);
        final bob = envelope * math.sin(seconds * 11.7);
        final step = _add(_scale(right, 0.025 * sway), _scale(up, 0.018 * bob));
        p = _add(p, step);
        target = _add(target, step);
        final q = multiplyQuaternion(
          [..._scale(up, math.sin(0.008 * sway)), math.cos(0.008 * sway)],
          [..._scale(right, math.sin(0.006 * bob)), math.cos(0.006 * bob)],
        );
        target = _add(p, rotateVector(q, _sub(target, p)));
        result['rotation'] = multiplyQuaternion(q, anchor['rotation']);
      case 'zoom_in':
        result['focal_length_mm'] = math.min(
          120,
          (anchor['focal_length_mm'] as num) * (1 + u),
        );
      case 'zoom_out':
        result['focal_length_mm'] = math.max(
          18,
          (anchor['focal_length_mm'] as num) / (1 + u),
        );
      case 'crash_zoom':
        result['focal_length_mm'] = math.min(
          120,
          (anchor['focal_length_mm'] as num) *
              (1 + 2 * smooth((t / 0.35).clamp(0, 1))),
        );
      case 'follow_pan':
        target = subject(frame);
      case 'rack_focus':
        final offset = _sub(subject(frame), current['position']);
        final focusForward = unitDirection(
          _sub(current['target'], current['position']),
          'camera.focus',
        );
        final depth = List.generate(
          3,
          (i) => offset[i] * focusForward[i],
        ).reduce((a, b) => a + b).clamp(0.2, 200.0);
        final initial = anchor['focus_distance_m'] as num;
        result['focus_distance_m'] = initial + (depth - initial) * u;
        final aperture = anchor['aperture_fstop'] as num;
        result['aperture_fstop'] = aperture > 0 ? aperture : 2.8;
      case 'follow':
        p = _add(p, _sub(subject(frame), subject(start)));
        target = subject(frame);
      case 'lead':
        final descriptor = subjectDescriptor();
        final id = descriptor['object_id'] ?? descriptor['actor_id'];
        final actor = plan.object(id, frame);
        final initial = plan.object(id, start);
        final deltaYaw =
            quaternionYaw(actor['rotation']) -
            quaternionYaw(initial['rotation']);
        p = _add(
          subject(frame),
          rotateVector(yawQuaternion(deltaYaw), _sub(p, subject(start))),
        );
        target = subject(frame);
      case 'side_follow':
        final descriptor = subjectDescriptor();
        final id = descriptor['object_id'] ?? descriptor['actor_id'];
        final initial = plan.object(id, start);
        final actor = plan.object(id, frame);
        final offset = _sub(p, subject(start));
        final radius = math.sqrt(offset[0] * offset[0] + offset[2] * offset[2]);
        final initialLocal = rotateVector(
          yawQuaternion(-quaternionYaw(initial['rotation'])),
          offset,
        );
        // Enter the side position continuously instead of snapping at the cut.
        final initialAngle = math.atan2(initialLocal[0], initialLocal[2]);
        final delta = math.atan2(
          math.sin(math.pi / 2 - initialAngle),
          math.cos(math.pi / 2 - initialAngle),
        );
        final angle = initialAngle + delta * u;
        final distance = radius + (math.max(0.5, radius) - radius) * u;
        final local = [
          math.sin(angle) * distance,
          initialLocal[1],
          math.cos(angle) * distance,
        ];
        p = _add(
          subject(frame),
          rotateVector(yawQuaternion(quaternionYaw(actor['rotation'])), local),
        );
        target = subject(frame);
      case 'orbit' || 'orbit_half' || 'orbit_full':
        final angle = switch (move.kind) {
          'orbit_half' => math.pi,
          'orbit_full' => 2 * math.pi,
          _ => math.pi / 2,
        };
        p = _add(
          subject(frame),
          rotateVector(yawQuaternion(u * angle), _sub(p, subject(start))),
        );
        target = subject(frame);
      case 'crane_up' || 'crane_down':
        final lift = _scale(up, (move.kind == 'crane_up' ? 1.2 : -1.2) * u);
        p = _add(p, lift);
        target = _add(target, lift);
      case 'rise_out':
        p = _add(_add(p, _scale(forward, -2 * u)), _scale(up, 1.5 * u));
      case 'spiral_up' || 'spiral_down':
        final center = target;
        p = _add(
          center,
          rotateVector(yawQuaternion(u * math.pi), _sub(p, center)),
        );
        p = _add(p, [0, (move.kind == 'spiral_up' ? 1.5 : -1.5) * u, 0]);
        result['rotation'] = lookQuaternion(_sub(target, p), up);
      case 'aerial':
        final horizontal = [forward[0], 0.0, forward[2]];
        final length = math.sqrt(
          horizontal[0] * horizontal[0] + horizontal[2] * horizontal[2],
        );
        // At a vertical view, camera-up defines the screen-forward flight axis.
        final direction = length > 1e-6
            ? _scale(horizontal, 1 / length)
            : unitDirection([up[0], 0, up[2]], 'camera.aerial');
        final step = _scale(direction, 4 * u);
        p = _add(p, step);
        target = _add(target, step);
      case 'dive' || 'fpv':
        final center = subject(frame);
        final offset = _sub(p, subject(start));
        p = _add(center, _scale(offset, 1 - 0.65 * u));
        if (move.kind == 'fpv') {
          final wave = math.sin(2 * math.pi * t) * math.sin(math.pi * t);
          p = _add(p, _add(_scale(right, 0.6 * wave), _scale(up, 0.3 * wave)));
        }
        target = center;
    }
    result['position'] = p;
    result['target'] = target;
    return result;
  }
}
