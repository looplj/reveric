// 职责: 验证 AI 批次沿编辑器命令处理路径、运镜、模式和切镜。
// 关联文件:
//   lib/shared/services/director/batch_commands.dart
//   lib/shared/services/director/commands.dart
//   lib/shared/models/director/sampling.dart
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/director/presets.dart';
import 'package:reveric/shared/models/director/sampling.dart';
import 'package:reveric/shared/services/director/batch_commands.dart';
import 'package:reveric/shared/services/director/commands.dart';

double distance3(List a, List b) => math.sqrt(
  List.generate(
    3,
    (i) => math.pow((a[i] as num) - (b[i] as num), 2),
  ).fold<double>(0, (sum, n) => sum + n),
);

void main() {
  test('first set_world uses the same defaults as creating an environment', () {
    final h = CommandHistory(DirectorDocument.blank('Environment'));
    addTearDown(h.dispose);
    applyDirectorCommands(h, [
      {
        'op': 'set_world',
        'world': {'hour': 12.0},
      },
    ]);
    expect(h.document.world, {...newWorld(), 'hour': 12.0});
    h.undo();
    expect(h.document.world, isNull);
  });

  test(
    'independent environment changes preserve scenery and custom values',
    () {
      final h = CommandHistory(DirectorDocument.blank('Studio'));
      addTearDown(h.dispose);
      applyDirectorCommands(h, [
        {'op': 'load_location', 'preset': 'temple'},
      ]);
      final original = h.document.world!;
      expect(original['ground'], 'terrain');
      expect(original['background'], 'sky');
      expect(original['sunlight'], isTrue);
      expect(original['fog'], 'auto');
      final patch = {
        'ground': 'none',
        'background': 'gradient',
        'gradient_top': '#012345',
        'gradient_bottom': '#FEDCBA',
        'sunlight': false,
        'fog': 'custom',
        'fog_color': '#123ABC',
        'fog_density': 0.016,
      };
      applyDirectorCommands(h, [
        {'op': 'set_world', 'world': patch},
        {
          'op': 'set_world',
          'world': {'hour': 0, 'weather': 'rain'},
        },
      ]);
      expect(DirectorDocument.parse(h.document.encode()).world, {
        ...original,
        ...patch,
        'hour': 0,
        'weather': 'rain',
      });
      h.undo();
      expect(h.document.world, {...original, ...patch});
    },
  );
  test(
    'arbitrary roads orient cast and cameras, row and group edits keep ids',
    () {
      final h = CommandHistory(DirectorDocument.blank('Custom'));
      addTearDown(h.dispose);
      final result = applyDirectorCommands(h, [
        {
          'op': 'add_world_item',
          'data': {
            'kind': 'road',
            'points': [
              [10, 17],
              [40, 17],
            ],
            'group': 'lane',
          },
        },
        {
          'op': 'layout_row',
          'kind': 'tree',
          'group': 'bank',
          'points': [
            [10, 5],
            [14, 5],
            [14, 9],
          ],
          'spacing': 2,
        },
      ]);
      final road = result.first['id'];
      final ids = result.last['ids'] as List;
      expect(ids, hasLength(5));
      final items = h.document.world!['items'] as List;
      expect(items[1]['yaw'], 90);
      expect(items.last['yaw'], 0);
      applyDirectorCommands(h, [
        {
          'op': 'edit_world_item',
          'id': ids.first,
          'data': {'scale': 1.2},
        },
        {'op': 'remove_world_item', 'id': ids.last},
        {
          'op': 'move_world_group',
          'group': 'bank',
          'offset': [1, -2],
        },
        {
          'op': 'edit_world_group',
          'group': 'bank',
          'data': {'visible': false},
        },
        {
          'op': 'set_world',
          'world': {'weather': 'rain'},
        },
      ]);
      final layout = h.document.world!;
      expect(layout['items'][0]['id'], road);
      expect(layout['items'][1]['points'], [
        [11, 3],
      ]);
      expect(layout['items'][1]['scale'], 1.2);
      expect(layout['items'][2]['visible'], isFalse);
      expect(layout['items'], hasLength(5));
      expect(
        () => applyDirectorCommands(h, [
          {'op': 'load_location', 'preset': 'temple'},
        ]),
        throwsA(isA<DocumentError>()),
      );
      applyDirectorCommands(h, [
        {'op': 'remove_world_group', 'group': 'bank'},
      ]);
      expect(h.document.world!['items'], hasLength(1));
      applyDirectorCommands(h, [
        {
          'op': 'stage_script',
          'cast': [
            {'name': 'A', 'geometry_key': 'actor.female.v1'},
          ],
          'beats': [
            {'actor': 'A', 'line': 'Stop'},
          ],
        },
      ]);
      final doc = h.document;
      expect(doc.objects.single['position'], [25, 0, 17]);
      expect(doc.camera(doc.cameraAt(0))!['position'][0], greaterThan(25));
    },
  );

  test(
    'script covers elevated and widely separated actors within the frustum',
    () {
      final h = CommandHistory(
        DirectorDocument.blank('Previs').mutate((j) {
          j['output']['width'] = 1280;
          j['output']['height'] = 720;
        }),
      );
      addTearDown(h.dispose);
      applyDirectorCommands(h, [
        {
          'op': 'stage_script',
          'cast': [
            {
              'name': 'A',
              'geometry_key': 'actor.male.v1',
              'position': [-250, 8, 0],
            },
            {
              'name': 'B',
              'geometry_key': 'actor.female.v1',
              'position': [250, 8, 0],
            },
          ],
          'beats': [
            {'actor': 'A', 'line': 'Wait!'},
          ],
        },
      ]);
      final doc = h.document;
      final wide = sampleCamera(doc, doc.cameraAt(0), 0);
      final depth = (wide['position'][2] as num).abs();
      expect(wide['far'], greaterThan(depth));
      expect(wide['target'][1], 9);
      expect(wide['position'][1], 9);
      expect(depth * 12 / 22 * 1280 / 720, greaterThan(250.5));
      final close = sampleCamera(doc, doc.cameraAt(24), 24);
      expect(distance3(close['position'], close['target']), lessThan(5));
      expect(close['position'][1], closeTo(9.57, 1e-5));
    },
  );

  test(
    'script creates editable coverage and avoids walking through a camera',
    () {
      final h = CommandHistory(DirectorDocument.blank('Previs'));
      addTearDown(h.dispose);
      final before = h.document;
      const script = <String, dynamic>{
        'op': 'stage_script',
        'cast': [
          {'name': 'A', 'geometry_key': 'actor.male.v1'},
          {'name': 'B', 'geometry_key': 'actor.female.v1'},
        ],
        'beats': [
          {'actor': 'A', 'line': 'Where are you going?', 'seconds': 4},
          {'actor': 'B', 'line': 'Home.'},
          {
            'actor': 'B',
            'action': 'walk',
            'destination': [.95, 0, 6],
          },
        ],
      };
      applyDirectorCommands(h, [script]);
      final doc = DirectorDocument.parse(h.document.encode());
      expect(doc.world, isNull);
      expect(doc.cuts, hasLength(5));
      expect(doc.captionAt(23), isNull);
      expect(doc.captionAt(24), 'A · Where are you going?');
      expect(doc.captionAt(88), doc.captionAt(24));
      expect(doc.captionAt(120), 'B · Home.');
      expect(
        doc.camera(doc.cameraAt(88))!['focal_length_mm'],
        greaterThan(doc.camera(doc.cameraAt(120))!['focal_length_mm'] as num),
      );
      final path = doc.samplingPaths.single;
      expect(doc.captionAt(path.start), isNull);
      for (var f = path.start; f <= path.end; f += 6) {
        final camera = sampleCamera(doc, doc.cameraAt(f), f);
        expect(
          distance3(camera['position'], camera['target']),
          greaterThan(2.6),
        );
      }
      expect(doc.tracks.any((t) => t['property'] == 'pose'), isTrue);
      expect(
        () => applyDirectorCommands(h, [script]),
        throwsA(isA<DocumentError>()),
      );
      expect(h.document.toJson(), doc.toJson());
      h.undo();
      expect(h.document.businessContent, before.businessContent);
      h.redo();
      h.setCut(24, h.document.defaultCameraId);
      expect(h.document.captionAt(24), doc.captionAt(24));
    },
  );

  test(
    'script preserves scenery and moves the establishing camera away from walls',
    () {
      final h = CommandHistory(DirectorDocument.blank('Previs'));
      addTearDown(h.dispose);
      final world = newWorld()
        ..['items'] = [
          worldItem('road', [
            [0, -10],
            [0, 10],
          ]),
          worldItem('wall', [
            [-1.5, 2],
            [1.5, 2],
          ]),
        ];
      applyDirectorCommands(h, [
        {'op': 'set_world', 'world': world},
      ]);
      const command = <String, dynamic>{
        'op': 'stage_script',
        'cast': [
          {'name': 'A', 'geometry_key': 'actor.male.v1'},
        ],
        'beats': [
          {'actor': 'A', 'line': 'Wait.'},
        ],
      };
      final previous = h.document;
      expect(
        () => applyDirectorCommands(h, [
          {
            ...command,
            'beats': [
              {
                'actor': 'A',
                'action': 'walk',
                'destination': [0, 0, 2],
              },
            ],
          },
        ]),
        throwsA(isA<DocumentError>()),
      );
      expect(h.document, same(previous));
      applyDirectorCommands(h, [command]);
      final doc = h.document;
      expect(doc.world, world);
      expect(doc.camera(doc.cameraAt(0))!['position'][2], lessThan(0));
    },
  );

  test('apply_pose resolves the actor model independently of editor mode', () {
    for (final geometry in actorGeometries) {
      for (final timeline in [false, true]) {
        for (final autoKey in [false, true]) {
          final h = CommandHistory(DirectorDocument.blank('Pose'));
          addTearDown(h.dispose);
          h.addObject(geometry, 'Actor');
          final actor = h.document.objects.single;
          final id = actor['id'];
          h.execute((j) {
            j['objects'][0]['position'] = [1, 2, 3];
            j['objects'][0]['rotation'] = [0, 1, 0, 0];
            j['objects'][0]['scale'] = [2, 2, 2];
          });
          h.timelineVisible = timeline;
          h.autoKey = autoKey;
          final transform = h.document.objects.single;
          final result = applyDirectorCommands(h, [
            {'op': 'apply_pose', 'target_id': id, 'preset': 'sit'},
          ]);
          expect(result.single['id'], id);
          expect(
            h.document.objects.single['pose'],
            posePreset('sit', geometry).toJson(),
          );
          expect(h.document.tracks, isEmpty);
          expect(h.timelineVisible, timeline);
          applyDirectorCommands(h, [
            {
              'op': 'apply_pose',
              'target_id': id,
              'preset': 'squat',
              'frame': 24,
            },
          ]);
          expect(h.document.tracks.single['keys'], hasLength(1));
          expect(
            sampleDocument(h.document, 0).objects.single['pose'],
            posePreset('sit', geometry).toJson(),
          );
          expect(
            sampleDocument(h.document, 24).objects.single['pose'],
            posePreset('squat', geometry).toJson(),
          );
          h.upsertKey(
            id,
            'pose',
            24,
            posePreset('squat', geometry).toJson(),
            easing: 'hold',
          );
          applyDirectorCommands(h, [
            {
              'op': 'apply_pose',
              'target_id': id,
              'preset': 'kneel',
              'frame': 24,
            },
          ]);
          expect(h.document.tracks.single['keys'], hasLength(1));
          expect(h.document.tracks.single['keys'][0]['easing'], 'hold');
          expect(
            sampleDocument(h.document, 24).objects.single['pose'],
            posePreset('kneel', geometry).toJson(),
          );
          for (final field in [
            'position',
            'rotation',
            'scale',
            'geometry_key',
          ]) {
            expect(h.document.objects.single[field], transform[field]);
          }
          final before = h.document;
          expect(
            () => applyDirectorCommands(h, [
              {'op': 'apply_pose', 'target_id': id, 'preset': 'neutral'},
            ]),
            throwsA(
              isA<DocumentError>().having(
                (e) => e.reason,
                'reason',
                'open_timeline',
              ),
            ),
          );
          expect(h.document, same(before));
          expect(h.timelineVisible, timeline);
          expect(h.autoKey, autoKey);
        }
      }
    }
  });

  test('path and move batches use editor handover and checked Bake', () {
    final h = CommandHistory(DirectorDocument.blank('Batch'));
    addTearDown(h.dispose);
    h.addObject('actor.male.v1', 'Actor');
    final actor = h.document.objects.single['id'];
    final camera = h.document.defaultCameraId;
    final result = applyDirectorCommands(h, [
      {
        'op': 'upsert_path',
        'data': {
          'target_id': actor,
          'kind': 'line',
          'start_frame': 0,
          'end_frame': 48,
          'easing': 'linear',
          'orient_to_path': false,
          'geometry': {
            'start': [0, 0, 0],
            'end': [2, 0, 0],
          },
        },
      },
      {
        'op': 'upsert_move',
        'data': {
          'camera_id': camera,
          'kind': 'dolly_in',
          'start_frame': 0,
          'end_frame': 48,
        },
      },
    ]);
    expect(result.every((r) => r['id'] is String), isTrue);
    final before = h.document;
    expect(sampleDocument(before, 24).objects.single['position'], [1, 0, 0]);
    applyDirectorCommands(h, [
      {'op': 'bake', 'collection': 'motion_paths', 'id': result[0]['id']},
      {'op': 'bake', 'collection': 'camera_moves', 'id': result[1]['id']},
    ]);
    expect(h.document.paths, isEmpty);
    expect(h.document.moves, isEmpty);
    for (var frame = 0; frame <= before.durationFrames; frame++) {
      final a = sampleDocument(before, frame),
          b = sampleDocument(h.document, frame);
      expect(
        distance3(a.objects.single['position'], b.objects.single['position']),
        lessThanOrEqualTo(.001),
      );
      expect(
        distance3(
          a.cameras[camera]!['position'],
          b.cameras[camera]!['position'],
        ),
        lessThanOrEqualTo(.001),
      );
    }
  });

  test('camera preset, mode and cut commands retain editor semantics', () {
    final h = CommandHistory(DirectorDocument.blank('Camera'));
    addTearDown(h.dispose);
    final added = applyDirectorCommands(h, [
      {'op': 'add_camera', 'name': 'B', 'preset': 'front_medium', 'frame': 0},
    ]).single['id'];
    final before = sampleCamera(h.document, added, 0);
    applyDirectorCommands(h, [
      {'op': 'set_camera_mode', 'camera_id': added, 'mode': 'free', 'frame': 0},
      {'op': 'set_cut', 'camera_id': added, 'frame': 48},
    ]);
    expect(
      quaternionAngle(
        before['rotation'],
        sampleCamera(h.document, added, 0)['rotation'],
      ),
      lessThanOrEqualTo(.01),
    );
    expect(h.document.cameraAt(47), h.document.defaultCameraId);
    expect(h.document.cameraAt(48), added);
    expect(
      () => applyDirectorCommands(h, [
        {'op': 'action'},
      ]),
      throwsA(isA<DocumentError>()),
    );
    expect(
      () => applyDirectorCommands(h, [
        {
          'op': 'set_key',
          'target_id': added,
          'property': 'roll',
          'frame': 0,
          'value': 1,
        },
      ]),
      throwsA(isA<DocumentError>()),
    );
  });
  test(
    'automatic bridge marks use the deck and explicit heights survive staging',
    () {
      for (final customY in [null, 0.0, 2.0]) {
        final h = CommandHistory(
          DirectorDocument.blank('Bridge').mutate((j) {
            j['world'] = newWorld()
              ..['items'] = [
                worldItem('bridge', [
                  [0, 0],
                ]),
                worldItem('road', [
                  [-8, 0],
                  [8, 0],
                ]),
                worldItem('water', [
                  [0, -10],
                  [0, 10],
                ], width: 8),
              ];
          }),
        );
        addTearDown(h.dispose);
        applyDirectorCommands(h, [
          {
            'op': 'stage_script',
            'cast': [
              {
                'name': 'A',
                'geometry_key': 'actor.male.v1',
                if (customY != null) 'position': [0, customY, 0],
              },
            ],
            'beats': [
              {
                'actor': 'A',
                'action': 'walk',
                'destination': [7, customY ?? 0, 0],
              },
            ],
          },
        ]);
        final doc = DirectorDocument.parse(h.document.encode());
        final path = doc.samplingPaths.single;
        for (final f in [0, path.start]) {
          expect(sampleDocument(doc, f).objects.single['position'], [
            0,
            customY ?? 1.18,
            0,
          ]);
        }
        final end = sampleDocument(doc, path.end).objects.single['position'];
        expect(end[0], closeTo(7, .0001));
        expect(end[1], closeTo(customY == 2 ? 0.82 : 0, .0001));
      }
    },
  );

  test(
    'stage_script frames dialogue across a waterway without treating water as a wall',
    () {
      final h = CommandHistory(
        DirectorDocument.blank('Canal').mutate((j) {
          j['world'] = newWorld()
            ..['items'] = [
              worldItem('water', [
                [0, -20],
                [0, 20],
              ], width: 6),
              worldItem('road', [
                [-5, -20],
                [-5, 20],
              ]),
              worldItem('road', [
                [5, -20],
                [5, 20],
              ]),
            ];
        }),
      );
      addTearDown(h.dispose);
      applyDirectorCommands(h, [
        {
          'op': 'stage_script',
          'cast': [
            {
              'name': 'West',
              'geometry_key': 'actor.male.v1',
              'position': [-4.5, 0, 0],
            },
            {
              'name': 'East',
              'geometry_key': 'actor.female.v1',
              'position': [4.5, 0, 0],
            },
          ],
          'beats': [
            {'actor': 'West', 'to': 'East', 'line': 'Over here!'},
            {'actor': 'East', 'to': 'West', 'line': 'Coming across.'},
          ],
        },
      ]);
      expect(h.document.cameras.length, greaterThanOrEqualTo(3));
      expect(h.document.cuts.length, greaterThanOrEqualTo(3));
    },
  );
}
