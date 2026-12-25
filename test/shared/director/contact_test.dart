// 职责: 验证道具与骨骼代理的间隙、命中时机、显隐、预算及只读行为。
// 关联文件:
//   lib/shared/services/director/contact.dart
//   lib/shared/services/director/commands.dart
//   lib/shared/models/director/sampling.dart
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/director/sampling.dart';
import 'package:reveric/shared/services/director/batch_commands.dart';
import 'package:reveric/shared/services/director/commands.dart';
import 'package:reveric/shared/services/director/contact.dart';
import 'package:reveric/shared/services/director/navigation.dart';

void main() {
  late CommandHistory h;
  late Json from, to;

  setUp(() {
    h = CommandHistory(DirectorDocument.blank('Contact'));
    h.addObject('prop.cube.v1', 'Left');
    h.addObject('prop.cube.v1', 'Right');
    from = {'object_id': h.document.objects.first['id']};
    to = {'object_id': h.document.objects.last['id']};
  });
  tearDown(() => h.dispose());

  Json inspect([Json patch = const {}]) {
    final result = inspectContacts(h.document, [
      {'from': from, 'to': to, 'frame': 10, ...patch},
    ]);
    return jsonDecode(jsonEncode(result))['checks'].single;
  }

  test('an off-center hinge rotates collision and camera anchors together', () {
    h.execute((j) {
      j['objects'][0]['scale'] = [4, 2, 1];
      j['objects'][0]['pivot_m'] = [-.5, .25, 0];
      j['cameras'][0]['camera_target'] = {
        'type': 'object',
        'object_id': from['object_id'],
        'offset': [0, 0, 0],
      };
    });
    final id = from['object_id'] as String;
    h.upsertKey(id, 'rotation', 0, yawQuaternion(0));
    h.upsertKey(id, 'rotation', 10, yawQuaternion(math.pi / 2));
    final doc = DirectorDocument.parse(h.document.encode());
    final plan = animationPlan(doc);
    expect(objectWorldOrigin(plan.object(id, 0)), [0, 0, 0]);
    for (final frame in [10, 4.5, 0, 8]) {
      final door = plan.object(id, frame);
      const hinge = [-2, .5, 0];
      expect(objectWorldPivot(door), hinge);
      final pin = objectWorldPoint(door, [-.5, .25, 0]);
      for (var i = 0; i < 3; i++) {
        expect(pin[i], closeTo(hinge[i], 1e-8));
      }
      expect(door['position'], [0, 0, 0]);
    }
    final target = plan.camera(doc.defaultCameraId, 10)['target'];
    expect(target[0], closeTo(-2, 1e-8));
    expect(target[2], closeTo(-2, 1e-8));
    expect(inspect({'before': 0, 'after': 0})['gap_m'], closeTo(1, 1e-8));
    final nav = StageNavigation(null, [plan.object(id, 10)], radius: 0);
    expect(nav.clear((-2, -2), (-2, -2)), isFalse);
    expect(nav.clear((0, -2), (0, -2)), isTrue);
  });

  test(
    'rotated boxes give the actual shortest points instead of world bounds',
    () {
      h.execute((j) {
        for (final o in j['objects']) {
          o['rotation'] = yawQuaternion(math.pi / 4);
          o['scale'] = [4, 1, 1];
        }
        j['objects'][1]['position'] = [math.sqrt2, 0, math.sqrt2];
      });
      final result = inspect();
      expect(result['status'], 'miss');
      expect(result['gap_m'], closeTo(1, 1e-8));
      expect(result['delta_m'][0], closeTo(math.sqrt1_2, 1e-8));
      expect(result['delta_m'][2], closeTo(math.sqrt1_2, 1e-8));
      expect(inspect({'tolerance_m': 1.01})['status'], 'on_time');
      h.execute(
        (j) => j['objects'][1]['rotation'] = yawQuaternion(-math.pi / 4),
      );
      expect(inspect()['status'], 'on_time');
    },
  );

  test(
    'high-speed sweep catches a narrow subframe crossing but not a hold jump',
    () {
      final id = from['object_id'];
      // 首键之前读取基础位置，避免两个道具在测试窗口开头已经重叠。
      h.execute((j) => j['objects'][0]['position'] = [-120, 0, 0]);
      h.upsertKey(id, 'position', 9, [-120, 0, 0]);
      h.upsertKey(id, 'position', 10, [200, 0, 0]);
      final result = inspect();
      expect(result['status'], 'early');
      expect(result['closest_frame'], closeTo(9.375, .005));
      expect(result['target_gap_m'], closeTo(199, 1e-8));
      expect(result['gap_m'], 0);
      expect(inspect({'frame': 9})['status'], 'late');
      h.upsertKey(id, 'position', 9, [-120, 0, 0], easing: 'hold');
      expect(inspect()['status'], 'miss');
    },
  );

  test(
    'hidden samples do not count as hits, previous contacts remain visible',
    () {
      h.upsertKey(to['object_id'], 'visible', 10, false);
      final result = inspect();
      expect(result['status'], 'early');
      expect(result['to_visible'], isFalse);
      expect(result['target_gap_m'], isNull);
      final hidden = inspect({'before': 0});
      expect(hidden['status'], 'unconfirmed');
      expect(hidden['gap_m'], isNull);
      expect(hidden['closest_frame'], isNull);
      expect(hidden['from_point'], isNull);
    },
  );

  test('attached blade excludes the grip, follows hand pose and scale', () {
    h.addObject('prop.sword.v1', 'Sword');
    h.addObject('actor.male.v1', 'Actor');
    final sword = h.document.objects[2]['id'];
    final actor = h.document.objects.last['id'];
    h.execute((j) => j['objects'][2]['scale'] = [1, 2, 1]);
    h.upsertKey(actor, 'position', 0, [0, 0, 0]);
    h.upsertKey(actor, 'position', 20, [5, 2, 1]);
    applyDirectorCommands(h, [
      {
        'op': 'attach_prop',
        'prop_id': sword,
        'actor_id': actor,
        'bone': 'rightHand',
      },
    ]);
    from = {'actor_id': actor, 'bone': 'rightHand'};
    to = {'object_id': sword, 'part': 'blade'};
    final before = h.document.encode();
    final result = inspect({'before': 0, 'after': 0});
    expect(result['from_shape'], 'bone_point');
    expect(result['to_shape'], 'blade_obb');
    expect(result['gap_m'], closeTo(.25, 1e-8));
    expect(
      result['from_point'],
      animationPlan(h.document).object(sword, 10)['position'],
    );
    expect(
      inspect({
        'to': {'object_id': sword},
      })['status'],
      'on_time',
    );
    final palm = inspect({
      'from': {
        ...from,
        'offset': [0, .08, 0],
      },
      'before': 0,
      'after': 0,
    });
    expect(palm['gap_m'], closeTo(.17, 1e-6));
    expect(h.document.encode(), before);
  });

  test('invalid endpoints and excessive searches are rejected', () {
    for (final patch in <Json>[
      {'from': to},
      {
        'from': {'object_id': 'absent'},
      },
      {
        'from': {...from, 'part': 'blade'},
      },
      {
        'from': {'actor_id': from['object_id'], 'bone': 'rightHand'},
      },
      {'before': 13},
      {'after': -1},
      {'tolerance_m': -1},
      {'frame': 0.5},
      {'other': 1},
    ]) {
      expect(() => inspect(patch), throwsA(isA<DocumentError>()));
    }
    for (final invalid in [null, [], List.filled(13, {})]) {
      expect(
        () => inspectContacts(h.document, invalid),
        throwsA(isA<DocumentError>()),
      );
    }
    expect(
      inspect({'before': 12, 'after': 12})['samples'],
      lessThanOrEqualTo(256),
    );
  });
}
