// 职责: 验证道具挂载的骨骼局部变换、脱离交接、重建引用和交互约束。
// 关联文件:
//   lib/shared/models/director/rig.dart
//   lib/shared/models/director/sampling.dart
//   lib/shared/services/director/batch_commands.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/director/rig.dart';
import 'package:reveric/shared/models/director/sampling.dart';
import 'package:reveric/shared/models/director/schema.dart';
import 'package:reveric/shared/services/director/batch_commands.dart';
import 'package:reveric/shared/services/director/commands.dart';
import 'package:reveric/shared/services/director/locations.dart';
import 'package:reveric/shared/services/director/performance.dart';

void main() {
  late CommandHistory history;
  late String prop, actor;
  late Json attach;

  setUp(() {
    history = CommandHistory(DirectorDocument.blank('Grip'));
    history.addObject('prop.sword.v1', 'Sword');
    history.addObject('actor.male.v1', 'Knight');
    prop = history.document.objects.first['id'];
    actor = history.document.objects.last['id'];
    attach = {
      'op': 'attach_prop',
      'prop_id': prop,
      'actor_id': actor,
      'bone': 'rightHand',
    };
  });
  tearDown(() => history.dispose());

  test(
    'hand position and orientation follow pose, actor transform and camera target',
    () {
      final schema = directorSchema();
      expect(
        schema['command_inputs']['attach_prop']['required'],
        contains('bone'),
      );
      history.execute((j) {
        j['objects'][1]['position'] = [2, 3, 4];
        j['objects'][1]['rotation'] = yawQuaternion(.7);
        j['objects'][1]['scale'] = [2, 2, 2];
        j['cameras'][0]['camera_target'] = {
          'type': 'object',
          'object_id': prop,
          'offset': [0, 0, 0],
        };
      });
      const offset = [0.1, 0.2, 0.3];
      final pose = history.document.objects.last['pose'] as Json;
      history.upsertKey(actor, 'pose', 0, pose);
      history.upsertKey(actor, 'pose', 40, {
        ...pose,
        'right_elbow_bend': 120,
        'root_offset_y': 0.2,
      });
      final result = applyDirectorCommands(history, [
        {
          ...attach,
          'offset': offset,
          'rotation': [0, 0, 2, 2],
        },
      ]);
      expect(result.single['id'], prop);
      final doc = DirectorDocument.parse(history.document.encode());
      expect(animationPlan(doc).stationaryProp(prop), isFalse);
      for (final frame in [40, 7.5, 120, 0, 17]) {
        final sample = sampleDocument(doc, frame);
        final sword = sample.objects.first, actor = sample.objects.last;
        final origin = boneWorldPoint(actor, 'rightHand', offset);
        expect(sword['position'], origin);
        expect(sample.cameras[doc.defaultCameraId]!['target'], origin);
        expect(sword['scale'], [1, 1, 1]);
        // 局部绕 Z 旋转 90°，剑的 X 轴指向手的 Y 轴。
        final tip = objectWorldPoint(sword, [1, 0, 0]);
        final expected = boneWorldPoint(actor, 'rightHand', [0.1, 0.7, 0.3]);
        for (var i = 0; i < 3; i++) {
          expect(tip[i], closeTo(expected[i], .00001));
        }
      }
    },
  );

  test(
    'release holds in world space, recalculates after pose edits and joins manual keys',
    () {
      history.upsertKey(actor, 'position', 0, [0, 0, 0]);
      history.upsertKey(actor, 'position', 100, [10, 0, 0]);
      applyDirectorCommands(history, [
        {...attach, 'start_frame': 10},
      ]);
      Json sword(int frame) =>
          sampleDocument(history.document, frame).objects.first;
      expect(sword(9)['position'], history.document.objects.first['position']);
      final atRelease = sword(20);
      applyDirectorCommands(history, [
        {'op': 'detach_prop', 'prop_id': prop, 'frame': 20},
      ]);
      expect(sword(68)['position'], atRelease['position']);
      expect(sword(20)['rotation'], atRelease['rotation']);
      history.upsertKey(actor, 'position', 100, [20, 0, 0]);
      expect(
        sword(30)['position'][0],
        closeTo(atRelease['position'][0] + 2, 1e-6),
      );
      final x = sword(20)['position'][0] as num;
      history.upsertKey(prop, 'position', 40, [12, 0, 0]);
      expect(sword(30)['position'][0], closeTo((x + 12) / 2, 1e-6));
      expect(sword(40)['position'], [12, 0, 0]);
      history.upsertKey(prop, 'position', 20, [-2, 0, 0]);
      expect(sword(20)['position'], [-2, 0, 0]);
      expect(sword(30)['position'][0], closeTo(5, 1e-6));
      expect(history.controlled(prop, 'position', 19), isTrue);
      expect(history.controlled(prop, 'position', 20), isFalse);
      expect(history.controlled(prop, 'visible', 19), isFalse);
    },
  );

  test(
    'handoffs are atomic and actor references survive duplication and location changes',
    () {
      history.execute((j) => j['objects'][0]['set_dressing'] = true);
      applyDirectorCommands(history, [
        {...attach, 'end_frame': 24},
        {...attach, 'start_frame': 24, 'bone': 'leftHand'},
      ]);
      history.execute(clearLocation);
      final copy = history.document.instantiate();
      final links = copy.attachmentsFor(copy.objects.first['id']).toList();
      expect(links, hasLength(2));
      expect(links.first['actor_id'], copy.objects.last['id']);
      expect(links.last['actor_id'], isNot(actor));
      expect(attachmentAt(copy.objects.first, 24)!['bone'], 'leftHand');
      final before = history.document.businessContent;
      for (final bad in [
        {'start_frame': 20},
        {'actor_id': prop},
        {'bone': 'missing'},
        {'prop_id': actor},
        {
          'rotation': [0, 0, 0, 0],
        },
        {
          'offset': [1, 2],
        },
        {'end_frame': 0},
      ]) {
        expect(
          () => applyDirectorCommands(history, [
            {...attach, ...bad},
          ]),
          throwsA(isA<DocumentError>()),
        );
      }
      expect(() => history.remove(actor), throwsA(isA<DocumentError>()));
      expect(history.document.businessContent, before);
      history.detachProp(prop, 24);
      expect(history.document.attachmentsFor(prop), hasLength(1));
      history.undo();
      expect(history.document.businessContent, before);
      history.redo();
      history.detachProp(prop, 0);
      history.remove(actor);
      expect(history.document.objects.single['id'], prop);
    },
  );

  test(
    'an actor can move while carrying a prop that overlaps the start point',
    () {
      history.execute((j) => j['objects'][0]['scale'] = [8, 8, 8]);
      applyDirectorCommands(history, [
        {...attach, 'bone': 'hips'},
      ]);
      performActor(
        history,
        actorId: actor,
        action: 'walk',
        start: 0,
        end: 48,
        destination: [0, 0, 3],
      );
      final sample = sampleDocument(history.document, 48);
      expect(
        sample.objects.first['position'],
        boneWorldPoint(sample.objects.last, 'hips', [0, 0, 0]),
      );
    },
  );
}
