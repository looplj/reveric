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
import 'package:reveric/shared/services/director/locations.dart';
import 'package:reveric/shared/services/director/renderer.dart';
import 'package:reveric/shared/services/director/export_task.dart';
import 'package:reveric/shared/services/director/storage.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/director/batch_commands.dart';
import 'package:reveric/shared/services/director/commands.dart';
import 'package:reveric/shared/services/director/scene_builder.dart';

DirectorDocument _scene(
  String template, {
  String weather = 'clear',
  double hour = 15,
}) => DirectorDocument.blank(template).mutate((json) {
  json['world'] = buildLocation(template)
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
  String? cameraId,
}) async {
  final png = await renderer.capture(
    document,
    frame,
    cameraId ?? document.defaultCameraId,
  );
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

Future<DirectorDocument> _save(
  DirectorDocument doc,
  Directory root,
  String name,
) async {
  final file = await File(
    '${root.path}/$name.director.json',
  ).writeAsString(doc.encode());
  final reopened = DirectorDocument.parse(await file.readAsString());
  expect(reopened.toJson(), doc.toJson());
  expect(reopened.world!.containsKey('template'), isFalse);
  return reopened;
}

Future<void> _exportDock(Directory root) async {
  final doc = await _save(_dock(), root, 'dock');
  final output = await Directory('${root.path}/output').create(recursive: true);
  final temporary = await Directory(
    '${root.path}/temporary',
  ).create(recursive: true);
  final task = ExportTaskOrchestrator();
  try {
    await task.run(
      workspace: DirectorStorage(output, temporary),
      document: doc,
      renderer: DirectorRenderer(),
      cameraMode: 'sequence',
    );
    expect(
      task.state,
      OutputState.completed,
      reason: '${task.errorCode}: ${task.diagnostic}',
    );
    final encoded = await MediaService(FfmpegRunner())
        .encodeVideo(
          inputPath: '${task.result!.path}/frame_%06d.png',
          imageSequence: true,
          width: doc.width,
          height: doc.height,
          fps: doc.fps,
        )
        .result;
    try {
      expect(encoded.info.frameCount, doc.durationFrames);
      await encoded.file.copy('${root.path}/dock.mp4');
    } finally {
      await encoded.dispose();
    }
  } finally {
    task.dispose();
  }
}

// 第四个场景只使用通用布景命令。它不在预设注册表里。
DirectorDocument _dock() {
  final h = CommandHistory(DirectorDocument.blank('River bend'));
  try {
    Json add(
      String kind,
      List<List<double>> points, {
      double? width,
      double? yaw,
      double? scale,
      String? group,
      String? color,
      int? count,
    }) => {
      'op': 'add_world_item',
      'data': {
        'kind': kind,
        'points': points,
        'width': ?width,
        'yaw': ?yaw,
        'scale': ?scale,
        'group': ?group,
        'color': ?color,
        'count': ?count,
      },
    };
    final results = applyDirectorCommands(h, [
      {
        'op': 'set_world',
        'world': {
          'hour': 16,
          'terrain': {'size': 175, 'relief': 1.4},
        },
      },
      add(
        'water',
        [
          [-21, -40],
          [1, -24],
          [10, -15],
          [10, 10],
          [22, 19],
          [20, 42],
        ],
        width: 8.6,
        color: '#298EAC',
      ),
      add('bridge', [
        [10, -3],
      ], scale: 1.15),
      add(
        'road',
        [
          [-34, 10],
          [-15, 8],
          [-6, -3],
          [4.4, -3],
        ],
        width: 4.3,
        color: '#BDAD8D',
      ),
      add(
        'road',
        [
          [15.6, -3],
          [23, -3],
          [31, -14],
          [46, -14],
        ],
        width: 4.3,
        color: '#BDAD8D',
      ),
      add('paving', [
        [3, -12],
        [3, 9],
      ], width: 4.7),
      add(
        'paving',
        [
          [2, 5],
          [8, 5],
        ],
        width: 2.3,
        color: '#A9703B',
      ),
      add(
        'paving',
        [
          [2, 8],
          [8, 8],
        ],
        width: 2.3,
        color: '#A9703B',
      ),
      add('route', [
        [-28, 9],
        [-15, 8],
        [-6, -3],
        [4, -3],
      ], count: 12),
      add('route', [
        [3, -11],
        [3, 9],
      ], count: 7),
      add('route', [
        [16, -3],
        [23, -3],
        [31, -14],
      ], count: 8),
      add(
        'house',
        [
          [-6, -11],
        ],
        group: 'docks',
        yaw: 24,
      ),
      add(
        'stall',
        [
          [-2, 2],
        ],
        group: 'docks',
        yaw: 65,
      ),
      add(
        'stall',
        [
          [-2, 7],
        ],
        group: 'docks',
        yaw: 85,
      ),
      add(
        'shop',
        [
          [-14, -6],
        ],
        yaw: 31,
        scale: 1.2,
      ),
      add(
        'block',
        [
          [20, -12],
        ],
        yaw: -12,
        scale: 1.2,
        color: '#BF8F77',
        group: 'warehouses',
      ),
      add(
        'block',
        [
          [27, -20],
        ],
        yaw: -19,
        scale: .87,
        color: '#E8C996',
        group: 'warehouses',
      ),
      add(
        'block',
        [
          [36, -22],
        ],
        yaw: 8,
        scale: 1.3,
        color: '#B9C5C1',
        group: 'warehouses',
      ),
      add('shop', [
        [20, 5],
      ], yaw: -95),
      add('house', [
        [26, 9],
      ], yaw: -147),
      add('hill', [
        [-26, -19],
      ], scale: 2.7),
      add('hill', [
        [41, 5],
      ], scale: 2.1),
      {
        'op': 'layout_row',
        'kind': 'lantern',
        'group': 'lights',
        'points': [
          [-27, 9],
          [-15, 8],
          [-6, -3],
          [3, -3],
        ],
        'spacing': 5,
        'offset': -2.6,
      },
      {
        'op': 'layout_row',
        'kind': 'tree',
        'points': [
          [-33, 1],
          [-22, -1],
          [-10, -18],
          [1, -16],
        ],
        'spacing': 2.8,
      },
      {
        'op': 'layout_row',
        'kind': 'cherry',
        'points': [
          [-27, 15],
          [-13, 15],
          [0, 14],
        ],
        'spacing': 5.6,
      },
      {
        'op': 'layout_row',
        'kind': 'tree',
        'points': [
          [14, -23],
          [26, -29],
          [44, -31],
        ],
        'spacing': 3.2,
      },
      {
        'op': 'layout_row',
        'kind': 'cherry',
        'points': [
          [27, 1],
          [34, -8],
          [46, -7],
        ],
        'spacing': 5,
      },
    ]);
    final before = h.document;
    final warehouse = (before.world!['items'] as List)
        .where((item) => item['group'] == 'warehouses')
        .elementAt(1)['id'];
    expect(results.map((result) => result['id']), contains(warehouse));
    applyDirectorCommands(h, [
      {
        'op': 'edit_world_item',
        'id': warehouse,
        'data': {'color': '#E0B47F', 'yaw': -24},
      },
      {
        'op': 'move_world_group',
        'group': 'warehouses',
        'offset': [-1.1, 1],
      },
    ]);
    final after = h.document;
    h.undo();
    h.undo();
    expect(h.document.businessContent, before.businessContent);
    h.redo();
    h.redo();
    expect(h.document.businessContent, after.businessContent);
    final items = (h.document.world!['items'] as List).cast<Json>();
    expect(items.singleWhere((i) => i['id'] == warehouse)['points'], [
      [25.9, -19],
    ]);
    h.addObject('actor.female.v1', 'Courier');
    final actor = h.document.objects.single['id'];
    final camera = h.document.defaultCameraId;
    applyDirectorCommands(h, [
      {
        'op': 'set_output',
        'output': {
          'width': 1280,
          'height': 720,
          'aspect_mode': 'auto',
          'background': '#E8E8E8',
        },
      },
      {
        'op': 'set_base',
        'target_id': actor,
        'property': 'position',
        'value': [4, 0, -3],
      },
      {
        'op': 'set_base',
        'target_id': actor,
        'property': 'color',
        'value': '#CF4038',
      },
      {
        'op': 'perform_actor',
        'target_id': actor,
        'action': 'run',
        'start_frame': 0,
        'end_frame': 120,
        'destination': [16, 0, -3],
      },
      {
        'op': 'set_base',
        'target_id': camera,
        'property': 'camera_target',
        'value': {
          'type': 'point',
          'position': [10, 1, -3],
        },
      },
      {
        'op': 'set_base',
        'target_id': camera,
        'property': 'focal_length_mm',
        'value': 26,
      },
      {
        'op': 'set_key',
        'target_id': camera,
        'property': 'position',
        'frame': 0,
        'value': [26, 30, 38],
        'easing': 'smoothstep',
      },
      {
        'op': 'set_key',
        'target_id': camera,
        'property': 'position',
        'frame': 120,
        'value': [12, 6, 12],
      },
    ]);
    final doc = DirectorDocument.parse(h.document.encode());
    expect(doc.world!.containsKey('template'), isFalse);
    expect(doc.world, after.world);
    expect(doc.samplingPaths.single.sample(60, 0).position[1], greaterThan(0));
    return doc;
  } finally {
    h.dispose();
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => binding.platformDispatcher.semanticsEnabledTestValue = false);
  tearDown(binding.platformDispatcher.clearSemanticsEnabledTestValue);
  const requested = String.fromEnvironment('DIRECTOR_ACCEPTANCE_DIR');
  if (requested.isNotEmpty) {
    testWidgets(
      'export the reopened custom dock with the full camera sequence',
      (tester) async {
        await tester.runAsync(() async {
          await _exportDock(await Directory(requested).create(recursive: true));
        });
      },
      semanticsEnabled: false,
      timeout: const Timeout(Duration(minutes: 5)),
    );
  }
  testWidgets(
    'world time and rain reach exported frames',
    (tester) async {
      await tester.runAsync(() async {
        final root = requested.isEmpty
            ? await Directory.systemTemp.createTemp('reveric_world_')
            : await Directory(requested).create(recursive: true);
        debugPrint('DIRECTOR_WORLD_ARTIFACTS=${root.path}');
        final renderer = DirectorRenderer();
        try {
          final dock = _dock();
          final first = await _capture(renderer, dock, root, 'dock');
          final last = await _capture(
            renderer,
            dock,
            root,
            'dock-close',
            frame: dock.durationFrames - 1,
          );
          expect(listEquals(first, last), isFalse);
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
          for (final template in landscapePresets) {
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
          final history = CommandHistory(day);
          try {
            applyDirectorCommands(history, [
              {
                'op': 'stage_script',
                'cast': [
                  {'name': 'A', 'geometry_key': 'actor.male.v1'},
                  {'name': 'B', 'geometry_key': 'actor.female.v1'},
                ],
                'beats': [
                  {'actor': 'A', 'line': 'Are you leaving?', 'seconds': 4},
                  {'actor': 'B', 'line': 'Yes.'},
                  {
                    'actor': 'B',
                    'action': 'walk',
                    'destination': [.95, 0, 6],
                  },
                ],
              },
            ]);
            final doc = history.document;
            expect(doc.cuts, hasLength(5));
            final frames = [
              for (final c in doc.cuts) c['frame'] as int,
              doc.durationFrames - 1,
            ];
            Uint8List? previous;
            for (final frame in frames) {
              final shot = await _capture(
                renderer,
                doc,
                root,
                'dialogue-$frame',
                frame: frame,
                cameraId: doc.cameraAt(frame),
              );
              expect(listEquals(previous, shot), isFalse);
              previous = shot;
            }
            if (requested.isNotEmpty) {
              await _save(doc, root, 'dialogue');
            }
          } finally {
            history.dispose();
          }
          final empty = DirectorDocument.blank('Studio').mutate((j) {
            j['world'] = newStudioWorld()
              ..['ground'] = 'none'
              ..['hour'] = 0;
          });
          final studio = SceneBuilder(empty);
          try {
            studio.apply(empty, 0, empty.defaultCameraId);
            expect(studio.scene.skybox, isNull);
            expect(studio.scene.fog.enabled, isFalse);
            expect(
              studio.scene.environmentIntensity,
              empty.lighting['ambient_intensity'],
            );
            expect(
              studio.scene.directionalLight!.intensity,
              empty.lighting['key_intensity'],
            );
            expect(
              studio.scene.root.children.where(
                (n) =>
                    n.name == 'ground' ||
                    n.name == 'set-near' ||
                    n.name == 'set-far',
              ),
              isEmpty,
            );
          } finally {
            studio.dispose();
          }
          final custom = empty.mutate((j) {
            j['world'].addAll({
              'ground': 'solid',
              'background': 'gradient',
              'fog': 'custom',
              'fog_density': .125,
              'weather': 'rain',
            });
          });
          final stage = SceneBuilder(custom);
          try {
            stage.apply(custom, 0, custom.defaultCameraId);
            expect(stage.scene.skybox, isNotNull);
            expect(stage.scene.fog.enabled, isTrue);
            expect(stage.scene.fog.density, .125);
            expect(
              stage.scene.root.children.where((n) => n.name == 'ground'),
              hasLength(1),
            );
            expect(
              stage.scene.environmentIntensity,
              empty.lighting['ambient_intensity'],
            );
            expect(
              stage.scene.directionalLight!.intensity,
              empty.lighting['key_intensity'],
            );
          } finally {
            stage.dispose();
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
