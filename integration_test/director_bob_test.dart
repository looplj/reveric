// 职责: 在真实桌面 GPU 上验证 Bob 静帧、动画与切镜经过资产登记和画布关联。
// 关联文件:
//   lib/shared/services/director/bob_renderer.dart
//   lib/shared/services/production/staging_export_orchestrator.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/services/ai/media/production.dart';
import 'package:reveric/shared/services/ai/tool_operations.dart';
import 'package:reveric/shared/services/ai/tools.dart';
import 'package:reveric/shared/services/director/background_image.dart';
import 'package:reveric/shared/services/director/bob_renderer.dart';
import 'package:reveric/shared/services/director/bob_runner.dart';
import 'package:reveric/shared/services/director/commands.dart';
import 'package:reveric/shared/services/director/export_task.dart';
import 'package:reveric/shared/services/director/renderer.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/staging_export_orchestrator.dart';
import 'package:reveric/shared/services/screenplay/staging_edit.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/services/working_overlay.dart';

import '../test/fixtures/director/animated.dart';
import '../test/helpers/novel_write_fixture.dart';

class _Host extends Fake implements ProductionToolHost {
  _Host(this.canvas);
  @override
  final ProductionCanvasService canvas;
  @override
  late final director = LocalDirectorOutputs(canvas);
}

// 不传导演台 ID，直接输出独立脚本，并用成品 ID 验证合成脚本能解析两种素材。
Future<void> _checkSceneAssets(
  AiToolManager tools,
  ToolOperationManager ops,
  ToolExecutionContext context,
  ProductionCanvasService canvas,
) async {
  const source = '''
ball = sphere(0.3) | move(-0.5 + t,0,0.4) | mat("plastic",color="#ee3322")
camera((0,-3,0.4),(0,0,0.4), fov=40)
render(ground=false)
''';
  Future<String> render(int frames) async {
    final started = await tools.executeTool(
      name: 'Run',
      callId: 'scene-$frames',
      context: context,
      input: {
        'command': 'stagings',
        'subcommand': 'scene-render',
        'options': {
          'name': '移动的球',
          'source': source,
          'width': 320,
          'height': 180,
          'frames': frames,
          'fps': 12,
          'transparent': frames == 1,
          'fast': true,
        },
      },
    );
    expect(started['run_id'], isA<String>(), reason: jsonEncode(started));
    final finished = await ops.wait(
      started['run_id'] as String,
      context,
      timeoutMs: 60000,
    );
    expect(finished['status'], 'completed', reason: jsonEncode(finished));
    final result = finished['result'];
    expect(result['frame_count'], frames);
    expect(result['engine_version'], BobRunner.version);
    final output = result['output'];
    final node = await canvas.requireNode(output['node_id']);
    final id = output['asset_id'] as String;
    expect(node.mediaAssetId, id);
    final asset = await canvas.requireAsset(id);
    final path = canvas.library.resolve(asset);
    if (frames == 1) {
      expect(asset.type, 'image');
      final codec = await ui.instantiateImageCodec(
        await File(path).readAsBytes(),
      );
      final image = (await codec.getNextFrame()).image;
      try {
        final pixels = (await image.toByteData())!;
        expect(pixels.getUint8(3), 0);
        expect(pixels.getUint8((90 * 320 + 120) * 4 + 3), 255);
      } finally {
        image.dispose();
        codec.dispose();
      }
    } else {
      expect(asset.type, 'video');
      final info = await canvas.library.media.probe(path);
      expect(info.frameRate, 12);
      expect(info.frameCount, frames);
      expect(info.duration.inMilliseconds, 1000);
    }
    return id;
  }

  final still = await render(1);
  final clip = await render(12);
  final check = await tools.executeTool(
    name: 'Run',
    callId: 'scene-compose',
    context: context,
    input: {
      'command': 'compose',
      'subcommand': 'validate',
      'options': {
        'source':
            '''
compose({config:{width:320,height:180,fps:12,durationFrames:12,
  sources:{still:{asset_id:"$still"}, clip:{asset_id:"$clip"}}},
  renderFrame(c){
    if(c.source("still").width !== 320 || c.source("clip").height !== 180){
      throw Error("Invalid Bob source dimensions");
    }
    c.drawVideo("clip", c.t);
    c.drawImage("still");
  }
});
''',
      },
    },
  );
  expect(check['ok'], true, reason: jsonEncode(check));
}

