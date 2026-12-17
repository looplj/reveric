// 职责: 把导演工具的角色和表演节拍编译成可编辑的站位、表演、机位与切镜。
// 关联文件:
//   lib/shared/services/director/batch_commands.dart
//   lib/shared/services/director/performance.dart
//   lib/shared/services/director/navigation.dart
//   lib/shared/models/director/document.dart
import 'dart:math' as math;

import 'package:uuid/uuid.dart';

import '../../models/director/document.dart';
import '../../models/director/pose.dart';
import '../../models/director/presets.dart';
import '../../models/director/properties.dart';
import '../../models/director/sampling.dart';
import 'commands.dart';
import 'navigation.dart';
import 'performance.dart';

List<double> scriptPosition(dynamic value, String path) {
  vector(value, path, objectPositionLimit);
  return [for (final n in value as List) (n as num).toDouble()];
}

List<Json> _entries(Json command, String key) {
  final values = command[key];
  if (values is! List || values.isEmpty || values.any((e) => e is! Json)) {
    invalid(key, 'expected_nonempty_object_array');
  }
  return values.cast<Json>();
}

typedef _Beat = ({
  String actor,
  String? listener,
  String? line,
  String? action,
  List<double>? destination,
  int start,
  int end,
});

/// 草稿编译成功后再写一次历史，避免后续走位或机位无解时留下半场戏。
void stageScript(CommandHistory history, Json command) {
  final doc = history.document;
  if (doc.objects.isNotEmpty ||
      doc.tracks.isNotEmpty ||
      doc.moves.isNotEmpty ||
      doc.paths.isNotEmpty ||
      doc.cuts.isNotEmpty ||
      doc.cameras.length != 1) {
    invalid('stage_script', 'empty_stage_required');
  }
  var world = doc.world;
  if (command.containsKey('template')) {
    choice(command['template'], 'template', worldTemplates);
    if (world != null && world['template'] != command['template']) {
      invalid('template', 'world_already_set');
    }
    world ??= newWorld(command['template']);
  }
  final navigation = StageNavigation(world, const []);
  final cast = _entries(command, 'cast');
  final people = <String, Json>{};
  final positions = <String, List<double>>{};
  for (final (i, member) in cast.indexed) {
    final p = 'cast[$i]';
    exactFields(
      member,
      p,
      'name geometry_key',
      optional: 'position catalog_id',
    );
    label(member['name'], '$p.name', 40);
    choice(member['geometry_key'], '$p.geometry_key', actorGeometries);
    final String name = member['name'];
    if (people.containsKey(name)) {
      invalid('$p.name', 'duplicate_actor');
    }
    final pos = member.containsKey('position')
        ? scriptPosition(member['position'], '$p.position')
        : [
            cast.length == 1
                ? 0.0
                : i.isEven
                ? -.95
                : .95,
            0.0,
            -(i ~/ 2) * 1.6,
          ];
    final floor = (pos[0], pos[2]);
    if (!navigation.clear(floor, floor) ||
        positions.values.any(
          (other) => floorDistance(floor, (other[0], other[2])) < .65,
        )) {
      invalid('$p.position', 'occupied_position');
    }
    positions[name] = pos;
    people[name] = {
      'id': const Uuid().v4(),
      'kind': 'actor',
      'name': name,
      'geometry_key': member['geometry_key'],
      if (member.containsKey('catalog_id')) 'catalog_id': member['catalog_id'],
      'position': pos,
      'rotation': yawQuaternion(
        cast.length == 1
            ? 0
            : i.isEven
            ? 1.24
            : -1.24,
      ),
      'scale': [1, 1, 1],
      'visible': true,
      'color': const ['#367AB8', '#CF4B52', '#35816B', '#BA7732'][i % 4],
      'pose': ActorPose.standing().toJson(),
    };
  }
  var frame = doc.fps;
  final beats = <_Beat>[];
  for (final (i, b) in _entries(command, 'beats').indexed) {
    final p = 'beats[$i]';
    exactFields(b, p, 'actor', optional: 'to line action destination seconds');
    if (!people.containsKey(b['actor'])) {
      invalid('$p.actor', 'unknown_actor');
    }
    final String actor = b['actor'];
    if (b.containsKey('to') &&
        (!people.containsKey(b['to']) || b['to'] == actor)) {
      invalid('$p.to', 'expected_other_actor');
    }
    if (!b.containsKey('action') && !b.containsKey('line')) {
      invalid(p, 'line_or_action_required');
    }
    if (b.containsKey('line')) {
      label(b['line'], '$p.line', 1000);
    }
    if (b.containsKey('action')) {
      choice(b['action'], '$p.action', poseIds);
    }
    final String? action = b['action'], line = b['line'];
    final moving = action == 'walk' || action == 'run';
    if (moving != b.containsKey('destination')) {
      invalid('$p.destination', moving ? 'required' : 'unexpected');
    }
    final destination = moving
        ? scriptPosition(b['destination'], '$p.destination')
        : null;
    var seconds = math.max(1.2, (line?.runes.length ?? 0) / 4.5 + .5);
    if (destination != null) {
      final from = positions[actor]!;
      final dist = floorDistance(
        (from[0], from[2]),
        (destination[0], destination[2]),
      );
      seconds = math.max(seconds, dist / (action == 'run' ? 3.4 : 1.4));
      positions[actor] = destination;
    }
    if (b.containsKey('seconds')) {
      seconds = number(
        b['seconds'],
        '$p.seconds',
        .25,
        DirectorDocument.maxFrames / doc.fps,
      ).toDouble();
    }
    final end = frame + (seconds * doc.fps).round();
    final listener =
        b['to'] ??
        (cast.length == 2
            ? people.keys.firstWhere((key) => key != actor)
            : null);
    beats.add((
      actor: actor,
      listener: listener as String?,
      line: line,
      action: action,
      destination: destination,
      start: frame,
      end: end,
    ));
    frame = end;
  }
  final draft = CommandHistory(
    doc.mutate((j) {
      if (world != null) {
        j['world'] = world;
      }
      j['objects'] = people.values.toList();
      j['duration_frames'] = frame;
    }),
  );
  try {
    for (final b in beats) {
      if (b.action != null) {
        performActor(
          draft,
          actorId: people[b.actor]!['id'],
          action: b.action!,
          start: b.start,
          end: b.end,
          destination: b.destination,
        );
      }
    }
    final staged = draft.document;
    final shots = _Coverage(staged, navigation);
    shots.establish();
    for (final b in beats) {
      shots.cover(b, people);
    }
    final result = staged.mutate((j) {
      (j['cameras'] as List).addAll(shots.cameras);
      j['camera_cuts'] = shots.cuts;
    });
    // 无编辑器的 AI 保存没有 validateEdit 回调，先让全部机位完成首帧求值。
    sampleDocument(result, 0);
    history.execute((j) => j.addAll(result.toJson()));
  } finally {
    draft.dispose();
  }
}

