// 职责: 验证地面动作按占地规划路线、连续步态关键帧、原子撤销和群演时间采样。
// 关联文件:
//   lib/shared/services/director/performance.dart
//   lib/shared/services/director/navigation.dart
//   lib/shared/services/director/walkers.dart
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/director/presets.dart';
import 'package:reveric/shared/models/director/sampling.dart';
import 'package:reveric/shared/services/director/commands.dart';
import 'package:reveric/shared/services/director/locations.dart';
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
        j['world'] = buildLocation('ancient_street');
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
        j['world'] = buildLocation('ancient_street')
          ..['items'].add(
            worldItem('wall', [
              [-1, -1],
              [1, -3],
            ]),
          );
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
        StageNavigation(buildLocation('temple'), []).route((0, 0), (0, -26)),
        isNull,
      );
      expect(
        StageNavigation(buildLocation('canal_town'), []).route((0, 0), (9, 0)),
        isNull,
      );
    },
  );

  test('walkers use deterministic clear lanes and rewind exactly', () {
    for (final template in landscapePresets) {
      final world = buildLocation(template);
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
    final world = buildLocation('ancient_street');
    final walkers = buildWalkers(world, objects: objects);
    expect(walkers, hasLength(7));
    expect(walkers.every((w) => w.pose(1).x < 0), isTrue);
  });
  test(
    'arbitrary routes bend and move with their group, without hidden lanes',
    () {
      final world = newWorld();
      expect(buildWalkers(world), isEmpty);
      final route = worldItem(
        'route',
        [
          [15, 26],
          [20, 26],
          [20, 31],
        ],
        count: 1,
        group: 'dock',
      );
      world['items'] = [route];
      final walker = buildWalkers(world).single;
      final moved = buildWalkers({
        ...world,
        'items': moveWorldGroup(world['items'], 'dock', -20, 3),
      }).single;
      var xLeg = false, zLeg = false;
      for (var i = 0; i < 200; i++) {
        final a = walker.pose(i / 4), b = moved.pose(i / 4);
        expect(b.x, closeTo(a.x - 20, .0001));
        expect(b.z, closeTo(a.z + 3, .0001));
        xLeg = xLeg || a.x < 19.9;
        zLeg = zLeg || a.z > 26.1;
        expect(a.x == 20 || a.z == 26, isTrue);
      }
      expect(xLeg && zLeg, isTrue);
      route['visible'] = false;
      expect(buildWalkers(world), isEmpty);
    },
  );
  test(
    'a rotated bridge carries actors and walkers over the river but leaves the banks blocked',
    () {
      final world = newWorld()
        ..['items'] = [
          worldItem('water', [
            [-30, 0],
            [30, 0],
          ], width: 10),
          worldItem('bridge', [
            [3, 0],
          ], yaw: 90),
          worldItem('route', [
            [3, -8],
            [3, 8],
          ], count: 1),
        ];
      final nav = StageNavigation(world, []);
      expect(nav.clear((3, -8), (3, 8)), isTrue);
      expect(nav.clear((8, -8), (8, 8)), isFalse);
      final detour = nav.route((8, -8), (8, 8))!;
      expect(detour.any((p) => (p.$1 - 3).abs() < .1), isTrue);
      history.execute((j) {
        j['objects'][0]['position'] = [3, 0, -8];
        j['world'] = world;
      });
      performActor(
        history,
        actorId: actor,
        action: 'walk',
        start: 0,
        end: 120,
        destination: [3, 0, 8],
      );
      final middle = sampleDocument(
        history.document,
        60,
      ).objects.first['position'];
      expect(middle[1], closeTo(1.18, .01));
      expect(middle[2], closeTo(0, .01));
      final walker = buildWalkers(world).single;
      expect(
        [
          for (var i = 0; i < 400; i++) walker.pose(i / 10).y,
        ].any((y) => y > 1.17),
        isTrue,
      );
      world['items'][1]['visible'] = false;
      expect(StageNavigation(world, []).clear((3, -8), (3, 8)), isFalse);
    },
  );
  for (final destinationY in [0.0, 1.18]) {
    test(
      'walk from shore to bridge, pause, then descend with destination Y $destinationY',
      () {
        history.execute((j) {
          j['objects'][0]['position'] = [-7, 0, 0];
          j['world'] = newWorld()
            ..['items'] = [
              worldItem('bridge', [
                [0, 0],
              ]),
            ];
        });
        performActor(
          history,
          actorId: actor,
          action: 'walk',
          start: 0,
          end: 48,
          destination: [0, 0, 0],
        );
        performActor(
          history,
          actorId: actor,
          action: 'walk',
          start: 60,
          end: 120,
          destination: [7, destinationY, 0],
        );
        final plan = animationPlan(
          DirectorDocument.parse(history.document.encode()),
        );
        for (final frame in [48, 54, 60]) {
          expect(plan.object(actor, frame)['position'][1], closeTo(1.18, .001));
        }
        expect(
          plan.object(actor, 90)['position'][1],
          inExclusiveRange(0, 1.18),
        );
        expect(plan.object(actor, 120)['position'], [7, 0, 0]);
      },
    );
  }
  test('flat ground does not accept an unrelated vertical destination', () {
    expect(
      () => performActor(
        history,
        actorId: actor,
        action: 'walk',
        start: 0,
        end: 48,
        destination: [7, 1.18, 0],
      ),
      throwsA(isA<DocumentError>()),
    );
  });
  test(
    'gate clearance after scaling blocks the lintel for actors and walkers',
    () {
      final gate = worldItem('gate', [
        [0, 0],
      ]);
      final world = newWorld()
        ..['items'] = [
          gate,
          worldItem('route', [
            [0, -3],
            [0, 3],
          ], count: 1),
        ];
      final normal = StageNavigation(world, []);
      expect(normal.clear((0, -3), (0, 3)), isTrue);
      gate['scale'] = .25;
      final low = StageNavigation(world, []);
      expect(low.clear((0, -3), (0, 3)), isFalse);
      expect(
        StageNavigation(world, [], height: 1).clear((0, -3), (0, 3)),
        isTrue,
      );
      final route = low.route((0, -3), (0, 3))!;
      expect(route.length, greaterThan(2));
      for (var i = 1; i < route.length; i++) {
        expect(low.clear(route[i - 1], route[i]), isTrue);
      }
      final walker = buildWalkers(world).single;
      for (var i = 0; i < 100; i++) {
        final p = walker.pose(i / 5);
        expect(p.z.abs(), greaterThan(.4));
      }
    },
  );
  test(
    'bridge-to-bank and bank-to-bridge routes respect local prop ground height',
    () {
      final world = newWorld()
        ..['items'] = [
          worldItem('bridge', [
            [0, 0],
          ]),
          worldItem('water', [
            [0, -10],
            [0, 10],
          ], width: 6),
        ];
      history.execute((j) {
        j['world'] = world;
        j['objects'][0]['position'] = [0, 1.18, 0];
        j['objects'].add({
          'id': '00000000-0000-4000-8000-000000000099',
          'kind': 'prop',
          'name': 'Bank crate',
          'geometry_key': 'prop.cube.v1',
          'position': [7, 0, 0],
          'rotation': [0, 0, 0, 1],
          'scale': [1, 0.9, 1],
          'visible': true,
          'color': '#FFFFFF',
          'pose': 'none',
        });
      });
      performActor(
        history,
        actorId: actor,
        action: 'walk',
        start: 0,
        end: 72,
        destination: [10, 0, 0],
      );
      final plan = animationPlan(history.document);
      final detour = List.generate(
        73,
        (f) => (plan.object(actor, f)['position'][2] as num).toDouble().abs(),
      ).reduce(math.max);
      expect(detour, greaterThan(.7));

      final boatUnderBridge = {
        'id': '00000000-0000-4000-8000-000000000098',
        'kind': 'prop',
        'name': 'Boat',
        'geometry_key': 'prop.cube.v1',
        'position': [0, 0, 0],
        'rotation': [0, 0, 0, 1],
        'scale': [1, 0.8, 1],
        'visible': true,
        'color': '#FFFFFF',
        'pose': 'none',
      };
      final deckCrate = {
        'id': '00000000-0000-4000-8000-000000000097',
        'kind': 'prop',
        'name': 'Deck crate',
        'geometry_key': 'prop.cube.v1',
        'position': [0, 2.0, 0],
        'rotation': [0, 0, 0, 1],
        'scale': [1, 0.5, 1],
        'visible': true,
        'color': '#FFFFFF',
        'pose': 'none',
      };
      final clearNav = StageNavigation(
        world,
        [boatUnderBridge],
        ground: 0,
        origin: (-8, 0),
      );
      expect(clearNav.clear((-7, 0), (7, 0)), isTrue);
      final blockedNav = StageNavigation(
        world,
        [deckCrate],
        ground: 0,
        origin: (-8, 0),
      );
      expect(blockedNav.clear((-7, 0), (7, 0)), isFalse);
    },
  );
}
