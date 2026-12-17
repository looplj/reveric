// 职责: 用真实 GPU 逐套渲染保存重开的导演台场景，检查取景和素材加载。
// 关联文件:
//   lib/shared/services/director/locations.dart
//   lib/shared/services/director/renderer.dart
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/services/director/locations.dart';
import 'package:reveric/shared/services/director/renderer.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => binding.platformDispatcher.semanticsEnabledTestValue = false);
  tearDown(binding.platformDispatcher.clearSemanticsEnabledTestValue);
  testWidgets(
    'all editable locations render after reopening',
    (tester) async {
      await tester.runAsync(() async {
        const output = String.fromEnvironment('DIRECTOR_ACCEPTANCE_DIR');
        if (output.isNotEmpty) {
          await Directory(output).create(recursive: true);
        }
        final renderer = DirectorRenderer();
        try {
          for (final id in locationPresets) {
            final draft = DirectorDocument.blank(id).mutate((j) {
              loadLocation(j, id);
              j['output']['width'] = 960;
              j['output']['height'] = 540;
              final camera = j['cameras'][0];
              // 样片取景只用于预览图，用户的工作机位独立于模板。
              final (eye, target, lens) = switch (id) {
                'canal_town' => ([12, 13, 21], [2, 1, -6], 29),
                'temple' => ([-12, 16, 22], [0, 2, -19], 31),
                'night_market' => ([2, 4, 9], [0, 2, -9], 27),
                'courtyard' ||
                'academy' ||
                'training_yard' ||
                'village_feast' => ([3, 5, 8], [0, .6, -2], 24),
                'last_bus' => ([4, 2.4, 5], [-1, 1.4, -1], 23),
                'factory_gate' => ([-2, 5, 10], [-2, 2, -4], 24),
                'sky_altar' => ([2, 4, 9], [0, 4, -9], 21),
                'bamboo_duel' => ([-1, 2.5, 7], [1, 1.6, -12], 27),
                'dock_ambush' => ([1, 5, 6], [0, 1, -5], 23),
                'army_camp' => ([3, 6, 10], [0, 1, -6], 24),
                'modern_street' ||
                'ancient_street' => ([0, 2.6, 6], [0, 2, -10], 25),
                'subway' ||
                'garage' ||
                'hotel_corridor' ||
                'hospital_corridor' => ([0, 2, 4], [0, 1, -4], 25),
                'inn_hall' ||
                'throne_hall' ||
                'tomb' ||
                'wedding_hall' => ([0, 2.4, 6], [0, 1.7, -3], 25),
                _ => ([.55, 2.6, 5], [0, .75, -1], 25),
              };
              camera['position'] = eye;
              camera['camera_target']['position'] = target;
              camera['focal_length_mm'] = lens;
            });
            final doc = DirectorDocument.parse(draft.encode());
            final png = await renderer.capture(doc, 0, doc.defaultCameraId);
            if (output.isNotEmpty) {
              await File('$output/$id.png').writeAsBytes(png);
            }
            final codec = await ui.instantiateImageCodec(png);
            final frame = (await codec.getNextFrame()).image;
            try {
              final pixels = (await frame.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              ))!;
              final colors = <int>{};
              for (var i = 0; i < pixels.lengthInBytes; i += 4 * 53) {
                colors.add(pixels.getUint32(i));
              }
              expect(colors.length, greaterThan(20), reason: id);
            } finally {
              frame.dispose();
              codec.dispose();
            }
          }
        } finally {
          renderer.dispose();
        }
      });
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
