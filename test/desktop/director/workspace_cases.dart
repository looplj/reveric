// 职责: 验证导演台即时保存、关闭等待、静帧与视频导出、失败重试和窄屏编辑区存活。
// 关联文件:
//   lib/shared/widgets/director/workspace.dart
//   lib/shared/widgets/screenplay/director_export.dart
//   test/desktop/director/harness.dart
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/models/director/properties.dart';
import 'dart:async';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/director/sampling.dart';
import 'package:reveric/shared/widgets/director/inspector.dart';
import 'package:reveric/shared/widgets/director/frame_content.dart';
import 'package:drift/native.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/database/novel_content_daos/screenplay_dao.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/shared/providers/production_view.dart';
import 'package:reveric/shared/services/director/session.dart';
import 'package:reveric/shared/services/director/bob_renderer.dart'
    show BobRenderSettings;
import 'package:reveric/shared/services/director/bob_runner.dart';
import 'package:reveric/shared/services/director/export_task.dart';
import 'package:reveric/shared/services/director/file_output.dart';
import 'package:reveric/shared/services/production/staging_export_orchestrator.dart';
import 'package:reveric/shared/models/production/library_asset.dart';
import 'package:reveric/shared/widgets/screenplay/director_export.dart';
import 'package:reveric/shared/services/screenplay/staging.dart';
import 'package:reveric/shared/widgets/screenplay/director_workspace.dart';
import 'harness.dart';
import 'package:reveric/shared/services/system_tray_service.dart';
import 'package:reveric/desktop/widgets/desktop_save_shortcut.dart';

class _DelayedOutput implements DirectorOutputs {
  late Completer<DirectorResult> result;
  DirectorSnapshot? captured;
  late ExportTaskOrchestrator task;
  void Function(ExportTaskOrchestrator)? configure;
  int? frame;
  String? cameraId;
  BobRenderSettings? bob;