// 走真实的 Run、后台任务、导演台服务和画布。图像生成等无关服务不参与。
Future<void> _checkRun(
  ProductionCanvasService canvas,
  AppDatabase app,
  String nodeId,
) async {
  final content = NovelContentService(canvas.db);
  final stages = <String, List<String>>{};
  final ops = ToolOperationManager(
    ownerSessionId: 'session',
    registry: ToolOperationRegistry(),
    gate: () => throw StateError('Unexpected approval'),
    onChanged: (_) {},
    onRecord: (record) {
      if (record.kind.startsWith('stagings.')) {
        final stage = record.terminal
            ? record.status.name
            : record.progress?['stage'];
        if (stage is String) {
          (stages[record.runId] ??= []).add(stage);
        }
      }
    },
  );
  final host = _Host(canvas);
  final tools = AiToolManager(
    content,
    workingOverlayService: WorkingOverlayService(
      canvas.db,
      content,
      novelWriteService: buildNovelWriteService(app),
      readNovel: app.novelDao.get,
    ),
    operationHost: ToolOperationHost(ops, production: () async => host),
    workId: canvas.novelId,
    sessionId: 'session',
    contentKind: contentKindCanvas,
  )..registerAllTools();
  try {
    final context = ToolExecutionContext(
      sessionId: 'session',
      sourceTurnId: 'turn',
    );
    await _checkSceneAssets(tools, ops, context, canvas);
    // 24 帧整段，红色道具在前半段向中心移动，第 12 帧切换到反打机位。
    final original = await canvas.requireNode(nodeId);
    final scenes = StagingEditService(canvas.db);
    final id = original.stagingId!;
    final snapshot = await scenes.freeze(id);
    final history = CommandHistory(snapshot.document);
    try {
      history.addObject('prop.cube.v1', 'Moving cube');
      final reverse = DirectorDocument.newCamera(
        'Reverse',
        [0, 1.6, -5],
        [0, 1, 0],
        35,
      );
      history.execute((j) {
        j['output'] = {
          'width': 640,
          'height': 360,
          'aspect_mode': 'auto',
          'background': '#829DB4',
        };
        j['duration_frames'] = 24;
        j['objects'][0]['color'] = '#DD2222';
        j['cameras'].add(reverse);
      });
      final object = history.document.objects.first['id'];
      history.autoKey = true;
      history.editProperty(object, 'position', [-1.7, 0, 0], 0);
      history.editProperty(object, 'position', [-.75, 0, 0], 11);
      history.setCut(12, reverse['id']);
      await scenes.save(
        id,
        turnId: 'test-video',
        document: history.document.toJson(),
      );
    } finally {
      history.dispose();
    }
    final started = await tools.executeTool(
      name: 'Run',
      callId: 'bob-still',
      context: context,
      input: {
        'command': 'stagings',
        'subcommand': 'render',
        'options': {'node_id': nodeId, 'fast': true, 'transparent': true},
      },
    );
    expect(started['run_id'], isA<String>(), reason: jsonEncode(started));
    final finished = await ops.wait(
      started['run_id'] as String,
      context,
      timeoutMs: 60000,
    );
    expect(finished['status'], 'completed', reason: jsonEncode(finished));
    final result = finished['result'];
    expect(result['engine'], 'bob');
    expect(result['fast'], isTrue);
    expect(result['transparent'], isTrue);
    expect(result['frame'], 0);
    expect(result['resolution'], '1080p');
    expect(result['source_node_id'], nodeId);
    final output = result['output'];
    final node = await canvas.requireNode(output['node_id']);
    expect(node.mediaAssetId, output['asset_id']);
    final asset = await canvas.requireAsset(output['asset_id']);
    expect(asset.type, 'image');
    final codec = await ui.instantiateImageCodec(
      await File(canvas.library.resolve(asset)).readAsBytes(),
    );
    final still = (await codec.getNextFrame()).image;
    try {
      final pixels = (await still.toByteData())!;
      expect(pixels.getUint8(3), 0);
      expect(pixels.getUint8(pixels.lengthInBytes - 1), 0);
      var opaque = 0;
      for (var i = 3; i < pixels.lengthInBytes; i += 4 * 100) {
        if (pixels.getUint8(i) == 255) {
          opaque++;
        }
      }
      expect(opaque, greaterThan(50));
    } finally {
      still.dispose();
      codec.dispose();
    }

    const uhd = bool.fromEnvironment('DIRECTOR_BOB_4K_VIDEO');
    final video = await tools.executeTool(
      name: 'Run',
      callId: 'bob-video',
      context: context,
      input: {
        'command': 'stagings',
        'subcommand': 'render',
        'options': {
          'node_id': nodeId,
          'kind': 'video',
          'samples': 2,
          if (uhd) 'resolution': '2160p',
        },
      },
    );
    expect(video['run_id'], isA<String>(), reason: jsonEncode(video));
    Map<String, dynamic> movie;
    do {
      movie = await ops.wait(
        video['run_id'] as String,
        context,
        timeoutMs: 60000,
      );
    } while (movie['timed_out'] == true);
    expect(movie['status'], 'completed', reason: jsonEncode(movie));
    // 两条渲染路径各输出一张图片和一段视频，完成通知都必须在画布登记之后。
    expect(stages, hasLength(4));
    for (final sequence in stages.values) {
      expect(
        sequence,
        containsAllInOrder([
          'rendering',
          'packaging',
          'add_to_canvas',
          'completed',
        ]),
      );
      expect(sequence.indexOf('completed'), sequence.length - 1);
    }
    final details = movie['result'];
    expect(details['kind'], 'video');
    expect(details['fast'], isFalse);
    expect(details['transparent'], isFalse);
    expect(details['resolution'], uhd ? '2160p' : '1080p');
    expect(details['camera_mode'], 'sequence');
    expect(details['frame_count'], 24);
    expect(details['fps'], 24);
    final media = await canvas.videoSource(details['output']['node_id']);
    expect(media.id, details['output']['asset_id']);
    final path = canvas.library.resolve(media);
    final info = await canvas.library.media.probe(path);
    expect((
      info.width,
      info.height,
      info.frameCount,
      info.frameRate,
    ), uhd ? (3840, 2160, 24, 24) : (1920, 1080, 24, 24));
    expect(info.videoCodec, 'h264');
    expect(info.duration.inMilliseconds, 1000);
    const requested = String.fromEnvironment('DIRECTOR_ACCEPTANCE_DIR');
    if (requested.isNotEmpty) {
      final name = uhd ? 'bob-video-4k.mp4' : 'bob-video.mp4';
      await File(path).copy('$requested/$name');
    }
    // 解码成片核对运动和切镜，不能只凭导出记录判断。
    Future<double> center(int milliseconds) async {
      final frame = await canvas.library.media.extractFrame(
        path,
        at: Duration(milliseconds: milliseconds),
      );
      try {
        final codec = await ui.instantiateImageCodec(
          await frame.file.readAsBytes(),
        );
        final image = (await codec.getNextFrame()).image;
        try {
          final pixels = (await image.toByteData())!;
          var sum = 0, count = 0;
          for (var y = 0; y < image.height; y += 8) {
            for (var x = 0; x < image.width; x += 8) {
              final index = (y * image.width + x) * 4;
              if (pixels.getUint8(index) > pixels.getUint8(index + 1) + 60) {
                sum += x;
                count++;
              }
            }
          }
          expect(count, greaterThan(50));
          return sum / count / image.width;
        } finally {
          image.dispose();
          codec.dispose();
        }
      } finally {
        await frame.dispose();
      }
    }

    final first = await center(0);
    final before = await center(450);
    expect(before, greaterThan(first + .05));
    expect(before, lessThan(.5));
    expect(await center(500), greaterThan(.5));
  } finally {
    tools.dispose();
    ops.dispose();
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => binding.platformDispatcher.semanticsEnabledTestValue = false);
  tearDown(binding.platformDispatcher.clearSemanticsEnabledTestValue);
  if (!const BobRunner().supported) {
    return;
  }
  test('cancelling at Bob packaging prevents scene publication', () async {
    final root = await Directory.systemTemp.createTemp('bob_cancel_');
    addTearDown(() => root.delete(recursive: true));
    final task = ExportTaskOrchestrator();
    addTearDown(task.dispose);
    final states = <OutputState>[];
    task.addListener(() {
      states.add(task.state);
      if (task.state == OutputState.packaging) {
        task.cancel();
      }
    });
    await expectLater(
      task.runScene<void>(
        root: root,
        source: 'ball = sphere(0.3)',
        settings: (
          width: 160,
          height: 90,
          fps: 24,
          frames: 2,
          samples: 1,
          fast: true,
          transparent: false,
        ),
        onRendered: (_, _) async => fail('cancelled scene must not publish'),
      ),
      throwsA(isA<BobException>().having((e) => e.code, 'code', 'cancelled')),
    );
    expect(states, [
      OutputState.preparing,
      OutputState.rendering,
      OutputState.packaging,
      OutputState.cancelling,
      OutputState.cancelled,
    ]);
  });

  testWidgets('Bob registers stills and a complete cut sequence via Run', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final root = await Directory.systemTemp.createTemp('bob_canvas_');
      final task = ExportTaskOrchestrator();
      final history = CommandHistory(animatedDirectorDocument());
      final preview = DirectorRenderer();
      try {
        await ScreenplayService(db).createCanvasStructure();
        await app.novelDao.create(
          id: 'work',
          title: 'Canvas',
          description: '',
          contentKind: contentKindCanvas,
          contentDatabasePath: db.filePath,
        );
        final library = MediaLibraryService(
          app,
          MediaService(FfmpegRunner()),
          root,
        );
        final canvas = ProductionCanvasService(
          StoryboardService(db, contentKind: contentKindCanvas),
          library,
          'work',
        );
        final board = await canvas.ensureCanvas('');
        final node = await canvas.addDirector(board.id, 'Director');
        final outputs = LocalDirectorOutputs(canvas);
        final source = directorSource(localWorkRef('work'), node);
        final snapshot = await outputs.freeze(source);
        history.addObject('prop.cube.v1', 'Red');
        final document = history.document.mutate((j) {
          j['output'] = {
            'width': 640,
            'height': 360,
            'aspect_mode': 'auto',
            'background': '#829DB4',
          };
          j['objects'][1]['position'] = [-1, 0, 0];
          j['objects'][1]['color'] = '#DD3333';
          j['lighting']['lights'] = [
            {
              'kind': 'spot',
              'color': '#FFEEDD',
              'intensity': 8,
              'range': 10,
              'position': [0, 1, 3],
              'direction': [0, 0, -1],
              'angle': 30,
            },
          ];
        });
        const at = 24;
        final camera = document.cameraAt(at);
        final result = await outputs.render(
          source,
          (document: document, version: snapshot.version),
          task,
          frame: at,
          bob: (
            resolution: '1080p',
            samples: 2,
            fast: false,
            transparent: false,
          ),
        );
        expect(task.state, OutputState.completed);
        final manifest = jsonDecode(
          await File('${task.result!.path}/manifest.json').readAsString(),
        );
        expect(manifest['engine'], 'bob');
        expect(manifest['fast'], isFalse);
        expect(manifest['transparent'], isFalse);
        expect(manifest['frames'][0]['cameraId'], camera);
        expect(manifest['startFrame'], at);
        expect(document.width, 640);
        final output = await outputs.addOutput(result);
        expect(output.type, 'media');
        expect(output.mediaAssetId, result.asset.id);
        expect(result.asset.type, 'image');
        expect((await canvas.stagingOutputs(node.id)).single.id, output.id);
        final asset = (await app.assetDao.getAsset(result.asset.id))!;
        final bytes = await File(library.resolve(asset)).readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes);
        final image = (await codec.getNextFrame()).image;
        try {
          expect((image.width, image.height), (1920, 1080));
          final pixels = (await image.toByteData())!;
          expect(pixels.getUint8(3), 255);
          // 原始红色道具应保持饱和，重复转换 sRGB 会让绿色通道过亮。
          final cube = (920 * 1920 + 300) * 4;
          expect(
            pixels.getUint8(cube),
            greaterThan(pixels.getUint8(cube + 1) * 1.6),
          );
          expect(
            pixels.getUint32(0),
            isNot(pixels.getUint32((540 * 1920 + 960) * 4)),
          );
        } finally {
          image.dispose();
          codec.dispose();
        }
        const requested = String.fromEnvironment('DIRECTOR_ACCEPTANCE_DIR');
        if (requested.isNotEmpty) {
          await Directory(requested).create(recursive: true);
          await File('$requested/bob.png').writeAsBytes(bytes);
          await File(
            '$requested/viewport.png',
          ).writeAsBytes(await preview.capture(document, at, camera));
        }
        final store = BackgroundImageOrchestrator(support: root);
        final digest = await store.importImage(
          pick: () async => XFile.fromData(bytes, path: 'sample.png'),
        );
        expect(digest, isNotNull);
        final textured = document.mutate((j) {
          j['world'] = newStudioWorld()
            ..addAll({
              'background': 'gradient',
              'ground': 'solid',
              'fog': 'auto',
            });
          j['objects'][1]['material'] = {
            'base_color_map': digest,
            'metallic': .2,
            'roughness': .3,
          };
        });
        final renderer = BobRenderer((
          resolution: '2160p',
          samples: 1,
          fast: false,
          transparent: false,
        ), backgrounds: store);
        try {
          final png = await renderer.capture(
            textured,
            60,
            textured.cameraAt(60),
          );
          final large = await ui.instantiateImageCodec(png);
          final frame = (await large.getNextFrame()).image;
          try {
            expect((frame.width, frame.height), (3840, 2160));
          } finally {
            frame.dispose();
            large.dispose();
          }
          if (requested.isNotEmpty) {
            await File('$requested/bob-4k.png').writeAsBytes(png);
          }
        } finally {
          renderer.dispose();
        }
        // 即使原场景有天空，也必须交付透明底，并保留可见的实体。
        final isolated = BobRenderer((
          resolution: '1080p',
          samples: 1,
          fast: false,
          transparent: true,
        ), backgrounds: store);
        try {
          final png = await isolated.capture(
            textured,
            60,
            textured.cameraAt(60),
          );
          final codec = await ui.instantiateImageCodec(png);
          final frame = (await codec.getNextFrame()).image;
          try {
            final pixels = (await frame.toByteData())!;
            expect(pixels.getUint8(3), 0);
            expect(pixels.getUint8(pixels.lengthInBytes - 1), 255);
          } finally {
            frame.dispose();
            codec.dispose();
          }
        } finally {
          isolated.dispose();
        }
        await _checkRun(canvas, app, node.id);
      } finally {
        task.dispose();
        history.dispose();
        preview.dispose();
        await db.close();
        await app.close();
        await root.delete(recursive: true);
      }
    });
  });
}
