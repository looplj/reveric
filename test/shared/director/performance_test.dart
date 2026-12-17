// 职责: 验证地面动作按占地规划路线、连续步态关键帧、原子撤销和群演时间采样。
// 关联文件:
//   lib/shared/services/director/performance.dart
//   lib/shared/services/director/navigation.dart
//   lib/shared/services/director/walkers.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/director/presets.dart';
import 'package:reveric/shared/models/director/sampling.dart';
import 'package:reveric/shared/services/director/commands.dart';
import 'package:reveric/shared/services/director/navigation.dart';
import 'package:reveric/shared/services/director/performance.dart';
import 'package:reveric/shared/services/director/walkers.dart';

void main() {
  late CommandHistory history;
  late String actor;

  setUp(() {
    history = CommandHistory(DirectorDocument.blank('test'));
    history.addObject(actorGeometries.first, 'actor');
    actor = history.document.objects.single['id'];
  });
  tearDown(() => history.dispose());

  test(
    'a walk steers around a prop with alternating pose keys and one undo',
    () {
      history.addObject('prop.cube.v1', 'box');
      history.execute((j) {
        j['objects'][1]['position'] = [0, 0, -2];
        j['world'] = newWorld('ancient_street');
      });
      final initial = history.document.businessContent;
      performActor(
        history,
        actorId: actor,
        action: 'walk',
        start: 0,
        end: 72,
        destination: [0, 0, -4],
      );
      final doc = DirectorDocument.parse(history.document.encode());
      expect(doc.samplingPaths.single.orient, isTrue);
      expect(doc.samplingPaths.single.length, greaterThan(4));
      final poses = doc.tracks.single['keys'] as List;
      expect(poses[1]['value']['left_hip_raise'], greaterThan(0));
      expect(poses[2]['value']['left_hip_raise'], lessThan(0));
      for (var frame = 0; frame <= 72; frame++) {
        final actor = sampleDocument(doc, frame).objects.first;
        final p = actor['position'];
        expect(p[0].abs() > .85 || (p[2] + 2).abs() > .85, isTrue);
      }
      expect(sampleDocument(doc, 72).objects.first['position'], [0, 0, -4]);
      history.undo();
      expect(history.document.businessContent, initial);
    },
  );

  test(
    'adjacent clips share boundaries and preserve later authored pose keys',
    () {
      history.upsertKey(
        actor,
        'pose',
        105,
        posePreset('sit', actorGeometries.first).toJson(),
      );
      history.upsertKey(
        actor,
        'pose',
        120,
        posePreset('bow', actorGeometries.first).toJson(),
      );
      final later = sampleDocument(history.document, 113).objects.first['pose'];
      performActor(
        history,
        actorId: actor,
        action: 'walk',
        start: 0,
        end: 30,
        destination: [0, 0, -2],
      );
      performActor(
        history,
        actorId: actor,
        action: 'run',
        start: 30,
        end: 70,
        destination: [2, 0, -2],
      );
      performActor(
        history,
        actorId: actor,
        action: 'hands_hips',
        start: 70,
        end: 87,
      );
      final doc = history.document;
      expect(doc.paths.length, 2);
      expect(sampleDocument(doc, 30).objects.first['position'], [0, 0, -2]);
      expect(sampleDocument(doc, 90).objects.first['position'], [2, 0, -2]);
      expect(sampleDocument(doc, 113).objects.first['pose'], later);
      for (final interval in [(10, 27), (105, 109), (110, 119)]) {
        expect(
          () => performActor(
            history,
            actorId: actor,
            action: 'bow',
            start: interval.$1,
            end: interval.$2,
          ),
          throwsA(isA<DocumentError>()),
        );
        expect(history.document, same(doc));
      }
    },
  );

  test(
    'walls steer actors but a blocked destination never partially applies',
    () {
      history.execute((j) {
        j['world'] = newWorld('ancient_street')
          ..['brushes'] = [
            {
              'kind': 'wall',
              'points': [
                [-1, -1],
                [1, -3],
              ],
            },
          ];
      });
      final doc = history.document;
      expect(
        () => performActor(
          history,
          actorId: actor,
          action: 'run',
          start: 0,
          end: 40,
          destination: [0, 0, -2],
        ),
        throwsA(isA<DocumentError>()),
      );
      expect(history.document, same(doc));
      performActor(
        history,
        actorId: actor,
        action: 'run',
        start: 0,
        end: 40,
        destination: [0, 0, -4],
      );
      expect(history.document.samplingPaths.single.length, greaterThan(4));
      expect(
        StageNavigation(newWorld('temple'), []).route((0, 0), (0, -26)),
        isNull,
      );
      expect(
        StageNavigation(newWorld('canal_town'), []).route((0, 0), (9, 0)),
        isNull,
      );
    },
  );

  test('walkers use deterministic clear lanes and rewind exactly', () {
    for (final template in worldTemplates) {
      final world = newWorld(template);
      final walkers = buildWalkers(world);
      expect(walkers, hasLength(14));
      expect(buildWalkers({...world, 'crowd': false}), isEmpty);
      final nav = StageNavigation(world, [], radius: .28);
      for (final walker in walkers) {
        final initial = walker.pose(0);
        expect(walker.pose(.5), isNot(initial));
        for (var i = 0; i < 100; i++) {
          final p = walker.pose(i / 5);
          expect(p.x.abs(), greaterThan(1.8));
          expect(nav.clear((p.x, p.z), (p.x, p.z)), isTrue);
        }
        expect(walker.pose(0), initial);
      }
    }
  });

  test('dense prop rows reserve space without per-frame path search', () {
    history.addObject('prop.cube.v1', 'box');
    final cube = history.document.objects.last;
    final objects = <Json>[
      for (var i = 0; i < 1024; i++)
        {
          ...cube,
          'position': [2.06 + i ~/ 64, 0, (i % 64) - 32],
        },
    ];
    final world = newWorld('ancient_street');
    final walkers = buildWalkers(world, objects: objects);
    expect(walkers, hasLength(7));
    expect(walkers.every((w) => w.pose(1).x < 0), isTrue);
  });
}
