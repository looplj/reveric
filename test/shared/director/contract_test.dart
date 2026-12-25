// 职责: 验证导演新合同的完整字段、控制冲突、预算和独立快照。
// 关联文件:
//   lib/shared/models/director/document.dart
//   lib/shared/models/director/pose.dart
//   lib/shared/models/director/path.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/director/pose.dart';
import 'package:reveric/shared/models/director/schema.dart';
import 'package:reveric/shared/models/director/sampling.dart'
    show sampleDocument;
import 'package:uuid/uuid.dart';

Json actor() => {
  'id': const Uuid().v4(),
  'kind': 'actor',
  'name': 'Actor',
  'geometry_key': 'actor.male.v1',
  'position': [0, 0, 0],
  'rotation': [0, 0, 0, 1],
  'scale': [1, 1, 1],
  'color': '#4477AA',
  'visible': true,
  'pose': ActorPose.standing().toJson(),
};

void main() {
  test('only props accept static local pivots and material overrides', () {
    final blank = DirectorDocument.blank('Workshop');
    final prop = {
      ...actor(),
      'kind': 'prop',
      'geometry_key': 'prop.cube.v1',
      'pose': 'none',
    };
    final base = blank.mutate((j) => j['objects'].add(prop));
    final map = 'a' * 64;
    final material = {
      'metallic': 1,
      'roughness': .35,
      'base_color_map': map,
      'normal_map': map,
    };
    final doc = base.mutate((j) {
      j['objects'][0]['pivot_m'] = [-.5, .7, 0];
      j['objects'][0]['material'] = material;
    });
    final saved = DirectorDocument.parse(doc.encode());
    expect(saved.objects.single['material'], material);
    expect(saved.objects.single['pivot_m'], [-.5, .7, 0]);
    final sample = sampleDocument(saved, 0).objects.single;
    sample['pivot_m'][0] = 0;
    sample['material']['roughness'] = 1;
    final next = sampleDocument(saved, 1).objects.single;
    expect(next['pivot_m'], [-.5, .7, 0]);
    expect(next['material'], material);
    expect(base.objects.single.containsKey('pivot_m'), isFalse);
    expect(
      doc
          .mutate((j) => j['objects'][0]['material'] = {})
          .objects
          .single
          .containsKey('material'),
      isFalse,
    );
    final fields = directorSchema()['object']['properties'];
    expect(
      fields['material']['properties'].keys,
      unorderedEquals(material.keys),
    );
    expect(fields['pivot_m']['length'], 3);
    for (final patch in [
      {
        'pivot_m': [1, 2],
      },
      {
        'pivot_m': [0, 9000, 0],
      },
      {'material': null},
      {
        'material': {'roughness': 1.01},
      },
      {
        'material': {'metallic': -.1},
      },
      {
        'material': {'normal_map': '/private/image.png'},
      },
      {
        'material': {'metalness': .8},
      },
      {
        'material': {'base_color_map': 'x' * 64},
      },
    ]) {
      expect(
        () => base.mutate((j) => (j['objects'][0] as Json).addAll(patch)),
        throwsA(isA<DocumentError>()),
      );
    }
    for (final patch in [
      {
        'pivot_m': [1, 0, 0],
      },
      {'material': material},
    ]) {
      expect(
        () => blank.mutate((j) => j['objects'].add({...actor(), ...patch})),
        throwsA(isA<DocumentError>()),
      );
    }
    final full = blank.mutate((j) {
      for (var i = 0; i < 10; i++) {
        final key = '${i % 4}' * 64;
        j['objects'].add({
          ...prop,
          'id': const Uuid().v4(),
          'material': {'base_color_map': key, 'normal_map': key},
        });
      }
    });
    expect(
      () => full.mutate(
        (j) => j['objects'][0]['material']['normal_map'] = 'b' * 64,
      ),
      throwsA(
        isA<DocumentError>().having(
          (e) => e.reason,
          'reason',
          'material_texture_limit',
        ),
      ),
    );
  });
  test(
    'optional depth-of-field settings preserve old cameras and reject invalid optics',
    () {
      final source = DirectorDocument.blank('Optics').toJson();
      (source['cameras'][0] as Json).remove('focus_distance_m');
      (source['cameras'][0] as Json).remove('aperture_fstop');
      final document = DirectorDocument.fromJson(source);
      expect(document.cameras.single['focus_distance_m'], 10);
      expect(document.cameras.single['aperture_fstop'], 0);
      final edited = document.mutate((j) {
        j['cameras'][0]['focus_distance_m'] = 2.5;
        j['cameras'][0]['aperture_fstop'] = 1.4;
      });
      expect(DirectorDocument.parse(edited.encode()).toJson(), edited.toJson());
      for (final entry in [
        ('focus_distance_m', 0),
        ('focus_distance_m', 201),
        ('aperture_fstop', -1),
        ('aperture_fstop', 33),
        ('aperture_fstop', null),
      ]) {
        expect(
          () => document.mutate((j) => j['cameras'][0][entry.$1] = entry.$2),
          throwsA(isA<DocumentError>()),
        );
      }
    },
  );
  test('blank and complete pose round trip without legacy fields', () {
    final d = DirectorDocument.blank(
      'Scene',
    ).mutate((j) => j['objects'].add(actor()));
    expect(DirectorDocument.parse(d.encode()).toJson(), d.toJson());
    expect(d.objects.single['pose'].length, 26);
    expect(d.toJson().containsKey('action_clips'), isFalse);
    for (final edit in <void Function(Json)>[
      (j) => j['action_clips'] = [],
      (j) => j['cameras'][0]['target'] = [0, 1, 0],
      (j) => j['cameras'][0]['look_at_id'] = null,
      (j) => j['cameras'][0]['rotation'] = null,
      (j) => j['cameras'][0].remove('reference_up'),
      (j) => j['objects'][0]['pose'].remove('root_offset_y'),
      (j) => j['objects'][0]['pose']['root_offset_y'] = -51,
      (j) => j['objects'][0]['pose']['unknown'] = 0,
      (j) => j['objects'][0]['pose'] = 'neutral',
      (j) => j['lighting']['key_direction'] = [0, 0, 0],
      (j) => j['default_camera_id'] = 'missing',
    ]) {
      expect(() => d.mutate(edit), throwsA(isA<DocumentError>()));
    }
  });
  test('free mode requires rotation and rejects look-at fields', () {
    final d = DirectorDocument.blank('Scene').mutate((j) {
      final c = j['cameras'][0] as Json;
      c.remove('camera_target');
      c.remove('reference_up');
      c.remove('roll');
      c['orientation_mode'] = 'free';
      c['rotation'] = [0, 0, 0, 2];
    });
    expect(d.cameras.single['rotation'], [0, 0, 0, 1]);
    expect(
      () => d.mutate((j) => j['cameras'][0]['camera_target'] = null),
      throwsA(isA<DocumentError>()),
    );
  });
  test('single late pose key is valid and target structures are strict', () {
    final d = DirectorDocument.blank('Scene').mutate((j) {
      final a = actor();
      j['objects'].add(a);
      j['tracks'].add({
        'id': const Uuid().v4(),
        'target_id': a['id'],
        'property': 'pose',
        'keys': [
          {
            'frame': 48,
            'value': ActorPose.standing().withValues({
              'root_offset_y': -0.5,
            }).toJson(),
            'easing': 'linear',
          },
        ],
      });
      j['cameras'][0]['camera_target'] = {
        'type': 'bone',
        'actor_id': a['id'],
        'bone': 'head',
        'offset': [0, 0, 0],
      };
    });
    expect(d.tracks.single['keys'], hasLength(1));
    expect(
      () => d.mutate(
        (j) => j['cameras'][0]['camera_target']['position'] = [0, 0, 0],
      ),
      throwsA(isA<DocumentError>()),
    );
    expect(
      () => d.mutate((j) => j['cameras'][0]['camera_target'].remove('offset')),
      throwsA(isA<DocumentError>()),
    );
    final copy = d.instantiate();
    expect(
      copy.cameras.single['camera_target']['actor_id'],
      copy.objects.single['id'],
    );
    expect(copy.tracks.single['target_id'], copy.objects.single['id']);
  });
  test('cuts switch exactly at their frame and identities are remapped', () {
    final d = DirectorDocument.blank('Scene').mutate((j) {
      final second = DirectorDocument.newCamera('B', [3, 2, 5], [0, 1, 0], 50);
      j['cameras'].add(second);
      j['camera_cuts'].add({
        'id': const Uuid().v4(),
        'frame': 48,
        'camera_id': second['id'],
      });
    });
    expect(d.cameraAt(47), d.defaultCameraId);
    expect(d.cameraAt(48), d.cameras.last['id']);
    final copy = d.instantiate();
    expect(copy.cameraAt(48), copy.cameras.last['id']);
    expect(
      () => d.mutate(
        (j) => j['camera_cuts'].add({
          ...j['camera_cuts'][0],
          'id': const Uuid().v4(),
        }),
      ),
      throwsA(isA<DocumentError>()),
    );
  });
  test('direction keys reject antipodal interpolation but allow a hold', () {
    final d = DirectorDocument.blank('Scene');
    Json track(String easing) => {
      'id': const Uuid().v4(),
      'target_id': d.id,
      'property': 'lighting.key_direction',
      'keys': [
        {
          'frame': 12,
          'value': [1, 0, 0],
          'easing': easing,
        },
        {
          'frame': 24,
          'value': [-1, 0, 0],
          'easing': 'hold',
        },
      ],
    };
    expect(
      () => d.mutate((j) => j['tracks'].add(track('linear'))),
      throwsA(isA<DocumentError>()),
    );
    expect(
      d.mutate((j) => j['tracks'].add(track('hold'))).tracks,
      hasLength(1),
    );
  });
  test('optional world round trips, copies and clears without changing v1', () {
    final original = DirectorDocument.blank('Scene');
    expect(original.world, isNull);
    final schema = directorSchema()['document'];
    expect(schema['required'], isNot(contains('world')));
    final fields = schema['properties']['world']['properties'];
    expect(fields['ground']['enum'], worldGrounds);
    expect(fields['background']['enum'], worldBackgrounds);
    expect(fields['fog']['enum'], worldFogModes);
    expect(fields['weather']['enum'], worldWeather);
    expect(fields['items']['items']['properties']['kind']['enum'], worldKinds);
    expect(original.mutate((j) => j['world'] = {'weather': 'rain'}).world, {
      ...newWorld(),
      'weather': 'rain',
    });
    final world = newWorld()
      ..['items'] = [
        for (final kind in worldPointKinds)
          worldItem(
            kind,
            [
              [1, 2],
            ],
            scale: 1.4,
            yaw: 30,
            group: 'west',
          ),
        for (final kind in worldPathKinds)
          worldItem(kind, [
            [0, 0],
            [1, 2],
          ]),
      ];
    final d = original.mutate((j) => j['world'] = world);
    final reopened = DirectorDocument.parse(d.encode());
    expect(reopened.toJson()['version'], 1);
    expect(reopened.world, world);
    final copy = reopened.instantiate().world!;
    for (final (i, item) in (copy['items'] as List).indexed) {
      expect(item['id'], isNot(world['items'][i]['id']));
      item['id'] = world['items'][i]['id'];
    }
    expect(copy, world);
    reopened.world!['items'].clear();
    expect(reopened.world, world);
    expect(
      reopened.mutate((j) => j.remove('world')).toJson(),
      original.toJson(),
    );
  });
  test(
    'reject invalid world settings, duplicate identities and malformed items',
    () {
      final base = DirectorDocument.blank('Scene');
      final tree = worldItem('tree', [
        [0, 1],
      ]);
      for (final invalid in [
        null,
        {'template': 'ancient_street'},
        {'seed': 1.5},
        {'seed': -1},
        {'seed': worldSeedMax + 1},
        {'hour': 24.1},
        {'weather': 'missing'},
        {'ground': 'grass'},
        {'ground_color': 'red'},
        {'background': 'image'},
        {'background_image': '../directory'},
        {'background': 'invalid'},
        {'gradient_top': '#gggggg'},
        {'gradient_bottom': 'white'},
        {'fog': true},
        {'fog_color': 0},
        {'fog_density': 1.1},
        {'sunlight': 'false'},
        {'crowd': 1},
        {'extra': true},
        {
          'terrain': {'size': 1},
        },
        {'items': null},
        {
          'items': [tree, tree],
        },
        for (final bad in [
          {'id': base.id},
          {'id': 'x'},
          {'kind': 'route'},
          {'count': 2},
          {'visible': 0},
          {'yaw': null},
          {'scale': 0},
          {'width': 1},
          {'group': ' '},
          {'color': 'red'},
          {'points': []},
          {
            'points': [
              [0, 0, 0],
            ],
          },
          {
            'points': [
              [0, 'z'],
            ],
          },
          {
            'points': [
              [0, 0],
              [1, 1],
            ],
          },
          {
            'kind': 'road',
            'points': [
              [0, 0],
              [0, 0],
            ],
          },
          {'extra': true},
        ])
          {
            'items': [
              {...tree, ...bad},
            ],
          },
      ]) {
        expect(
          () => base.mutate((j) => j['world'] = invalid),
          throwsA(isA<DocumentError>()),
          reason: '$invalid',
        );
      }
    },
  );
  test('budget estimates expanded geometry without allocating the mesh', () {
    final base = DirectorDocument.blank('Budget');
    final thousand = newWorld()
      ..['items'] = [
        for (var i = 0; i < 1024; i++)
          worldItem('cherry', [
            [i.toDouble(), 0],
          ]),
      ];
    expect(
      base.mutate((j) => j['world'] = thousand).world!['items'],
      hasLength(1024),
    );
    for (final items in [
      [
        worldItem('route', [
          [0, 0],
          [1, 2],
        ], count: 1000000),
      ],
      [
        for (var i = 0; i < 170; i++)
          worldItem('pagoda', [
            [0, 0],
          ], visible: false),
      ],
      [
        worldItem('wall', List.generate(16000, (i) => [i / 10, 0])),
      ],
    ]) {
      expect(
        () => base.mutate((j) => j['world'] = {'items': items}),
        throwsA(
          isA<DocumentError>().having(
            (e) => e.reason,
            'reason',
            'geometry_budget_exceeded',
          ),
        ),
      );
    }
  });
  test('long scenes accept many tracks, paths, moves and cameras', () {
    final d = DirectorDocument.blank('Scene').mutate((j) {
      for (var i = 0; i < 26; i++) {
        final a = actor();
        if (i < 20) {
          a['kind'] = 'prop';
          a['geometry_key'] = 'prop.cube.v1';
          a['pose'] = 'none';
        }
        j['objects'].add(a);
        for (final property in [
          'position',
          'rotation',
          'scale',
          'color',
          'visible',
        ]) {
          j['tracks'].add({
            'id': const Uuid().v4(),
            'target_id': a['id'],
            'property': property,
            'keys': [
              {'frame': 0, 'value': a[property], 'easing': 'hold'},
            ],
          });
        }
      }
      j['duration_frames'] = 3600;
      for (var i = 0; i < 12; i++) {
        j['cameras'].add(
          DirectorDocument.newCamera('B', [300, 50, 300], [150, 0, 125], 35),
        );
      }
      for (var i = 0; i < 260; i++) {
        j['camera_moves'].add({
          'id': const Uuid().v4(),
          'camera_id': j['default_camera_id'],
          'kind': 'static',
          'start_frame': i,
          'end_frame': i + 1,
        });
      }
      for (var i = 0; i < 129; i++) {
        j['motion_paths'].add({
          'id': const Uuid().v4(),
          'target_id': j['objects'].last['id'],
          'kind': 'line',
          'start_frame': i,
          'end_frame': i + 1,
          'easing': 'linear',
          'orient_to_path': false,
          'geometry': {
            'start': [0, 0, 0],
            'end': [1, 0, 0],
          },
        });
      }
    });
    expect(d.tracks, hasLength(130));
    expect(d.paths, hasLength(129));
    expect(d.moves, hasLength(260));
    expect(d.cameras, hasLength(13));
    expect(DirectorDocument.parse(d.encode()).toJson(), d.toJson());
    expect(
      () => d.mutate(
        (j) => j['tracks'].add({
          'id': const Uuid().v4(),
          'target_id': j['objects'].last['id'],
          'property': 'color',
          'keys': [
            {'frame': 0, 'value': '#000000', 'easing': 'hold'},
          ],
        }),
      ),
      throwsA(isA<DocumentError>()),
    );
    expect(
      () => d.mutate(
        (j) => j['motion_paths'].add({
          ...j['motion_paths'].last,
          'id': const Uuid().v4(),
          'start_frame': 128,
          'end_frame': 129,
        }),
      ),
      throwsA(isA<DocumentError>()),
    );
  });
  test('file budget measures actual UTF-8 bytes before decoding', () {
    final text = DirectorDocument.blank('Scene').encode();
    final exact = text.padRight(DirectorDocument.maxBytes);
    expect(DirectorDocument.parse(exact).title, 'Scene');
    expect(
      () => DirectorDocument.parse('$exact '),
      throwsA(
        isA<DocumentError>().having(
          (e) => e.reason,
          'reason',
          'file_too_large',
        ),
      ),
    );
    expect(
      () => DirectorDocument.fromJson({
        'oversize': '汉' * (DirectorDocument.maxBytes ~/ 3),
      }),
      throwsA(
        isA<DocumentError>().having(
          (e) => e.reason,
          'reason',
          'file_too_large',
        ),
      ),
    );
  });
  test('thousands of keys also allow cuts and survive serialization', () {
    final d = DirectorDocument.blank('Scene').mutate((j) {
      final a = actor();
      j['objects'].add(a);
      j['tracks'].add({
        'id': const Uuid().v4(),
        'target_id': a['id'],
        'property': 'position',
        'keys': [
          for (var k = 0; k <= 2400; k++)
            {
              'frame': k,
              'value': [k / 10, 0, 0],
              'easing': 'linear',
            },
        ],
      });
      j['duration_frames'] = 2400;
      j['camera_cuts'].add({
        'id': const Uuid().v4(),
        'frame': 2300,
        'camera_id': j['default_camera_id'],
      });
    });
    expect(DirectorDocument.parse(d.encode()).toJson(), d.toJson());
  });
}
