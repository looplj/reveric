// 职责: 在真实 GPU 上验证布景环境、时刻、降雨和导出的一致性。
// 关联文件:
//   lib/shared/services/director/renderer.dart
//   lib/shared/services/director/scene_builder.dart
//   lib/shared/services/director/atmosphere.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/services/director/renderer.dart';
import 'package:reveric/shared/services/director/scene_builder.dart';

DirectorDocument _scene(
  String template, {
  String weather = 'clear',
  double hour = 15,
}) => DirectorDocument.blank(template).mutate((json) {
  json['world'] = newWorld(template)
    ..['weather'] = weather
    ..['hour'] = hour;
  json['output'] = {
    'aspect_mode': 'auto',
    'width': 1280,
    'height': 720,
    'background': '#E8E8E8',
  };
  json['cameras'][0]['position'] = [0, 2.2, 5];
  json['cameras'][0]['focal_length_mm'] = 24;
  json['cameras'][0]['camera_target'] = {
    'type': 'point',
    'position': [0, 2.5, -12],
  };
});

Future<Uint8List> _capture(
  DirectorRenderer renderer,
  DirectorDocument document,
  Directory root,
  String name, {
  int frame = 0,
}) async {
  final png = await renderer.capture(document, frame, document.defaultCameraId);
  await File('${root.path}/$name.png').writeAsBytes(png);
  final codec = await ui.instantiateImageCodec(png);
  final image = (await codec.getNextFrame()).image;
  try {
    expect((image.width, image.height), (1280, 720));
    return (await image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!.buffer.asUint8List();
  } finally {
    image.dispose();
    codec.dispose();
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => binding.platformDispatcher.semanticsEnabledTestValue = false);
  tearDown(binding.platformDispatcher.clearSemanticsEnabledTestValue);
  testWidgets(
    'world time and rain reach exported frames',
    (tester) async {
      await tester.runAsync(() async {
        const requested = String.fromEnvironment('DIRECTOR_ACCEPTANCE_DIR');
        final root = requested.isEmpty
            ? await Directory.systemTemp.createTemp('reveric_world_')
            : await Directory(requested).create(recursive: true);
        debugPrint('DIRECTOR_WORLD_ARTIFACTS=${root.path}');
        final renderer = DirectorRenderer();
        try {
          const street = 'ancient_street';
          final day = _scene(street);
          final daylight = await _capture(renderer, day, root, 'street');
          final walking = await _capture(
            renderer,
            day,
            root,
            'walking',
            frame: 24,
          );
          expect(listEquals(daylight, walking), isFalse);
          final night = await _capture(
            renderer,
            _scene(street, hour: 0),
            root,
            'night',
          );
          int green(Uint8List pixels) {
            var sum = 0;
            for (var i = 1; i < pixels.length; i += 4) {
              sum += pixels[i];
            }
            return sum;
          }

          expect(green(daylight), greaterThan(green(night) * 1.2));
          // 镜头顶部正中朝向天空，不让地面光照差异掩盖天空未切换。
          const sky = (12 * 1280 + 640) * 4 + 1;
          expect(daylight[sky], greaterThan(night[sky] + 35));
          final storm = _scene(
            street,
            weather: 'rain',
          ).mutate((j) => j['world']['crowd'] = false);
          final rain = await _capture(renderer, storm, root, 'rain');
          final next = await _capture(
            renderer,
            storm,
            root,
            'rain-1',
            frame: 1,
          );
          expect(listEquals(rain, next), isFalse);
          expect(
            listEquals(
              rain,
              await _capture(renderer, storm, root, 'rain-repeat'),
            ),
            isTrue,
          );
          final views = <Uint8List>[];
          for (final template in worldTemplates) {
            final wide = _scene(template).mutate((json) {
              final camera = json['cameras'][0];
              camera['position'] = [24, 33, 42];
              camera['camera_target']['position'] = [0, 0, -8];
              camera['focal_length_mm'] = 32;
            });
            final pixels = await _capture(renderer, wide, root, template);
            expect(
              views.any((previous) => listEquals(previous, pixels)),
              isFalse,
            );
            views.add(pixels);
            final close = await _capture(
              renderer,
              _scene(template),
              root,
              '$template-near',
            );
            expect(listEquals(close, pixels), isFalse);
          }
          final builder = SceneBuilder(day);
          try {
            builder.apply(day, 0, day.defaultCameraId);
            expect(builder.scene.directionalLight!.castsShadow, isTrue);
            expect(builder.scene.fog.enabled, isTrue);
            expect(builder.scene.skybox, isNotNull);
          } finally {
            builder.dispose();
          }
        } finally {
          renderer.dispose();
        }
      });
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
