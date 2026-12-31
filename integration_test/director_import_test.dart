// 职责: 用真实 GPU 验证静态 GLB 的父子变换、底面居中、导入去重与重开。
// 关联文件:
//   lib/shared/services/director/prop_glb.dart
//   lib/shared/services/director/prop_library.dart
//   lib/shared/services/director/scene_builder.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/services/director/commands.dart';
import 'package:reveric/shared/services/director/prop_library.dart';
import 'package:reveric/shared/services/director/scene_builder.dart';

Future<XFile> _transformedCube({bool firstFaceOnly = false}) async {
  final original = await rootBundle.load(
    'assets/director/models/props/cube.glb',
  );
  final jsonEnd = 20 + original.getUint32(12, Endian.little);
  final json = jsonDecode(
    utf8.decode(Uint8List.sublistView(original, 20, jsonEnd)),
  );
  if (firstFaceOnly) {
    // 只绘制 X = -0.5 的两个三角形，位置缓冲仍包含整个立方体。
    final primitive = json['meshes'][0]['primitives'][0];
    json['accessors'][primitive['indices']]['count'] = 6;
  }
  json['nodes'] = [
    {
      'translation': [13, -15, 21],
      'children': [1],
    },
    {
      'mesh': 0,
      'scale': [2, 3, 4],
    },
  ];
  final text = utf8.encode(jsonEncode(json));
  final end = 20 + (text.length + 3) ~/ 4 * 4;
  final bytes = Uint8List(end + original.lengthInBytes - jsonEnd);
  bytes.setRange(0, 20, Uint8List.sublistView(original, 0, 20));
  bytes.fillRange(20, end, 32);
  bytes.setRange(20, 20 + text.length, text);
  bytes.setRange(end, bytes.length, Uint8List.sublistView(original, jsonEnd));
  ByteData.sublistView(bytes)
    ..setUint32(8, bytes.length, Endian.little)
    ..setUint32(12, end - 20, Endian.little);
  return XFile.fromData(bytes, path: '立方体.GLB');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Imported GLB uses its transformed bounds after re-opening', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await Scene.initializeStaticResources();
      final temp = await Directory.systemTemp.createTemp('director_glb_');
      final app = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(app.close);
      final storage = PropStorage(app, temp);
      final history = CommandHistory(DirectorDocument.blank('GLB'));
      try {
        for (var i = 0; i < 2; i++) {
          final item = await PropImportOrchestrator().run(
            pick: _transformedCube,
            storage: storage,
          );
          expect(item!.size, [2, 3, 4]);
          expect(item.name, '立方体');
        }
        final item = (await DirectorPropLibrary.list(storage: storage)).single;
        history.addLocalProp(item);
        final document = DirectorDocument.parse(history.document.encode());
        final loaded = await DirectorPropLibrary.load(
          item.geometry,
          storage: storage,
        );
        final scene = SceneBuilder(
          document,
          props: {item.geometry: loaded.model},
        );
        try {
          scene.apply(document, 0, document.defaultCameraId);
          expect(scene.scene.findInvertedMeshes(), isEmpty);
          final bounds = scene.roots.values.single.combinedLocalBounds!;
          expect(bounds.min.storage, [-1, 0, -2]);
          expect(bounds.max.storage, [1, 3, 2]);
        } finally {
          scene.dispose();
        }
        // 两个实例共用同一个底面居中的 GLB，偏心旋转只改变指定实例的根变换。
        history.addLocalProp(item);
        final pair = history.document.mutate((j) {
          j['objects'][0]['pivot_m'] = [-1, 0, 0];
          j['objects'][0]['scale'] = [2, 1, 1];
          j['objects'][0]['rotation'] = [0, 1, 0, 0];
        });
        final twins = SceneBuilder(pair, props: {item.geometry: loaded.model});
        try {
          twins.apply(pair, 0, pair.defaultCameraId);
          final roots = twins.roots.values;
          expect(roots.first.position.storage, [-4, 0, 0]);
          expect(roots.last.position.storage, [0, 0, 0]);
          for (final root in roots) {
            expect(root.combinedLocalBounds!.min.storage, [-1, 0, -2]);
          }
        } finally {
          twins.dispose();
        }
        final face = await PropImportOrchestrator().run(
          pick: () => _transformedCube(firstFaceOnly: true),
          storage: storage,
        );
        expect(face!.size, [0, 3, 4]);
      } finally {
        history.dispose();
        await temp.delete(recursive: true);
      }
    });
  }, timeout: const Timeout(Duration(seconds: 90)));
}
