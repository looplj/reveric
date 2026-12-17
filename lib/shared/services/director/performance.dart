// 职责: 将演员动作一次性编译为可单独编辑的姿势关键帧及带朝向的走位路径。
// 关联文件:
//   lib/shared/services/director/commands.dart
//   lib/shared/services/director/navigation.dart
//   lib/shared/models/director/rig.dart
//   lib/shared/models/director/sampling.dart
import 'dart:math' as math;

import 'package:uuid/uuid.dart';

import '../../models/director/document.dart';
import '../../models/director/pose.dart';
import '../../models/director/presets.dart';
import '../../models/director/properties.dart';
import '../../models/director/rig.dart';
import '../../models/director/sampling.dart';
import 'commands.dart';
import 'navigation.dart';

void performActor(
  CommandHistory history, {
  required String actorId,
  required String action,
  required int start,
  required int end,
  List<double>? destination,
}) {
  final doc = history.document;
  if (start < 0 || end <= start || end > doc.durationFrames) {
    invalid('interval', 'invalid_interval');
  }
  choice(action, 'action', poseIds);
  final moving = action == 'walk' || action == 'run';
  if (moving != (destination != null)) {
    invalid('destination', moving ? 'required' : 'unexpected');
  }
  final objects = sampleDocument(doc, start).objects;
  final actor = objects
      .where((o) => o['id'] == actorId && o['kind'] == 'actor')
      .firstOrNull;
  if (actor == null) {
    invalid('actor_id', 'actor_required');
  }
  final geometry = actor['geometry_key'] as String;
  final keys = <Json>[];
  void key(int frame, Json value, String easing) {
    keys.add({'frame': frame, 'value': value, 'easing': easing});
  }

  key(start, actor['pose'], 'smoothstep');
  Json? path;
  if (destination != null) {
    vector(destination, 'destination', objectPositionLimit);
    final from = (actor['position'] as List)
        .map((p) => (p as num).toDouble())
        .toList();
    if (end - start < 2) {
      invalid('destination', 'ground_path_required');
    }
    final scale = (actor['scale'][1] as num).toDouble();
    final origin = (from[0], from[2]), goal = (destination[0], destination[2]);
    final navigation = StageNavigation(
      doc.world,
      // 手持道具会跟随本人移动，不属于阻挡自身走位的静态布景。
      objects
          .where((o) => attachmentAt(o, start)?['actor_id'] != actorId)
          .toList(),
      ground: from[1],
      origin: origin,
      height: 1.85 * scale,
      radius:
          .36 *
          math.max<double>(
            (actor['scale'][0] as num).toDouble(),
            (actor['scale'][2] as num).toDouble(),
          ),
    );
    // 界面沿用起点 Y，连续剧本也可按同一地面标高填写。实际路径
    // 随桥面升降，接受对应的真实终点 Y，不放宽平地动作的高度约束。
    final base = navigation.groundLevel(origin, from[1]);
    final y = destination[1];
    if ((y - from[1]).abs() > .00001 &&
        (y - base).abs() > .00001 &&
        (y - (base + navigation.bridgeHeight(goal))).abs() > .00001) {
      invalid('destination', 'ground_path_required');
    }
    final route = navigation.route(origin, goal);
    if (route == null || route.length < 2) {
      invalid('destination', 'blocked_or_empty_path');
    }
    path = {
      'id': const Uuid().v4(),
      'target_id': actorId,
      'kind': 'pencil',
      'start_frame': start,
      'end_frame': end,
      'easing': 'linear',
      'orient_to_path': true,
      'geometry': {
        'closed': false,
        'points': navigation.groundPath(route, ground: from[1]),
      },
    };
    var length = 0.0;
    for (var i = 1; i < route.length; i++) {
      length += floorDistance(route[i - 1], route[i]);
    }
    final running = action == 'run';
    final steps = (length / ((running ? 1.1 : .68) * scale)).round().clamp(
      1,
      end - start - 1,
    );
    // 步幅跟随路径长度，左右交替。相邻动作共用边界关键帧。
    final poses = [
      for (final sign in [1, -1]) _stride(geometry, running, sign),
    ];
    for (var i = 0; i < steps; i++) {
      key(
        start + ((i + 1) * (end - start) / (steps + 1)).round(),
        poses[i % 2],
        'smoothstep',
      );
    }
    key(end, ActorPose.standing().toJson(), 'hold');
  } else {
    key(end, posePreset(action, geometry).toJson(), 'hold');
  }
  history.execute((j) {
    final tracks = j['tracks'] as List;
    final existing = tracks
        .where((t) => t['target_id'] == actorId && t['property'] == 'pose')
        .firstOrNull;
    if (existing == null) {
      tracks.add({
        'id': const Uuid().v4(),
        'target_id': actorId,
        'property': 'pose',
        'keys': keys,
      });
    } else {
      final original = existing['keys'] as List;
      // 不覆盖手工关键帧，也不把已有插值段在中途切开。
      if (original.any((k) => k['frame'] > start && k['frame'] <= end)) {
        invalid('pose', 'occupied_interval');
      }
      final before = original.where((k) => k['frame'] <= start).lastOrNull;
      if (before != null &&
          before['easing'] != 'hold' &&
          original.any((k) => k['frame'] > start)) {
        invalid('pose', 'occupied_interval');
      }
      original.removeWhere((k) => k['frame'] == start);
      original.addAll(keys);
      original.sort((a, b) => (a['frame'] as int).compareTo(b['frame']));
    }
    if (path != null) {
      (j['motion_paths'] as List).add(path);
    }
  });
}

Json _stride(String geometry, bool running, int sign) {
  final angle = sign * (running ? 37 : 21);
  return supportedPose(
    geometry,
    ActorPose.standing().withValues({
      'left_hip_raise': angle,
      'right_hip_raise': -angle,
      'left_shoulder_raise': -angle,
      'right_shoulder_raise': angle,
      'left_knee_bend': sign < 0 ? (running ? 64 : 21) : 8,
      'right_knee_bend': sign > 0 ? (running ? 64 : 21) : 8,
      'left_elbow_bend': running ? 78 : 17,
      'right_elbow_bend': running ? 78 : 17,
      'torso_pitch': running ? 9 : 2,
      'torso_yaw': sign * 5,
    }),
  ).toJson();
}