  @override
  Future<DirectorResult> render(
    DirectorSource source,
    DirectorSnapshot snapshot,
    ExportTaskOrchestrator task, {
    int? frame,
    String? cameraId,
    BobRenderSettings? bob,
  }) {
    result = Completer<DirectorResult>();
    this.cameraId = cameraId;
    this.bob = bob;
    captured = snapshot;
    this.frame = frame;
    this.task = task..state = OutputState.rendering;
    configure?.call(task);
    return result.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FailingDao extends ScreenplayDao {
  FailingDao(super.db);
  bool failWrites = false;
  @override
  Future<int> saveStaging(
    String id,
    Map<String, dynamic> document, {
    required String title,
    required DateTime savedAt,
    String? checkpointId,
    VideoStagingRow? previous,
    Set<String> catalogIds = const {},
  }) {
    if (failWrites) {
      return Future.error(StateError('test disk write failure'));
    }
    return super.saveStaging(
      id,
      document,
      title: title,
      savedAt: savedAt,
      checkpointId: checkpointId,
      previous: previous,
      catalogIds: catalogIds,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeDirectorTest);
  setUp(() => rootBundle.clear());

  late VideoStagingBinding binding;
  late NovelContentDatabase db;
  late FailingDao dao;
  var parentSaves = 0;
  setUp(() async {
    parentSaves = 0;
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    await db.screenplayDao.createStaging('staging', 'Scene');
    dao = FailingDao(db);
  });
  tearDown(() => db.close());

  Future<DirectorSession> mount(
    WidgetTester tester,
    Size size, {
    ScreenplayDirectorRecognize? recognize,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    binding = VideoStagingBinding(dao, 'staging');
    final session = await binding.load(camera: 'Camera');
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      binding.dispose();
      session.dispose();
      await tester.pumpAndSettle();
    });
    await tester.pumpWidget(
      directorTestApp(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  body: DesktopSaveShortcut(
                    onSave: () async {
                      parentSaves++;
                    },
                    child: ProviderScope(
                      child: ScreenplayDirectorWorkspace(
                        work: localWorkRef('stage-work'),
                        binding: binding,
                        onClose: () => Navigator.of(context).pop(),
                        viewportBuilder: (_, _) => const SizedBox.expand(),
                        recognize: recognize,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            child: const Text('Launch'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Launch'));
    await tester.pumpAndSettle();
    expect(
      ProviderScope.containerOf(
        tester.element(find.byType(ScreenplayDirectorWorkspace)),
      ).read(productionSubpageProvider(localWorkRef('stage-work')))?.stagingId,
      'staging',
    );
    return session;
  }

  testWidgets('帧图等待烘焙落库，关闭工作区后独立任务仍可完成', (tester) async {
    binding = VideoStagingBinding(dao, 'staging');
    final session = await binding.load(camera: 'Camera');
    final source = (
      target: (work: localWorkRef('work'), stagingId: 'staging'),
      canvasId: 'board',
      nodeId: 'director',
    );
    final outputs = _DelayedOutput();
    await tester.pumpWidget(
      ProviderScope(
        child: directorTestApp(
          DirectorExportButton(
            binding: binding,
            canvas: (
              source: source,
              outputs: outputs,
              previews: LocalDirectorPreviews(source.target),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    session.hasPendingInput = true;
    await expectLater(
      binding.freeze(),
      throwsA(
        isA<DocumentError>().having((e) => e.reason, 'reason', 'apply_pending'),
      ),
    );
    session.hasPendingInput = false;
    final gate = Completer<void>();
    final pending = dao.serializeStaging('staging', () => gate.future);
    final history = session.history;
    history.move(history.document.defaultCameraId, 'dolly_in', 24, 72);
    history.bake('camera_moves', history.document.moves.single['id']);
    session.seek(48);
    await tester.tap(find.byKey(const ValueKey('director-export')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Screenshot'));
    await tester.pumpAndSettle();
    expect(outputs.captured, isNull);
    gate.complete();
    await pending;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final frozen = outputs.captured!;
    expect(frozen.version, (await dao.getStaging('staging'))!.version);
    expect(frozen.document.moves, isEmpty);
    expect(frozen.document.tracks, isNotEmpty);
    expect(outputs.frame, 48);
    expect(outputs.bob, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    binding.dispose();
    session.dispose();
    expect(outputs.task.cancelled, isFalse);
    outputs.task.addListener(() {});
    outputs.task.state = OutputState.completed;
    outputs.result.complete((
      source: source,
      asset: LibraryAsset(
        resource: (asset: localAssetRef('still'), version: 'v1'),
        novelId: 'work',
        name: 'still',
        type: 'image',
        purpose: 'director_output',
        content: null,
        favorite: false,
        inLibrary: true,
        createdAt: DateTime(2026),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Bob 静帧保留切镜与固定机位，超时重试复用同一帧和参数，取消退出', (tester) async {
    binding = VideoStagingBinding(dao, 'staging');
    final session = await binding.load(camera: 'Wide');
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      binding.dispose();
      session.dispose();
      await tester.pumpAndSettle();
    });
    final source = (
      target: (work: localWorkRef('work'), stagingId: 'staging'),
      canvasId: 'board',
      nodeId: 'director',
    );
    final outputs = _DelayedOutput();
    final wide = session.history.document.defaultCameraId;
    final close = session.history.addCamera('Close-up', 'front_close', null, 0);
    session.history.setCut(24, close);
    session.seek(48);
    await tester.pumpWidget(
      ProviderScope(
        child: directorTestApp(
          DirectorExportButton(
            binding: binding,
            canvas: (
              source: source,
              outputs: outputs,
              previews: LocalDirectorPreviews(source.target),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> chooseBob() async {
      await tester.tap(find.byKey(const ValueKey('director-export')));
      await tester.pumpAndSettle();
      expect(find.text('Screenshot'), findsOneWidget);
      expect(find.text('Video'), findsOneWidget);
      await tester.tap(find.text('Bob HD still'));
      await tester.pumpAndSettle();
    }

    Future<void> start(String action) async {
      await tester.tap(find.text(action));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    Future<void> cancel() async {
      await tester.tap(find.text('Cancel'));
      expect(outputs.task.cancelled, isTrue);
      outputs.result.completeError(
        const BobException('cancelled', 'cancelled'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Bob HD still'), findsNothing);
    }

    await chooseBob();
    expect(find.text('Frame 48 · Close-up'), findsOneWidget);
    await start('Render');
    expect(outputs.frame, 48);
    expect(outputs.cameraId, isNull);
    expect(outputs.bob, (
      resolution: '1080p',
      samples: 10,
      fast: false,
      transparent: false,
    ));
    await cancel();

    session.viewCamera(wide);
    await chooseBob();
    expect(find.text('Frame 48 · Wide'), findsOneWidget);
    await tester.tap(find.text('4K'));
    await tester.tap(find.text('64'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Transparent background'));
    await tester.tap(find.text('Fast rendering'));
    await tester.pumpAndSettle();
    expect(find.text('Samples per pixel'), findsNothing);
    expect(find.textContaining('depth of field'), findsOneWidget);
    await start('Render');
    expect(outputs.cameraId, wide);
    expect(outputs.bob, (
      resolution: '2160p',
      samples: 64,
      fast: true,
      transparent: true,
    ));
    final snapshot = outputs.captured;
    outputs.result.completeError(
      const BobException('timeout', 'internal detail'),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Rendering timed out'), findsOneWidget);
    expect(find.textContaining('internal detail'), findsNothing);
    session.seek(8);
    session.viewCamera(null);
    await start('Retry');
    expect(outputs.captured, snapshot);
    expect(outputs.frame, 48);
    expect(outputs.cameraId, wide);
    expect(outputs.bob, (
      resolution: '2160p',
      samples: 64,
      fast: true,
      transparent: true,
    ));
    await cancel();
    expect(session.exportsRevision.value, 0);
  });

  testWidgets('Bob 视频按整段切镜渲染，重试保留参数，编码可取消，普通视频独立', (tester) async {
    binding = VideoStagingBinding(dao, 'staging');
    final session = await binding.load(camera: 'Wide');
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      binding.dispose();
      session.dispose();
      await tester.pumpAndSettle();
    });
    final source = (
      target: (work: localWorkRef('work'), stagingId: 'staging'),
      canvasId: 'board',
      nodeId: 'director',
    );
    final wide = session.history.document.defaultCameraId;
    final close = session.history.addCamera('Close-up', 'front_close', null, 0);
    session.history.setCut(24, close);
    session.seek(48);
    session.viewCamera(wide);
    final doc = session.history.document;
    final outputs = _DelayedOutput()
      ..configure = (task) {
        task.total = doc.durationFrames;
        task.written = 17;
      };
    await tester.pumpWidget(
      ProviderScope(
        child: directorTestApp(
          DirectorExportButton(
            binding: binding,
            canvas: (
              source: source,
              outputs: outputs,
              previews: LocalDirectorPreviews(source.target),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> press(String label) async {
      await tester.tap(find.text(label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await tester.tap(find.byKey(const ValueKey('director-export')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bob HD video'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Entire sequence · ${doc.durationFrames} frames · ${doc.fps} fps',
      ),
      findsOneWidget,
    );
    expect(outputs.captured, isNull);
    await tester.tap(find.text('4K'));
    await tester.tap(find.text('32'));
    await tester.pumpAndSettle();
    expect(find.text('Transparent background'), findsNothing);
    await tester.tap(find.text('Fast rendering'));
    await tester.pumpAndSettle();
    await press('Render');
    final frozen = outputs.captured!;
    expect(frozen.document.cameraAt(48), close);
    expect(outputs.frame, isNull);
    expect(outputs.cameraId, isNull);
    expect(outputs.bob, (
      resolution: '2160p',
      samples: 32,
      fast: true,
      transparent: false,
    ));
    expect(find.text('Rendering 17/${doc.durationFrames}'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      17 / doc.durationFrames,
    );
    outputs.result.completeError(
      const BobException('unsupported', 'internal detail'),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('choose Video.'), findsOneWidget);
    expect(find.textContaining('internal detail'), findsNothing);
    var cancelled = false;
    outputs.configure = (task) {
      task.state = OutputState.packaging;
      task.written = task.total = doc.durationFrames;
      task.cancelEncoding = () async {
        cancelled = true;
      };
    };
    session.seek(8);
    await press('Retry');
    expect(outputs.captured, frozen);
    expect(outputs.frame, isNull);
    expect(outputs.cameraId, isNull);
    expect(outputs.bob, (
      resolution: '2160p',
      samples: 32,
      fast: true,
      transparent: false,
    ));
    expect(find.text('Encoding and saving the MP4…'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    expect(cancelled, isTrue);
    outputs.result.completeError(StateError('cancelled'));
    await tester.pumpAndSettle();
    expect(find.text('Bob HD video'), findsNothing);

    outputs.configure = null;
    await tester.tap(find.byKey(const ValueKey('director-export')));
    await tester.pumpAndSettle();
    await press('Video');
    expect(outputs.bob, isNull);
    expect(outputs.frame, isNull);
    expect(outputs.cameraId, isNull);
    await tester.tap(find.text('Cancel'));
    outputs.result.completeError(StateError('cancelled'));
    await tester.pumpAndSettle();
    expect(session.exportsRevision.value, 0);
  });

  testWidgets(
    'restored actor and its invalid dependent camera recover through inputs and autosave',
    (tester) async {
      binding = VideoStagingBinding(dao, 'staging');
      final s = await binding.load(camera: 'Camera');
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        binding.dispose();
        s.dispose();
        await tester.pumpAndSettle();
      });
      s.history.addObject('actor.male.v1', 'Actor');
      final healthy = s.history.document;
      final actor = healthy.objects.single['id'],
          camera = healthy.cameras.single['id'];
      s.restore(
        healthy.mutate((j) {
          j['objects'][0]['position'][1] = objectPositionLimit - 10;
          j['objects'][0]['pose']['root_offset_y'] = 50;
          j['cameras'][0]['position'] = [0, 1.6, 0];
          j['cameras'][0]['camera_target'] = {
            'type': 'object',
            'object_id': actor,
            'offset': [0, 1, 0],
          };
        }),
      );
      await binding.flush();
      s.seek(12);
      s.select(actor);
      await tester.pumpWidget(
        directorTestApp(
          Column(
            children: [
              SizedBox(
                height: 130,
                child: DirectorFrameContent(
                  session: s,
                  builder: (_) =>
                      const SizedBox(key: ValueKey('dependent-frame-valid')),
                ),
              ),
              Expanded(
                child: Inspector(session: s, onAlignToView: (_) {}),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> edit(String key, String text) async {
        final field = find.byKey(ValueKey(key));
        await tester.ensureVisible(field);
        await tester.enterText(field, text);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await binding.flush();
        expect(tester.takeException(), isNull);
      }

      await tester.tap(find.text('Pose').last);
      await tester.pumpAndSettle();
      await edit('director-pose-value:root_offset_y', '0');
      expect(s.error, isNull);
      final intermediate = DirectorDocument.fromJson(
        (await dao.getStaging('staging'))!.document!,
      );
      expect(intermediate.objects.single['pose']['root_offset_y'], 0);
      expect(
        () => sampleDocument(intermediate, 12),
        throwsA(
          isA<DocumentError>().having(
            (e) => e.reason,
            'reason',
            'parallel_reference_up',
          ),
        ),
      );
      final diagnostic = tester.widget<Text>(
        find.byKey(const ValueKey('director-inspector-diagnostic')),
      );
      expect(diagnostic.data, contains(camera));
      s.select(camera);
      await tester.pumpAndSettle();
      final before = s.history.document.businessContent,
          undo = s.history.undoCount;
      await edit('director-field:camera_position:1', '2');
      expect(s.error, contains('parallel_reference_up'));
      expect(s.history.document.businessContent, before);
      expect(s.history.undoCount, undo);
      await edit('director-field:camera_position:1', '1.6');
      await edit('director-field:camera_position:2', '2');
      expect(s.error, isNull);
      expect(
        find.byKey(const ValueKey('dependent-frame-valid')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('director-inspector-diagnostic')),
        findsNothing,
      );
      final reopened = VideoStagingBinding(dao, 'staging');
      await reopened.load(camera: 'Camera');
      final sample = sampleDocument(reopened.session.history.document, 12);
      expect(sample.objects.single['pose']['root_offset_y'], 0);
      expect(sample.cameras[camera]!['position'], [0, 1.6, 2]);
      reopened.dispose();
      reopened.session.dispose();
    },
  );

  testWidgets('hidden tray exit commits focused input without another frame', (
    tester,
  ) async {
    final session = await mount(tester, const Size(1200, 900));
    await tester.enterText(
      find.byKey(const ValueKey('director-field:duration')),
      '6',
    );
    await tester.pump();
    expect(session.hasPendingInput, isTrue);
    const channels = [
      MethodChannel('reveric/process_exit'),
      MethodChannel('window_manager'),
    ];
    for (final channel in channels) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => null,
      );
    }
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(tester.binding.framesEnabled, isFalse);
    int? exitCode;
    try {
      // Real event-loop time, deliberately no pump/frame until exit completes.
      await tester.runAsync(() async {
        await SystemTrayService().exitApplicationForTesting(
          (code) {
            exitCode = code;
          },
          timeout: const Duration(milliseconds: 500),
          unlock: () {},
          cleanExit: () async {},
        );
      });
      expect(exitCode, 0);
      expect(session.hasPendingInput, isFalse);
      expect(
        (await dao.getStaging('staging'))!.document!['duration_frames'],
        144,
      );
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      for (final channel in channels) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        );
      }
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
    'system back commits a valid focused field and flushes before closing',
    (tester) async {
      final session = await mount(tester, const Size(1200, 900));
      await tester.enterText(
        find.byKey(const ValueKey('director-field:duration')),
        '6',
      );
      await tester.pump();
      expect(session.hasPendingInput, isTrue);
      final gate = Completer<void>();
      final blocked = dao.serializeStaging('staging', () => gate.future);
      await tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .maybePop();
      await tester.pumpAndSettle();
      expect(find.byType(ScreenplayDirectorWorkspace), findsOneWidget);
      gate.complete();
      await blocked;
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Launch'), findsOneWidget);
      expect(
        (await dao.getStaging('staging'))!.document!['duration_frames'],
        144,
      );
    },
  );

  testWidgets(
    'failed blur save keeps editor open and explicit save retries pending edits',
    (tester) async {
      final session = await mount(tester, const Size(1200, 900));
      await tester.enterText(
        find.byKey(const ValueKey('director-field:duration')),
        '6',
      );
      await tester.pump();
      dao.failWrites = true;
      await tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .maybePop();
      await tester.pumpAndSettle();
      expect(find.byType(ScreenplayDirectorWorkspace), findsOneWidget);
      expect(session.error, isNotNull);
      expect((await dao.getStaging('staging'))!.document, isNull);
      dao.failWrites = false;
      await session.save();
      await tester.pumpAndSettle();
      expect(
        (await dao.getStaging('staging'))!.document!['duration_frames'],
        144,
      );
      await tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .maybePop();
      await tester.pumpAndSettle();
      expect(find.text('Launch'), findsOneWidget);
    },
  );

  testWidgets(
    'Cmd+S in a focused field stays with the director save callback',
    (tester) async {
      await mount(tester, const Size(1200, 900));
      await tester.tap(find.byKey(const ValueKey('director-field:duration')));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS, platform: 'macos');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect((await dao.getStaging('staging'))!.document, isNull);
      expect(parentSaves, 0);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Launch'), findsNothing);
    },
  );

  testWidgets(
    'Ctrl+S with invalid pending input neither saves nor invokes the parent',
    (tester) async {
      final session = await mount(tester, const Size(1200, 900));
      await tester.enterText(
        find.byKey(const ValueKey('director-field:duration')),
        '48',
      );
      await tester.pump();
      await tester.pump();
      expect(session.hasPendingInput, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS, platform: 'windows');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect((await dao.getStaging('staging'))!.document, isNull);
      expect(parentSaves, 0);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets('valid edits are saved before leaving without asking', (
    tester,
  ) async {
    final session = await mount(tester, const Size(1200, 900));
    session.history.addObject('prop.cube.v1', 'Saved prop');
    await tester.pumpAndSettle();
    expect(
      (await dao.getStaging('staging'))!.document!['objects'][0]['name'],
      'Saved prop',
    );
    await tester.state<NavigatorState>(find.byType(Navigator).first).maybePop();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Launch'), findsOneWidget);
    expect(
      (await dao.getStaging('staging'))!.document!['objects'][0]['name'],
      'Saved prop',
    );
  });

  testWidgets('AI scan entry appears only when the host supports it', (
    tester,
  ) async {
    await mount(tester, const Size(1200, 900));
    expect(
      find.byKey(const ValueKey('director-recognize-image')),
      findsNothing,
    );
  });

  testWidgets(
    'AI scan reset clears the stage, persists before handoff and stays undoable',
    (tester) async {
      Map<String, dynamic>? persisted;
      final session = await mount(
        tester,
        const Size(1200, 900),
        recognize: (context, {required reset}) async {
          await reset();
          persisted = (await dao.getStaging('staging'))!.document;
        },
      );
      session.history.addObject('actor.male.v1', 'Actor');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('director-recognize-image')));
      await tester.pumpAndSettle();
      expect(session.history.document.objects, isEmpty);
      expect(persisted!['objects'], isEmpty);
      expect(persisted!['cameras'], hasLength(1));
      session.history.undo();
      expect(session.history.document.objects, hasLength(1));
    },
  );

  testWidgets(
    'compact layout retains unapplied fields across section switches',
    (tester) async {
      final session = await mount(tester, const Size(375, 812));
      session.history.addObject('actor.male.v1', 'Actor');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Properties').first);
      await tester.pumpAndSettle();
      final duration = find.byKey(const ValueKey('director-field:duration'));
      await tester.ensureVisible(duration);
      await tester.enterText(duration, '0');
      await tester.pump();
      await tester.tap(find.text('Objects').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Properties').first);
      await tester.pumpAndSettle();
      expect(session.hasPendingInput, isTrue);
      expect(tester.widget<TextField>(duration).controller!.text, '0');
      expect(tester.takeException(), isNull);
      tester.view.physicalSize = const Size(812, 375);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(session.hasPendingInput, isTrue);
      expect(tester.widget<TextField>(duration).controller!.text, '0');
    },
  );
}
