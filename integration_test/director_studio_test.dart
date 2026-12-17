// 职责: 用真实 GPU 验证室内背景、局部灯、发光材质和随骨骼运动的武器。
// 关联文件:
//   lib/shared/services/director/renderer.dart
//   lib/shared/services/director/background_image.dart
//   lib/shared/services/director/scene_builder.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/director/presets.dart';
import 'package:reveric/shared/services/director/background_image.dart';
import 'package:reveric/shared/services/director/batch_commands.dart';
import 'package:reveric/shared/services/director/commands.dart';
import 'package:reveric/shared/services/director/prop_models.dart';
import 'package:reveric/shared/services/director/renderer.dart';
import 'package:reveric/shared/services/director/scene_builder.dart';
import 'package:vector_math/vector_math.dart' as v;

Future<Uint8List> _pixels(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  try {
    return (await frame.image.toByteData())!.buffer.asUint8List();
  } finally {
    frame.image.dispose();
    codec.dispose();
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => binding.platformDispatcher.semanticsEnabledTestValue = false);
  tearDown(binding.platformDispatcher.clearSemanticsEnabledTestValue);

  testWidgets(
    'studio lights, image and held props reach GPU output',
    (tester) async {
      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('reveric_studio_');
        debugPrint('STUDIO_ARTIFACTS=${dir.path}');
        final store = BackgroundImageOrchestrator(support: dir);
        final renderer = DirectorRenderer(backgrounds: store);
        final history = CommandHistory(DirectorDocument.blank('Studio'));
        Future<Uint8List> draw(DirectorDocument doc, String name) async {
          final png = await renderer.capture(doc, 0, doc.defaultCameraId);
          await File('${dir.path}/$name.png').writeAsBytes(png);
          return png;
        }

        try {
          final empty = history.document.mutate((j) {
            j['output'] = {
              'width': 640,
              'height': 360,
              'background': '#1247BC',
              'aspect_mode': 'auto',
            };
            j['world'] = newStudioWorld()..['ground'] = 'none';
          });
          final blue = await draw(empty, 'blue');
          final key = await store.importImage(
            pick: () async => XFile.fromData(blue, path: '天空.png'),
          );
          final image = empty.mutate((j) {
            j['output']['background'] = '#000000';
            j['world']['background'] = 'image';
            j['world']['background_image'] = key;
          });
          final pixels = await _pixels(await draw(image, 'image'));
          expect(pixels.take(3), [18, 71, 188]);
          history.addObject('prop.cube.v1', 'Block');
          final base = history.document.mutate((j) {
            j['output'] = image.toJson()['output'];
            j['world'] = empty.world;
            j['lighting']['ambient_intensity'] = 0;
            j['lighting']['key_intensity'] = 0;
            j['objects'][0]['position'] = [0, 0, 0];
            j['objects'][0]['scale'] = [2, 2, 2];
            j['cameras'][0]['position'] = [0, 1, 6];
            j['cameras'][0]['camera_target'] = {
              'type': 'point',
              'position': [0, 1, 0],
            };
          });
          Future<int> red(DirectorDocument doc, String name) async {
            final px = await _pixels(await draw(doc, name));
            return px[(180 * 640 + 320) * 4];
          }

          const point = {
            'kind': 'point',
            'color': '#FF0000',
            'intensity': 50,
            'range': 10,
            'position': [0, 1, 3],
          };
          DirectorDocument lit(Json light) => base.mutate((j) {
            j['lighting']['lights'] = [light];
          });
          DirectorDocument spot(int z) => lit({
            ...point,
            'kind': 'spot',
            'direction': [0, 0, z],
            'angle': 30,
          });
          final dark = await red(base, 'dark');
          final nearby = await red(lit(point), 'point');
          final away = await red(spot(1), 'away');
          final aimed = await red(spot(-1), 'aimed');
          final glowing = await red(
            base.mutate((j) {
              j['objects'][0]['color'] = '#FF0000';
              j['objects'][0]['emissive_strength'] = 3;
            }),
            'glow',
          );
          debugPrint('red channel: $dark $nearby $away $aimed $glowing');
          expect(nearby, greaterThan(dark + 20));
          expect(aimed, greaterThan(away + 20));
          expect(glowing, greaterThan(dark + 20));

          for (final geometry in ['actor.male.v1', 'actor.female.v1']) {
            final h = CommandHistory(empty);
            try {
              h.addObject(geometry, 'Actor');
              h.addObject('prop.sword.v1', 'Sword');
              final actor = h.document.objects.first['id'],
                  prop = h.document.objects.last['id'];
              applyDirectorCommands(h, [
                {
                  'op': 'attach_prop',
                  'actor_id': actor,
                  'prop_id': prop,
                  'bone': 'rightHand',
                  'offset': [0, .08, 0],
                  'rotation': [.707, 0, 0, .707],
                },
                for (final (frame, pose) in [(0, 'fight'), (24, 'kick')])
                  {
                    'op': 'set_key',
                    'target_id': actor,
                    'property': 'pose',
                    'frame': frame,
                    'value': posePreset(pose, geometry).toJson(),
                  },
              ]);
              final doc = h.document;
              final scene = SceneBuilder(
                doc,
                props: await PropModels.load(doc),
              );
              try {
                for (final frame in [0, 12, 24]) {
                  scene.apply(doc, frame, doc.defaultCameraId);
                  final hand = scene.actors[actor]!.model
                      .getChildByName('hand_r')!
                      .globalTransform
                      .transformed3(v.Vector3(0, .08, 0));
                  expect(
                    hand.distanceTo(
                      scene.roots[prop]!.globalTransform.getTranslation(),
                    ),
                    lessThan(.0001),
                  );
                }
                await draw(doc, geometry);
              } finally {
                scene.dispose();
              }
            } finally {
              h.dispose();
            }
          }
        } finally {
          renderer.dispose();
          history.dispose();
        }
      });
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
