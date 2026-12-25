// 职责: 用真实 GPU 验证静帧重绘、室内背景、局部灯、发光材质和随骨骼运动的武器。
// 关联文件:
//   lib/shared/services/director/renderer.dart
//   lib/shared/services/director/background_image.dart
//   lib/shared/services/director/scene_builder.dart
//   lib/shared/widgets/director/viewport.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_scene/scene.dart' as scene;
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
import 'package:reveric/shared/services/director/session.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/director/viewport.dart';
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

  // 首次打开时默认环境光仍在分帧预过滤，必须先于离屏导出测试运行。
  testWidgets(
    'idle viewport repaints when the default environment finishes filtering',
    (tester) async {
      await tester.runAsync(scene.Scene.initializeStaticResources);
      final session = DirectorSession(DirectorDocument.blank('Studio'));
      final view = ViewState()..output = true;
      try {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RevericTheme(
              data: RevericThemeData.reveric,
              child: RepaintBoundary(
                child: DirectorViewport(session: session, view: view),
              ),
            ),
          ),
        );
        final viewport = tester.widget<scene.SceneView>(
          find.byType(scene.SceneView),
        );
        final stats = viewport.scene!.renderStats;
        final first = stats.frameCount;
        expect(first, greaterThan(0));
        await tester.runAsync(
          () => scene.Material.getDefaultEnvironmentMap().radianceComplete,
        );
        await tester.pump();
        expect(stats.frameCount, greaterThan(first));
        final settled = stats.frameCount;
        await tester.pump();
        expect(stats.frameCount, settled);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        view.dispose();
        session.dispose();
      }
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(seconds: 30)),
  );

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
              for (final side in ['left_wing', 'right_wing']) {
                h.addObject('prop.trapezoid.v1', side);
                h.execute((j) {
                  final wing = j['objects'].last;
                  wing['scale'] = [.5, 1.1, 1];
                  wing['color'] = '#26496D';
                });
                applyDirectorCommands(h, [
                  {
                    'op': 'attach_prop',
                    'actor_id': actor,
                    'prop_id': h.document.objects.last['id'],
                    'preset': side,
                  },
                ]);
              }
              final doc = DirectorDocument.parse(h.document.encode());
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
                  // 在渲染骨架的胸部坐标系内核对两侧翼尖，确保转身后仍向后展开。
                  final inverse = v.Matrix4.inverted(
                    scene.actors[actor]!.model
                        .getChildByName('spine_02')!
                        .globalTransform,
                  );
                  for (final wing in doc.objects.skip(2)) {
                    final transform =
                        inverse * scene.roots[wing['id']]!.globalTransform;
                    final root = transform.getTranslation();
                    final tip = transform.transformed3(v.Vector3(0, 1, 0));
                    expect(root.z, lessThan(0));
                    expect(tip.z, lessThan(root.z));
                    expect(
                      tip.x,
                      wing['name'] == 'left_wing'
                          ? greaterThan(root.x)
                          : lessThan(root.x),
                    );
                  }
                }
                expect(scene.scene.findInvertedMeshes(), isEmpty);
                await draw(doc, geometry);
              } finally {
                scene.dispose();
              }
            } finally {
              h.dispose();
            }
          }
          final wings = CommandHistory(empty);
          try {
            wings.addObject('actor.male.v1', 'Actor');
            wings.addObject('prop.wings.v1', 'Wings');
            applyDirectorCommands(wings, [
              {
                'op': 'attach_prop',
                'actor_id': wings.document.objects.first['id'],
                'prop_id': wings.document.objects.last['id'],
                'preset': 'back',
              },
            ]);
            final pair = DirectorDocument.parse(wings.document.encode());
            expect(pair.objects.last['color'], '#FFFFFF');
            for (final (angle, eye) in [
              ('front', [0, 1.2, 5.4]),
              ('back', [-1.9, 1.95, -5.1]),
              ('side', [4.8, 2.3, -2.6]),
            ]) {
              final view = pair.mutate((j) {
                j['output'] = {
                  'width': 1280,
                  'height': 720,
                  'background': '#303742',
                };
                j['objects'][0]['color'] = '#858D97';
                j['lighting']['ambient_intensity'] = .78;
                j['lighting']['key_direction'] = [
                  -.4,
                  -1,
                  angle == 'front' ? -.7 : .7,
                ];
                j['lighting']['key_intensity'] = 2.5;
                j['cameras'][0]['position'] = eye;
                j['cameras'][0]['focal_length_mm'] = 52;
                j['cameras'][0]['camera_target'] = {
                  'type': 'point',
                  'position': [0, 1, -.22],
                };
              });
              final pixels = await _pixels(await draw(view, 'wings-$angle'));
              var bright = 0;
              for (var i = 0; i < pixels.length; i += 4) {
                if (pixels[i] > 160) {
                  bright++;
                }
              }
              expect(bright, greaterThan(2000), reason: angle);
            }
          } finally {
            wings.dispose();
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