class _Coverage {
  final DirectorDocument doc;
  final StageNavigation navigation;
  final cameras = <Json>[], cuts = <Json>[];
  _Coverage(this.doc, this.navigation);

  void _cut(int frame, Json camera, String? caption) {
    cameras.add(camera);
    cuts.add({
      'id': const Uuid().v4(),
      'frame': frame,
      'camera_id': camera['id'],
      'caption': ?caption,
    });
  }

  void establish() {
    final positions = doc.objects
        .map((o) => scriptPosition(o['position'], 'position'))
        .toList();
    final xs = positions.map((p) => p[0]),
        ys = positions.map((p) => p[1]),
        zs = positions.map((p) => p[2]);
    final x = (xs.reduce(math.min) + xs.reduce(math.max)) / 2;
    final y = (ys.reduce(math.min) + ys.reduce(math.max)) / 2 + 1;
    final z = (zs.reduce(math.min) + zs.reduce(math.max)) / 2;
    final halfWidth = xs.reduce(math.max) - x + .6;
    final halfHeight = y - ys.reduce(math.min);
    // 24 mm 传感器、22 mm 焦距，按最近一排的视锥估算距离并留出边缘。
    final distance = math.max(
      3.6,
      2 * math.max(halfHeight, halfWidth * doc.height / doc.width),
    );
    final eye =
        [
              (x, zs.reduce(math.max) + distance),
              (x, zs.reduce(math.min) - distance),
            ]
            .where(
              (p) =>
                  p.$2.abs() <= cameraPositionLimit &&
                  positions.every((o) => navigation.clear(p, (o[0], o[2]))),
            )
            .firstOrNull;
    if (eye == null) {
      invalid('stage_script', 'no_clear_establishing_camera');
    }
    final far = _far(zs.map((v) => (v - eye.$2).abs()).reduce(math.max));
    _cut(
      0,
      DirectorDocument.newCamera('01', [eye.$1, y, eye.$2], [x, y, z], 22)
        ..['far'] = far,
      null,
    );
  }

  double _far(double depth) {
    final far = math.max(200.0, depth + 2);
    if (far > cameraOpticsRanges['far']!.$2) {
      invalid('stage_script', 'camera_depth_out_of_range');
    }
    return far;
  }

