// 职责: 验证导演台局部灯约束、主光色和道具自发光的批次编辑及关键帧。
// 关联文件:
//   lib/shared/models/director/document.dart
//   lib/shared/models/director/sampling.dart
//   lib/shared/models/director/schema.dart
//   lib/shared/services/director/batch_commands.dart
import 'dart:math' as math;
import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as v;
import 'package:reveric/shared/models/director/local_prop.dart';
import 'package:reveric/shared/services/director/model_lights.dart';
import 'package:reveric/shared/services/director/bob_renderer.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/director/properties.dart';
import 'package:reveric/shared/models/director/sampling.dart';
import 'package:reveric/shared/models/director/schema.dart';
import 'package:reveric/shared/services/director/batch_commands.dart';
import 'package:reveric/shared/services/director/commands.dart';

void main() {
  test('model light edits are bound to the GLB and isolated from samples', () {
    final h = CommandHistory(DirectorDocument.blank('Lights'));
    addTearDown(h.dispose);
    final prop = LocalProp(
      geometry: 'prop.local.${'a' * 64}.v1',
      name: 'Lamp',
      size: [1, 2, 1],
    );
    h.addLocalProp(prop);
    final settings = {
      'geometry_key': prop.geometry,
      'overrides': [
        {'index': 0, 'color': '#112233'},
        {'index': 1, 'intensity': 0},
      ],
    };
    h.execute((j) => j['objects'][0]['model_lights'] = settings);
    final saved = DirectorDocument.parse(h.document.encode());
    final frame = sampleDocument(saved, 0);
    frame.objects.single['model_lights']['overrides'][0]['color'] = '#ffffff';
    expect(sampleDocument(saved, 1).objects.single['model_lights'], settings);
    expect(saved.objects.single['model_lights'], settings);
    for (final invalid in [
      {...settings, 'geometry_key': 'prop.local.${'b' * 64}.v1'},
      for (final entry in [
        {'index': 1},
        {'index': 1, 'color': '#zzz'},
        {'index': 1, 'intensity': -1},
        {'index': 0, 'unknown': true},
        {'index': -1, 'intensity': 1},
        {'index': 1.5, 'intensity': 1},
      ])
        {
          ...settings,
          'overrides': [entry],
        },
      {
        ...settings,
        'overrides': [
          {'index': 0, 'color': '#001122'},
          {'index': 0, 'intensity': 2},
        ],
      },
    ]) {
      expect(
        () => saved.mutate((j) => j['objects'][0]['model_lights'] = invalid),
        throwsA(isA<DocumentError>()),
      );
    }
    h.undo();
    expect(h.document.objects.single.containsKey('model_lights'), isFalse);
    h.redo();
    expect(h.document.objects.single['model_lights'], settings);
  });

  test(
    'model lights follow nested transforms, visibility and isolated overrides',
    () {
      final template = Node();
      final lamp = Node(name: 'head')..position = v.Vector3(1, 0, 0);
      lamp.addComponent(PointLightComponent(PointLight(intensity: 5)));
      lamp.addComponent(
        SpotLightComponent(
          SpotLight(
            direction: v.Vector3(1, 0, 0),
            outerConeAngle: math.pi / 6,
            innerConeAngle: math.pi / 12,
            intensity: 2,
          ),
        ),
      );
      lamp.addComponent(
        DirectionalLightComponent(DirectionalLight(intensity: 3)),
      );
      template.add(lamp);
      final instance = template.clone();
      final parent = Node(
        localTransform: v.Matrix4.translationValues(1, 2, 0)
          ..rotateZ(math.pi / 2),
      );
      parent.add(instance);
      final lights = ModelLight.collect(instance);
      final matrix = v.Matrix4.translationValues(3, 0, 0);
      lights.first.apply({'color': '#FF0000', 'intensity': 4});
      final script = bobModelLights(lights, matrix);
      expect(
        script,
        contains(
          'light("point",at=(4.0,3.0,0.0),color="#ff0000",power=${16 * math.pi}',
        ),
      );
      expect(script, contains('light("sun"'));
      expect(script, contains('blend=0.5'));
      final spot = lights[1].component as SpotLightComponent;
      expect(
        spot.worldDirection.distanceTo(v.Vector3(0, 1, 0)),
        lessThan(1e-6),
      );
      expect((lamp.getComponent<PointLightComponent>()!).light.intensity, 5);
      lights.first.apply({'intensity': 0});
      expect(bobModelLights(lights, matrix), isNot(contains('"point"')));
      lights.first.apply(null);
      expect(bobModelLights(lights, matrix), contains('power=${20 * math.pi}'));
      parent.visible = false;
      expect(bobModelLights(lights, matrix), isEmpty);
    },
  );

  const point = {
    'kind': 'point',
    'color': '#FF0000',
    'position': [3, 6, -2],
    'range': 0,
    'intensity': 75,
  };
  final spot = {
    ...point,
    'kind': 'spot',
    'direction': [0, -3, 0],
    'angle': 45,
  };

  test('local lighting is independent of the world, undoable and portable', () {
    final h = CommandHistory(DirectorDocument.blank('Interior'));
    addTearDown(h.dispose);
    expect(h.document.keyShadows, isFalse);
    final outdoor = h.document.mutate((j) => j['world'] = newWorld());
    expect(outdoor.keyShadows, isTrue);
    expect(
      outdoor.mutate((j) => j['lighting']['key_shadows'] = false).keyShadows,
      isFalse,
    );
    applyDirectorCommands(h, [
      {
        'op': 'set_lights',
        'key_shadows': true,
        'lights': [point, spot],
      },
    ]);
    final saved = DirectorDocument.parse(h.document.encode());
    expect(saved.world, isNull);
    expect(saved.lighting['key_shadows'], isTrue);
    expect(saved.keyShadows, isTrue);
    expect(saved.lighting['lights'][0], point);
    expect(saved.lighting['lights'][1]['direction'], [0, -1, 0]);
    expect(sampleDocument(saved, 24).lighting, saved.lighting);
    applyDirectorCommands(h, [
      {'op': 'set_lights', 'lights': []},
    ]);
    expect(h.document.lighting['lights'], isEmpty);
    expect(h.document.lighting['key_shadows'], isTrue);
    h.undo();
    expect(h.document.lighting, saved.lighting);
  });

  test('invalid light sets leave existing lights untouched', () {
    final h = CommandHistory(DirectorDocument.blank('Set'));
    addTearDown(h.dispose);
    final before = h.document.encode();
    for (final invalid in [
      null,
      [
        point,
        {'kind': 'spot'},
      ],
      [
        {...point, 'angle': 30},
      ],
      [
        {...point, 'intensity': -1},
      ],
      [
        {...point, 'range': -1},
      ],
      [
        {...point, 'color': 'red'},
      ],
      [
        {
          ...spot,
          'direction': [0, 0, 0],
        },
      ],
      [
        {...spot, 'angle': 90},
      ],
      [
        {...spot, 'angle': 0},
      ],
      List.filled(maxLocalLights + 1, point),
    ]) {
      expect(
        () => applyDirectorCommands(h, [
          {'op': 'set_lights', 'lights': invalid},
        ]),
        throwsA(isA<DocumentError>()),
      );
      expect(h.document.encode(), before);
    }
  });

  test('key light tint and prop emission are animated independently', () {
    final h = CommandHistory(DirectorDocument.blank('Pulse'));
    addTearDown(h.dispose);
    h.addObject('prop.cube.v1', 'Emitter');
    h.addObject('actor.male.v1', 'Actor');
    final prop = h.document.objects.first['id'];
    final actor = h.document.objects.last['id'];
    final raw = h.document.toJson();
    raw['lighting'].remove('key_color');
    raw['objects'][0].remove('emissive_strength');
    final original = DirectorDocument.fromJson(raw);
    expect(original.lighting['key_color'], '#FFFFFF');
    expect(original.objects.first['emissive_strength'], 0);
    final byTarget = directorSchema()['properties_by_target'];
    expect(byTarget['prop'], contains('emissive_strength'));
    expect(byTarget['actor'], isNot(contains('emissive_strength')));
    expect(byTarget['document_id'], contains('lighting.key_color'));
    applyDirectorCommands(h, [
      for (final frame in [0, 24]) ...[
        {
          'op': 'set_key',
          'target_id': h.document.id,
          'property': 'lighting.key_color',
          'value': frame == 0 ? '#FF0000' : '#0000FF',
          'frame': frame,
        },
        {
          'op': 'set_key',
          'target_id': prop,
          'property': 'emissive_strength',
          'value': frame == 0 ? 0 : 4,
          'frame': frame,
        },
      ],
    ]);
    final sample = sampleDocument(h.document, 12);
    expect(sample.lighting['key_color'], '#BC00BC');
    expect(sample.objects.first['emissive_strength'], 2);
    for (final (target, value) in [(actor, 1), (prop, -1), (prop, 101)]) {
      expect(
        () => h.upsertKey(target, 'emissive_strength', 12, value),
        throwsA(isA<DocumentError>()),
      );
    }
  });
}
