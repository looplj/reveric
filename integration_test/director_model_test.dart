// 职责: 用真实 GPU 检查程序化模型经过本机 GLB 导入、保存与导演台场景构建的结果。
// 关联文件:
//   lib/shared/services/director/model_build_orchestrator.dart
//   lib/shared/services/director/prop_library.dart
//   lib/shared/services/director/scene_builder.dart
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/native.dart';
import 'package:reveric/shared/database/novel_content_database.dart'
    show NovelContentDatabase;
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/services/director/bob_renderer.dart';
import 'package:reveric/shared/services/director/model_build_orchestrator.dart';
import 'package:reveric/shared/services/director/bob_runner.dart';
import 'package:vector_math/vector_math.dart' as v;
import 'package:file_selector/file_selector.dart';
import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/services/director/commands.dart';
import 'package:reveric/shared/services/director/prop_library.dart';
import 'package:reveric/shared/services/director/scene_builder.dart';

Future<void> _checkPlacement(LocalProp prop, PropStorage storage) async {
  final history = CommandHistory(DirectorDocument.blank('Bob'));
  try {
    history.addLocalProp(prop);
    final doc = DirectorDocument.parse(history.document.encode());
    final data = await DirectorPropLibrary.load(
      prop.geometry,
      storage: storage,
    );
    final scene = SceneBuilder(doc, props: {prop.geometry: data.model});
    try {
      scene.apply(doc, 0, doc.defaultCameraId);
      // 场景文件可带非几何节点（例如相机），只对实际挂入的网格求并集。
      final nodes = scene.roots.values.single.meshNodes;
      expect(nodes, isNotEmpty);
      final bounds = nodes
          .map(
            (node) =>
                v.Aabb3.copy(node.mesh!.localBounds!)
                  ..transform(node.globalTransform),
          )
          .reduce((a, b) => a..hull(b));
      expect(bounds.min.y, closeTo(0, 1e-4));
      for (int i = 0; i < 3; i++) {
        expect(bounds.max[i] - bounds.min[i], closeTo(prop.size[i], 1e-4));
      }
    } finally {
      scene.dispose();
    }
  } finally {
    history.dispose();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  if (const BobRunner().supported) {
    testWidgets(
      'Bob lights survive GLB import, instance editing and re-rendering',
      (tester) async {
        await tester.runAsync(() async {
          final temp = await Directory.systemTemp.createTemp(
            'director_lights_',
          );
          final app = AppDatabase.forTest(NativeDatabase.memory());
          addTearDown(app.close);
          final storage = PropStorage(app, temp);
          final history = CommandHistory(DirectorDocument.blank('Lights'));
          try {
            const runner = BobRunner();
            final built = await runner.build('''
base = box(1) | mat("glass",transmission=0.75,ior=1.4,clearcoat=0.25)
light("point",at=(1,2,3),color="#ff8080",power=100)
light("spot",at=(0,1,2),dir=(0,1,0),angle=60,blend=0.25,power=50)
light("sun",dir=(0,0,-1),power=2)
''', preview: false);
            final prop = await PropImportOrchestrator().importGenerated(
              built.glb,
              'Lamp',
              storage: storage,
            );
            await DirectorPropLibrary.verify(
              prop.geometry,
              prop.size,
              storage: storage,
              requiredLights: 3,
            );
            final model = await DirectorPropLibrary.load(
              prop.geometry,
              storage: storage,
            );
            history.addLocalProp(prop);
            history.addLocalProp(prop);
            final original = history.document;
            final doc = original.mutate((j) {
              j['objects'][0]['color'] = '#FF0000';
              j['objects'][0]['model_lights'] = {
                'geometry_key': prop.geometry,
                'overrides': [
                  {'index': 0, 'color': '#00FF00', 'intensity': 0},
                  {'index': 1, 'intensity': 3},
                ],
              };
              j['objects'][1]['position'] = [5, 0, 0];
            });
            final builder = SceneBuilder(
              doc,
              props: {prop.geometry: model.model},
            );
            try {
              builder.apply(doc, 0, doc.defaultCameraId);
              PhysicallyBasedMaterial surface(Node root) =>
                  root.meshNodes.first.mesh!.primitives.first.material
                      as PhysicallyBasedMaterial;
              final glass = surface(builder.roots.values.first);
              final sibling = surface(builder.roots.values.last);
              expect(glass, isNot(same(sibling)));
              expect(glass.baseColorFactor, v.Vector4(1, 0, 0, 1));
              expect(glass.transmission, closeTo(.75, 1e-5));
              expect(glass.ior, closeTo(1.4, 1e-5));
              expect(glass.clearcoat, closeTo(.25, 1e-5));
              expect(sibling.baseColorFactor, isNot(glass.baseColorFactor));
              final first = builder.modelLights.values.first;
              final second = builder.modelLights.values.last;
              expect(first.map((l) => l.info.kind), [
                'point',
                'spot',
                'directional',
              ]);
              expect(
                first.first.info.intensity,
                closeTo(100 / (4 * math.pi), .0001),
              );
              expect(first.first.info.color, '#ff8080');
              expect(
                (first.first.component as PointLightComponent).light.intensity,
                0,
              );
              expect(
                (second.first.component as PointLightComponent).light.intensity,
                closeTo(100 / (4 * math.pi), .0001),
              );
              final transform = v.Matrix4.identity();
              final lights = bobModelLights(first, transform);
              expect(lights, isNot(contains('light("point"')));
              expect(lights, contains('light("spot"'));
              expect(lights, contains('light("sun"'));
              expect(
                bobModelLights(second, transform),
                contains('at=(6.0,3.5,-2.0)'),
              );
              await File('${temp.path}/scene.pipe').writeAsString('''
base = box(1)
$lights
render(size=(64,64),spp=1)
''');
              expect(
                await runner.renderStill(
                  temp,
                  width: 64,
                  height: 64,
                  cancelled: Completer<void>().future,
                ),
                isNotEmpty,
              );
              builder.apply(original, 0, original.defaultCameraId);
              expect(
                bobModelLights(first, transform),
                contains('light("point"'),
              );
            } finally {
              builder.dispose();
            }
          } finally {
            history.dispose();
            await temp.delete(recursive: true);
          }
        });
      },
      timeout: const Timeout(Duration(seconds: 130)),
    );
    testWidgets('Bundled Bob builds, previews and revises independent props', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final temp = await Directory.systemTemp.createTemp('director_bob_');
        final app = AppDatabase.forTest(NativeDatabase.memory());
        addTearDown(app.close);
        final storage = PropStorage(app, temp);
        try {
          const source =
              'base = cyl(0.25,0.08) | cut(cyl(0.04,0.12)) | mat("brass")';
          final db = NovelContentDatabase.forTest(NativeDatabase.memory());
          addTearDown(db.close);
          final service = ModelBuildOrchestrator(
            'test-work',
            db,
            storage: storage,
          );
          final first = await service.build(name: '黄铜底座', source: source);
          expect(first.preview!.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
          final id = first.result['model_id'] as String;
          final next = await service.build(
            name: '黄铜底座',
            source: source.replaceFirst('0.25', '0.5'),
            modelId: id,
            expectedRevision: 1,
            preview: false,
          );
          expect(next.preview, isNull);
          expect(next.result['revision'], 2);
          expect(
            next.result['geometry_key'],
            isNot(first.result['geometry_key']),
          );
          final reopened = ModelBuildOrchestrator(
            'test-work',
            db,
            storage: storage,
          );
          expect((await reopened.read(id, revision: 1))['source'], source);
          expect((await reopened.read(id))['revision'], 2);
          final props = await DirectorPropLibrary.list(storage: storage);
          expect(props, hasLength(2));
          for (final prop in props) {
            expect(prop.size[1], closeTo(.08, 1e-5));
            expect(
              prop.size[0],
              closeTo(
                prop.geometry == first.result['geometry_key'] ? .5 : 1,
                1e-5,
              ),
            );
            await _checkPlacement(prop, storage);
          }
        } finally {
          await temp.delete(recursive: true);
        }
      });
    }, timeout: const Timeout(Duration(seconds: 130)));
  }
  const inputs = String.fromEnvironment('DIRECTOR_MODEL_FIXTURES');
  if (inputs.isNotEmpty) {
    testWidgets('External GLB fixtures can be placed and reopened', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await Scene.initializeStaticResources();
        final temp = await Directory.systemTemp.createTemp('model_fixture_');
        final app = AppDatabase.forTest(NativeDatabase.memory());
        addTearDown(app.close);
        final storage = PropStorage(app, temp);
        try {
          final files = Directory(
            inputs,
          ).listSync().whereType<File>().where((f) => f.path.endsWith('.glb'));
          expect(files, isNotEmpty);
          for (final file in files) {
            final prop = await PropImportOrchestrator().run(
              pick: () async => XFile(file.path),
              storage: storage,
            );
            await _checkPlacement(prop!, storage);
          }
        } finally {
          await temp.delete(recursive: true);
        }
      });
    }, timeout: const Timeout(Duration(seconds: 120)));
  }
}
