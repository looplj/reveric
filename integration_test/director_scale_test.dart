// 职责: 在桌面 GPU 验证千件道具场景的加载、逐帧采样、渲染和回读。
// 关联文件:
//   lib/shared/services/director/scene_builder.dart
//   lib/shared/services/director/prop_models.dart
//   lib/shared/models/director/sampling.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/services/director/locations.dart';
import 'package:reveric/shared/services/director/commands.dart';
import 'package:reveric/shared/services/director/prop_models.dart';
import 'package:reveric/shared/services/director/scene_builder.dart';
import 'package:uuid/uuid.dart';

DirectorDocument _largeScene() {
  final history = CommandHistory(DirectorDocument.blank('Crowd'));
  try {
    history.addObject('prop.cube.v1', 'Block');
    final prop = history.document.objects.single;
    return history.document.mutate((json) {
      json['world'] = buildLocation('ancient_street');
      json['cameras'][0]['position'] = [0, 6, 15];
      json['cameras'][0]['focal_length_mm'] = 20;
      json['objects'] = [
        for (var i = 0; i < 1024; i++)
          {
            ...prop,
            'id': const Uuid().v4(),
            'position': [(i % 32 - 15.5) * .25, 0, 7 - (i ~/ 32) * .75],
            'scale': [.15, .4, .15],
          },
      ];
    });
  } finally {
    history.dispose();
  }
}

// toByteData 强制等待 GPU 完成，统计值含回读时间，不代表屏幕刷新率。
Future<void> _draw(
  SceneBuilder builder,
  DirectorDocument document,
  int frame,
) async {
  final camera = builder.apply(document, frame, document.defaultCameraId);
  final recorder = ui.PictureRecorder();
  builder.scene.render(
    camera,
    ui.Canvas(recorder),
    viewport: const ui.Rect.fromLTWH(0, 0, 1280, 720),
    pixelRatio: 1,
  );
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(1280, 720);
    try {
      final result = await image.toByteData();
      expect(result!.lengthInBytes, 1280 * 720 * 4);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => binding.platformDispatcher.semanticsEnabledTestValue = false);
  tearDown(binding.platformDispatcher.clearSemanticsEnabledTestValue);
  testWidgets(
    '1024 prop world GPU capture throughput',
    (tester) async {
      await tester.runAsync(() async {
        await Scene.initializeStaticResources();
        final before = ProcessInfo.currentRss;
        final watch = Stopwatch()..start();
        final document = _largeScene();
        final builder = SceneBuilder(
          document,
          props: await PropModels.load(document),
        );
        try {
          await _draw(builder, document, 0);
          final loadMs = watch.elapsedMilliseconds;
          expect(builder.roots, hasLength(1024));
          const frames = 30;
          watch.reset();
          for (var i = 1; i <= frames; i++) {
            await _draw(builder, document, i);
          }
          watch.stop();
          final metrics = {
            'props': builder.roots.length,
            'firstFrameMs': loadMs,
            'frames': frames,
            'fpsWithReadback': frames * 1e6 / watch.elapsedMicroseconds,
            'rssBefore': before,
            'rssAfter': ProcessInfo.currentRss,
            'peakRss': ProcessInfo.maxRss,
            'frame': builder.scene.renderStats.latest?.counters.toJson(),
          };
          debugPrint('DIRECTOR_GPU_METRICS=${jsonEncode(metrics)}');
          const output = String.fromEnvironment('DIRECTOR_ACCEPTANCE_DIR');
          if (output.isNotEmpty) {
            final directory = await Directory(output).create(recursive: true);
            await File(
              '${directory.path}/gpu.json',
            ).writeAsString(jsonEncode(metrics));
          }
        } finally {
          builder.dispose();
        }
      });
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
