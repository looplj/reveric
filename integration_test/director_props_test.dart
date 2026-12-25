// 职责: 用真实 GPU 验证内置道具缓存、失败重试、实例隔离、尺寸与 PNG 渲染。
// 关联文件:
//   lib/shared/services/director/prop_models.dart
//   lib/shared/services/director/scene_builder.dart
//   lib/shared/services/director/renderer.dart
//   lib/shared/models/director/presets.dart
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_scene/scene.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/director/prop_catalog.dart';
import 'package:reveric/shared/services/director/commands.dart';
import 'package:reveric/shared/services/director/background_image.dart';
import 'package:reveric/shared/services/director/prop_models.dart';
import 'package:reveric/shared/services/director/renderer.dart';
import 'package:reveric/shared/services/director/scene_builder.dart';
import 'package:vector_math/vector_math.dart' as v;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => binding.platformDispatcher.semanticsEnabledTestValue = false);
  tearDown(binding.platformDispatcher.clearSemanticsEnabledTestValue);
  testWidgets(
    'prop material overrides preserve sibling instances and survive PNG export',
    (tester) async {
      await tester.runAsync(() async {
        final temp = await Directory.systemTemp.createTemp('director_surface_');
        final store = BackgroundImageOrchestrator(support: temp);
        final renderer = DirectorRenderer(backgrounds: store);
        final history = CommandHistory(DirectorDocument.blank('Materials'));
        try {
          history.addObject('prop.cube.v1', 'Tinted');
          history.addObject('prop.cube.v1', 'Plain');
          final plain = history.document.mutate((j) {
            j['objects'][0]['color'] = '#FFFFFF';
            j['objects'][1]['position'] = [1.5, 0, 0];
            j['output'] = {
              'width': 640,
              'height': 360,
              'aspect_mode': 'auto',
              'background': '#8080FF',
            };
          });
          final original = await renderer.capture(
            plain,
            0,
            plain.defaultCameraId,
          );
          final digest = await store.importImage(
            pick: () async => XFile.fromData(original, path: '纹理.png'),
          );
          expect(digest, isNotNull);
          final textured = plain.mutate((j) {
            j['objects'][0]['material'] = {
              'base_color_map': digest,
              'normal_map': digest,
              'metallic': .28,
              'roughness': .51,
            };
          });
          expect(
            SceneBuilder.layoutOf(plain),
            isNot(SceneBuilder.layoutOf(textured)),
          );
          final loaded = await PropModels.load(textured, images: store);
          final builder = SceneBuilder(textured, props: loaded);
          try {
            builder.apply(textured, 0, textured.defaultCameraId);
            final first = builder
                .roots
                .values
                .first
                .meshNodes
                .first
                .mesh!
                .primitives
                .first;
            final second = builder
                .roots
                .values
                .last
                .meshNodes
                .first
                .mesh!
                .primitives
                .first;
            final material = first.material as PhysicallyBasedMaterial;
            expect(material.metallicFactor, closeTo(.28, 1e-5));
            expect(material.roughnessFactor, closeTo(.51, 1e-5));
            expect(material.baseColorTexture, isNotNull);
            expect(material.normalTexture, isNotNull);
            expect(
              (second.material as PhysicallyBasedMaterial).baseColorTexture,
              isNull,
            );
            final uv = first.geometry.extractMeshData().texCoords!;
            expect(uv.toSet().length, greaterThan(1));
            final edited = textured.mutate((j) {
              j['objects'][0]['material']['metallic'] = .78;
            });
            expect(
              SceneBuilder.layoutOf(edited),
              SceneBuilder.layoutOf(textured),
            );
            builder.apply(edited, 0, edited.defaultCameraId);
            expect(
              (first.material as PhysicallyBasedMaterial).metallicFactor,
              closeTo(.78, 1e-5),
            );
            expect(material.metallicFactor, closeTo(.28, 1e-5));
            expect(
              (first.material as PhysicallyBasedMaterial).baseColorTexture,
              same(material.baseColorTexture),
            );
          } finally {
            builder.dispose();
          }
          final png = await renderer.capture(
            textured,
            0,
            textured.defaultCameraId,
          );
          expect(listEquals(original, png), isFalse);
          final missing = textured.mutate((j) {
            j['objects'][0]['material']['normal_map'] = 'f' * 64;
          });
          await expectLater(
            renderer.capture(missing, 0, missing.defaultCameraId),
            throwsA(isA<PropTextureUnavailable>()),
          );
        } finally {
          renderer.dispose();
          history.dispose();
          await temp.delete(recursive: true);
        }
      });
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );

  testWidgets(
    'builtin GLB props load at meter scale and render',
    (tester) async {
      await tester.runAsync(() async {
        const requested = String.fromEnvironment('DIRECTOR_ACCEPTANCE_DIR');
        final root = requested.isEmpty
            ? await Directory.systemTemp.createTemp('reveric_props_')
            : await Directory(requested).create(recursive: true);
        await Scene.initializeStaticResources();
        final renderer = DirectorRenderer();
        final originalPrint = debugPrint;
        var decodes = 0;
        debugPrint = (String? message, {int? wrapWidth}) {
          if (message?.startsWith('Unpacking glTF (nodes: 1,') == true) {
            decodes++;
          }
          originalPrint(message, wrapWidth: wrapWidth);
        };
        try {
          final failing = CommandHistory(DirectorDocument.blank('Retry'));
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          var failedReads = 0;
          failing.addObject('prop.wall.v1', 'Wall');
          messenger.setMockMessageHandler('flutter/assets', (_) async {
            failedReads++;
            return null;
          });
          try {
            await expectLater(
              Future.wait([
                for (var i = 0; i < 3; i++) PropModels.load(failing.document),
              ]),
              throwsA(isA<FlutterError>()),
            );
            expect(failedReads, 1);
          } finally {
            messenger.setMockMessageHandler('flutter/assets', null);
            failing.dispose();
          }
          for (final prop in propPresets) {
            final history = CommandHistory(DirectorDocument.blank(prop.name));
            try {
              final key = 'prop.${prop.name}.v1';
              history.addObject(key, prop.name);
              final size = prop.size;
              final extent = size.reduce(math.max);
              history.execute((json) {
                json['output'] = {
                  'width': 640,
                  'height': 360,
                  'aspect_mode': 'auto',
                  'background': '#BFC5CC',
                };
                json['cameras'][0]['near'] = math.min(.05, extent / 10);
                json['cameras'][0]['far'] = math.max(200.0, extent * 5);
                json['cameras'][0]['position'] = [
                  extent * 1.8,
                  extent * 1.5,
                  extent * 2.4,
                ];
                json['cameras'][0]['camera_target'] = {
                  'type': 'point',
                  'position': [
                    0,
                    prop.defaultPosition[1] + prop.minimum[1] + size[1] / 2,
                    0,
                  ],
                };
              });
              final document = DirectorDocument.parse(
                history.document.encode(),
              );
              // 主视口、预览、导出同时请求；失败过的 wall 也必须能重新加载。
              final concurrent = await Future.wait([
                for (var i = 0; i < 3; i++) PropModels.load(document),
              ]);
              final models = concurrent.first;
              for (final loaded in concurrent.skip(1)) {
                expect(loaded[key], same(models[key]));
              }
              expect((await PropModels.load(document))[key], same(models[key]));
              final bounds = models[key]!.combinedLocalBounds!;
              for (var axis = 0; axis < 3; axis++) {
                expect(
                  bounds.max[axis] - bounds.min[axis],
                  closeTo(size[axis], 1e-5),
                );
              }
              for (var axis = 0; axis < 3; axis++) {
                expect(bounds.min[axis], closeTo(prop.minimum[axis], 1e-5));
              }
              final scene = SceneBuilder(document, props: models);
              final edited = document.mutate((json) {
                json['objects'][0]['position'] = [2, 1, 0];
                json['objects'][0]['color'] = '#FF0000';
              });
              final other = SceneBuilder(edited, props: concurrent.last);
              try {
                scene.apply(document, 0, document.defaultCameraId);
                other.apply(edited, 0, edited.defaultCameraId);
                final first = scene.roots.values.single;
                final second = other.roots.values.single;
                second.highlightColor = v.Vector4(0, 1, 0, 1);
                expect(first.position.x, 0);
                expect(second.position.x, 2);
                expect(first.highlightColor, isNull);
                expect(models[key]!.highlightColor, isNull);
                final originalPrimitive =
                    first.meshNodes.first.mesh!.primitives.first;
                final editedPrimitive =
                    second.meshNodes.first.mesh!.primitives.first;
                expect(
                  originalPrimitive.geometry,
                  same(editedPrimitive.geometry),
                );
                expect(
                  (originalPrimitive.material as PhysicallyBasedMaterial)
                      .baseColorFactor,
                  prop.hasOriginalColors
                      ? (models[key]!
                                    .meshNodes
                                    .first
                                    .mesh!
                                    .primitives
                                    .first
                                    .material
                                as PhysicallyBasedMaterial)
                            .baseColorFactor
                      : v.Vector4(1, 1, 1, 1),
                );
                expect(
                  originalPrimitive.material.doubleSided,
                  models[key]!
                      .meshNodes
                      .first
                      .mesh!
                      .primitives
                      .first
                      .material
                      .doubleSided,
                );
                if (prop.name == 'plane') {
                  expect(originalPrimitive.material.doubleSided, isTrue);
                }
                expect(
                  (editedPrimitive.material as PhysicallyBasedMaterial)
                      .baseColorFactor,
                  v.Vector4(1, 0, 0, 1),
                );
                expect(
                  (editedPrimitive.material as PhysicallyBasedMaterial)
                      .vertexColorWeight,
                  0,
                );
                if (prop.hasOriginalColors) {
                  other.apply(document, 0, document.defaultCameraId);
                  expect(
                    editedPrimitive.material,
                    same(
                      models[key]!
                          .meshNodes
                          .first
                          .mesh!
                          .primitives
                          .first
                          .material,
                    ),
                  );
                }
                expect(
                  scene.roots.values.single.children.first,
                  isNot(same(models[key])),
                );
                expect(scene.owners.length, greaterThan(1));
                if (prop.lodTriangles > 0) {
                  final nodes = first.children;
                  expect(nodes.first.visible, isTrue);
                  expect(nodes.last.visible, isFalse);
                  final wide = document.mutate((j) {
                    j['cameras'][0]['position'] = [0, extent, extent * 40];
                  });
                  scene.apply(wide, 0, wide.defaultCameraId);
                  expect(nodes.first.visible, isFalse);
                  expect(nodes.last.visible, isTrue);
                  expect(
                    scene.owners[nodes.last],
                    document.objects.single['id'],
                  );
                  scene.apply(document, 0, document.defaultCameraId);
                  expect(nodes.first.visible, isTrue);
                  expect(nodes.last.visible, isFalse);
                }
              } finally {
                scene.dispose();
                other.dispose();
              }
              final bytes = await renderer.capture(
                document,
                0,
                document.defaultCameraId,
              );
              final codec = await ui.instantiateImageCodec(bytes);
              final frame = await codec.getNextFrame();
              expect((frame.image.width, frame.image.height), (640, 360));
              if (prop.name == 'transit_sedan' ||
                  prop.name == 'buildings_cafe') {
                // The catalogue preview uses Blender swatches. Check the actual
                // glTF shader output too, against the neutral background.
                final rgba = await frame.image.toByteData();
                final pixels = rgba!.buffer.asUint8List();
                var chromatic = 0;
                for (var offset = 0; offset < pixels.length; offset += 4) {
                  if ((pixels[offset] - pixels[offset + 2]).abs() > 25) {
                    chromatic++;
                  }
                }
                expect(chromatic, greaterThan(500), reason: prop.name);
              }
              frame.image.dispose();
              codec.dispose();
              await File('${root.path}/${prop.name}.png').writeAsBytes(bytes);
            } finally {
              history.dispose();
            }
          }
          const input = String.fromEnvironment('DIRECTOR_DOCUMENT_FILE');
          if (input.isNotEmpty) {
            final document = DirectorDocument.parse(
              await File(input).readAsString(),
            );
            final bytes = await renderer.capture(
              document,
              0,
              document.cameras.last['id'],
            );
            await File('${root.path}/staging-overview.png').writeAsBytes(bytes);
          }
          expect(
            decodes,
            propPresets.length +
                propPresets.where((p) => p.lodTriangles > 0).length,
          );
          debugPrint('DIRECTOR_PROP_DECODES=$decodes');
          debugPrint('DIRECTOR_PROP_ARTIFACTS=${root.path}');
        } finally {
          debugPrint = originalPrint;
          renderer.dispose();
        }
      });
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 12)),
  );
}