  // 所有机位都从首帧连续求朝向。镜头未切入时也须避开目标的完整路线，
  // 否则过顶会让朝向与参考上方向共线。步长小于安全距离的一半。
  final _travel = <String, List<FloorPoint>>{};
  List<FloorPoint> _trajectory(String id) => _travel.putIfAbsent(id, () {
    final origin = scriptPosition(
      animationPlan(doc).object(id, 0)['position'],
      'position',
    );
    final points = <FloorPoint>[(origin[0], origin[2])];
    for (final path in doc.samplingPaths.where((p) => p.targetId == id)) {
      final steps = (path.length / .25).ceil();
      for (var i = 1; i <= steps; i++) {
        final position = path
            .sample(path.start + (path.end - path.start) * i / steps, 0)
            .position;
        points.add((position[0], position[2]));
      }
    }
    return points;
  });

  void cover(_Beat beat, Map<String, Json> people) {
    final String actor = people[beat.actor]!['id'];
    final String? listener = people[beat.listener]?['id'];
    final caption = beat.line == null ? null : '${beat.actor} · ${beat.line}';
    _subject(
      beat.start,
      actor,
      listener,
      caption,
      moving: beat.destination != null,
    );
    final length = beat.end - beat.start;
    if (listener != null && caption != null && length >= doc.fps * 4) {
      _subject(
        beat.start + length * 2 ~/ 3,
        listener,
        actor,
        caption,
        reaction: true,
      );
    }
  }

  void _subject(
    int frame,
    String id,
    String? partner,
    String? caption, {
    bool moving = false,
    bool reaction = false,
  }) {
    final plan = animationPlan(doc);
    FloorPoint at(String actor) {
      final pos = scriptPosition(
        plan.object(actor, frame)['position'],
        'position',
      );
      return (pos[0], pos[2]);
    }

    final subject = at(id);
    final other = partner == null ? null : at(partner);
    final baseY = (plan.object(id, frame)['position'][1] as num).toDouble();
    final travel = _trajectory(id);
    // 逐段检查整条移动路线，避免演员跨过机位或被弯道后的布景遮挡。
    final route = <FloorPoint>[subject];
    if (moving) {
      final path = doc.samplingPaths.singleWhere(
        (p) => p.targetId == id && p.start == frame,
      );
      final steps = (path.length / .25).ceil();
      for (var i = 1; i <= steps; i++) {
        final position = path
            .sample(frame + (path.end - frame) * i / steps, 0)
            .position;
        route.add((position[0], position[2]));
      }
    }
    final candidates = <FloorPoint>[];
    if (other != null && !moving) {
      // 反打保持摄影机在对话轴同一侧，让听者的肩膀留在画面边缘。
      final d = floorDistance(subject, other);
      if (d > .2 && (reaction || d <= 4)) {
        final dx = (other.$1 - subject.$1) / d,
            dz = (other.$2 - subject.$2) / d;
        final side = dx >= 0 ? 1.0 : -1.0;
        candidates.add((
          reaction
              ? subject.$1 + 1.35 * dx - .68 * dz * side
              : other.$1 + .75 * dx - .36 * dz * side,
          reaction
              ? subject.$2 + 1.35 * dz + .68 * dx * side
              : other.$2 + .75 * dz + .36 * dx * side,
        ));
      }
    }
    for (final anchor in [if (moving) route.last, subject]) {
      for (final angle in [
        0.0,
        .65,
        -.65,
        math.pi,
        math.pi / 2,
        -math.pi / 2,
      ]) {
        final dist = moving ? 3.6 : 2.4;
        candidates.add((
          anchor.$1 + math.sin(angle) * dist,
          anchor.$2 + math.cos(angle) * dist,
        ));
      }
    }
    final eye = candidates
        .where(
          (p) =>
              p.$1.abs() <= cameraPositionLimit &&
              p.$2.abs() <= cameraPositionLimit &&
              travel.every((point) => floorDistance(p, point) >= .6) &&
              route.every(
                (target) =>
                    floorDistance(p, target) >= (moving ? 2.65 : 1.2) &&
                    navigation.clear(p, target),
              ),
        )
        .firstOrNull;
    if (eye == null) {
      invalid('stage_script', 'no_clear_camera');
    }
    final camera =
        DirectorDocument.newCamera(
            (cameras.length + 1).toString().padLeft(2, '0'),
            [eye.$1, baseY + 1.57, eye.$2],
            [0, 0, 0],
            moving
                ? 26
                : reaction
                ? 54
                : 42,
          )
          ..['far'] = _far(
            route.map((point) => floorDistance(eye, point)).reduce(math.max),
          )
          ..['camera_target'] = {
            'type': 'object',
            'object_id': id,
            'offset': [
              0,
              moving
                  ? 1.0
                  : reaction
                  ? 1.57
                  : 1.4,
              0,
            ],
          };
    _cut(frame, camera, caption);
  }
}
