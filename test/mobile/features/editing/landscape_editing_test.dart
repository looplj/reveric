// 职责: 验证移动横屏共享剪辑、Android 导入副本清理及成片和字幕分享。
// 关联文件:
//   lib/mobile/features/editing/page.dart
//   lib/mobile/features/editing/host.dart
//   lib/mobile/services/production_media_import.dart
//   lib/shared/widgets/editing/region.dart
//   lib/shared/widgets/editing/clip.dart

import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
// Use file_selector's locked platform test interface.
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/mobile/features/editing/host.dart';
import 'package:reveric/mobile/features/editing/page.dart';
import 'package:reveric/mobile/features/production/platform.dart';
import 'package:reveric/mobile/widgets/sheet.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/editing/document.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/editing.dart';
import 'package:reveric/shared/providers/asset_resources.dart';
import 'package:reveric/shared/services/production/asset_queries.dart';
import 'package:reveric/shared/services/production/asset_resources.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/services/editing/service.dart';
import 'package:reveric/shared/services/editing/render_service.dart';
import 'package:reveric/shared/services/editing/session.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import 'package:reveric/shared/widgets/editing/assets.dart';
import 'package:reveric/shared/widgets/editing/clip.dart';
import 'package:reveric/shared/widgets/editing/controller.dart';
import 'package:reveric/shared/widgets/editing/export_dialog.dart';
import 'package:reveric/shared/widgets/editing/inspector.dart';
import 'package:reveric/shared/widgets/editing/preview.dart';
import 'package:reveric/shared/widgets/editing/timeline.dart';

import '../../../desktop/director/harness.dart';

const _pathProvider = MethodChannel('plugins.flutter.io/path_provider');
const _systemUi = MethodChannel('reveric/system_ui');
const _share = MethodChannel('dev.fluttercommunity.plus/share');
const _clipId = 'opening-card';

class _Picker extends FileSelectorPlatform {
  XFile? selection;
  List<XFile> selections = const [];

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => selection;

  @override
  Future<List<XFile>> openFiles({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => selections;
}

class _BrokenProjects extends EditingService {
  _BrokenProjects(super.database, super.library, {required super.novelId});

  @override
  Future<void> verify(EditingDocument doc, MediaCancellation token) async {
    throw EditingSourceProblem(doc.clips.map((clip) => clip.id).toList());
  }
}

EditingClip _imageClip(int index, String assetId, {required String name}) =>
    EditingClip(
      id: 'image-$index',
      name: name,
      trackId: 'V1',
      startFrame: index * 24,
      durationFrames: 24,
      content: EditingVideoContent(
        source: EditingSource(
          assetId: assetId,
          mediaType: 'image',
          durationUs: 0,
        ),
      ),
    );

Future<void> _waitForFrame(WidgetTester tester, bool Function() ready) async {
  await tester.pump(const Duration(milliseconds: 90));
  for (var i = 0; i < 50 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUpAll(initializeDirectorTest);
  setUp(() {
    rootBundle.clear();
    messenger.setMockMethodCallHandler(_systemUi, (_) async => null);
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(_systemUi, null);
    messenger.setMockMethodCallHandler(_pathProvider, null);
    messenger.setMockMethodCallHandler(_share, null);
  });

  for (final size in [const Size(800, 380), const Size(640, 320)]) {
    testWidgets('shared landscape editing is usable at $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final temporary = Directory.systemTemp.createTempSync(
        'editing-mobile-ui-',
      );
      final library = MediaLibraryService(
        app,
        MediaService(FfmpegRunner()),
        temporary,
      );
      const stillPath = 'file_workspaces/work/still.png';
      final still = File(p.join(temporary.path, stillPath));
      still.parent.createSync(recursive: true);
      File('assets/logo/reveric_app_icon_macos_1024.png').copySync(still.path);
      await app.assetDao.insertAsset(
        AssetsCompanion.insert(
          id: 'still',
          type: 'image',
          purpose: 'editing.upload',
          name: const Value('Still image'),
          path: const Value(stillPath),
          inLibrary: const Value(true),
          content: const Value(ImageAssetContent(mimeType: 'image/png')),
        ),
      );
      const path = 'memory:landscape-editing';
      await app.novelDao.create(
        id: 'work',
        title: 'Screenplay',
        description: '',
        contentKind: 'screenplay',
        contentDatabasePath: path,
      );
      final episodeId = (await ScreenplayService(
        db,
      ).createInitialStructure()).episodeId;
      final service = ProductionCanvasService(
        StoryboardService(db),
        library,
        'work',
      );
      final canvas = await service.ensureCanvas(episodeId);
      final node = await service.addEditing(canvas.id, title: 'Timeline');
      final saved = await service.requireEditingNode(node.id);
      await db.editingDao.save(
        saved.id,
        expectedRevision: saved.revision,
        document: saved.document.copyWith(
          clips: const [
            EditingClip(
              id: _clipId,
              trackId: 'T1',
              name: 'Opening card',
              startFrame: 0,
              durationFrames: 96,
              content: EditingTextContent(text: 'A cold open'),
            ),
          ],
        ),
      );
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(app),
              novelContentDatabaseProvider(path).overrideWithValue(db),
              mediaLibraryServiceProvider.overrideWithValue(library),
            ],
            child: directorTestApp(
              Builder(
                builder: (context) => TextButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => MobileEditingPage(
                        target: (
                          work: localWorkRef('work'),
                          editingId: saved.id,
                        ),
                        episodeId: episodeId,
                      ),
                    ),
                  ),
                  child: const Text('Open editing'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open editing'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final preview = find.byType(EditingPreview);
        final timeline = find.byType(EditingTimeline);
        final total =
            tester.getSize(preview).height + tester.getSize(timeline).height;
        expect(tester.getSize(preview).height / total, closeTo(.45, .01));
        expect(
          tester
              .getSize(find.byKey(const ValueKey('editing-track-heads')))
              .width,
          96,
        );
        expect(find.byType(EditingInspector), findsNothing);

        final clip = find.byKey(const ValueKey(_clipId));
        await tester.ensureVisible(clip);
        final zoomIn = find.byTooltip('Zoom in');
        final controller = tester.widget<EditingTimeline>(timeline).controller;
        controller.seek(48);
        await tester.pumpAndSettle();
        final anchor = tester.getCenter(clip).dx;
        await tester.ensureVisible(zoomIn);
        await tester.tap(zoomIn);
        await tester.pumpAndSettle();
        expect(tester.getCenter(clip).dx, closeTo(anchor, 1));
        final beforeScroll = tester.getRect(clip);
        await tester.dragFrom(
          Offset(beforeScroll.right - 12, beforeScroll.center.dy),
          const Offset(-56, 0),
        );
        await tester.pumpAndSettle();
        expect(controller.doc.clips.single.durationFrames, 96);
        expect(controller.session.selectedId, isNull);
        expect(tester.getRect(clip).left, lessThan(beforeScroll.left));
        await tester.ensureVisible(find.byTooltip('Fit to width'));
        await tester.tap(find.byTooltip('Fit to width'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(clip);
        await tester.tap(clip);
        await tester.pumpAndSettle();
        final rect = tester.getRect(clip);
        expect(tester.widget<EditingTimelineClip>(clip).touch, isTrue);
        await tester.dragFrom(
          Offset(rect.right - 15, rect.center.dy),
          const Offset(-36, 0),
        );
        await tester.pumpAndSettle();
        final trimmed = (await db.select(db.videoEditings).getSingle())
            .document
            .clips
            .single;
        expect(trimmed.durationFrames, lessThan(96));
        expect(trimmed.startFrame, 0);

        await tester.tap(find.byKey(const ValueKey('editing-open-assets')));
        await tester.pumpAndSettle();
        expect(find.byType(EditingAssets), findsOneWidget);
        expect(
          tester.getTopRight(find.byType(MobileSheetScaffold)).dx,
          lessThan(size.width / 2),
        );
        await tester.tap(find.text('Images'));
        await tester.pumpAndSettle();
        final add = find.byTooltip('Add at playhead');
        expect(add.hitTestable(), findsOneWidget);
        final opacity = find.ancestor(of: add, matching: find.byType(Opacity));
        expect(tester.widget<Opacity>(opacity.first).opacity, 1);
        await tester.tapAt(Offset(size.width - 10, 20));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('editing-open-properties')));
        await tester.pumpAndSettle();
        expect(find.byType(EditingInspector), findsOneWidget);
        final subtitle = find.descendant(
          of: find.byType(EditingInspector),
          matching: find.byType(TextField),
        );
        await tester.ensureVisible(subtitle);
        await tester.enterText(subtitle, 'A new caption');
        await tester.tapAt(Offset(size.width - 10, 20));
        await tester.pumpAndSettle();
        final updated =
            (await db.select(db.videoEditings).getSingle())
                    .document
                    .clips
                    .single
                    .content
                as EditingTextContent;
        expect(updated.text, 'A new caption');

        await tester.tap(find.byKey(const ValueKey('editing-open-export')));
        await tester.pumpAndSettle();
        final form = find.byType(EditingExportDialog);
        expect(tester.getSize(form).width, closeTo(size.width * .70, 1));
        for (final (label, shortSide) in [('2K', '1440'), ('4K', '2160')]) {
          final option = find.descendant(of: form, matching: find.text(label));
          await tester.ensureVisible(option);
          await tester.pumpAndSettle();
          await tester.tap(option);
          await tester.pumpAndSettle();
          expect(
            find.descendant(of: form, matching: find.textContaining(shortSide)),
            findsWidgets,
          );
        }
        tester.view.viewInsets = const FakeViewPadding(bottom: 150);
        await tester.pumpAndSettle();
        expect(tester.getBottomLeft(form).dy, closeTo(size.height - 150, 1));
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await app.close();
          await db.close();
          await temporary.delete(recursive: true);
        });
      }
    });
  }

  testWidgets(
    'many broken clips keep the mobile timeline and repair actions reachable',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 320);
      addTearDown(tester.view.reset);
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final library = MediaLibraryService(
        app,
        MediaService(FfmpegRunner()),
        Directory.systemTemp,
      );
      const path = 'memory:broken-landscape-editing';
      final work = localWorkRef('work');
      final episode = (await ScreenplayService(
        db,
      ).createInitialStructure()).episodeId;
      final service = ProductionCanvasService(
        StoryboardService(db),
        library,
        'work',
      );
      final canvas = await service.ensureCanvas(episode);
      final node = await service.addEditing(canvas.id, title: 'Timeline');
      final saved = await service.requireEditingNode(node.id);
      String label(int index) =>
          'Missing original source for repeating timeline clip $index';
      await db.editingDao.save(
        saved.id,
        expectedRevision: saved.revision,
        document: saved.document.copyWith(
          clips: [
            for (var i = 0; i < 30; i++)
              _imageClip(i, 'missing', name: label(i)),
          ],
        ),
      );
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(app),
              novelContentDatabaseProvider(path).overrideWithValue(db),
              localEditingServiceProvider(work).overrideWithValue(
                AsyncData(_BrokenProjects(db, library, novelId: work.workId)),
              ),
            ],
            child: directorTestApp(
              MobileEditingPage(
                target: (work: work, editingId: saved.id),
                episodeId: episode,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final timeline = find.byType(EditingTimeline);
        final preview = find.byType(EditingPreview);
        expect(tester.getSize(timeline).height, greaterThan(100));
        expect(tester.getSize(preview).height, greaterThan(75));
        final warning = find.byKey(const ValueKey('editing-warning-actions'));
        final lastAction = find.descendant(
          of: warning,
          matching: find.text(label(29)),
        );
        await tester.ensureVisible(lastAction);
        await tester.pumpAndSettle();
        await tester.tap(lastAction);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<EditingTimeline>(timeline)
              .controller
              .session
              .selectedId,
          'image-29',
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await app.close();
          await db.close();
        });
      }
    },
  );

  testWidgets('a missing still clears a previously displayed preview frame', (
    tester,
  ) async {
    final app = AppDatabase.forTest(NativeDatabase.memory());
    final db = NovelContentDatabase.forTest(NativeDatabase.memory());
    final temporary = Directory.systemTemp.createTempSync(
      'editing-still-regression-',
    );
    const imagePath = 'file_workspaces/work/current.png';
    final image = File(p.join(temporary.path, imagePath));
    image.parent.createSync(recursive: true);
    File('assets/logo/reveric_app_icon_macos_1024.png').copySync(image.path);
    final runner = FfmpegRunner();
    final projects = EditingService(
      db,
      MediaLibraryService(app, MediaService(runner), temporary),
      novelId: 'work',
    );
    final document = EditingDocument.empty('16:9').copyWith(
      clips: [
        _imageClip(0, 'current', name: 'Available'),
        _imageClip(1, 'missing', name: 'Missing'),
      ],
    );
    final session = EditingSession(projects, 'editing')..document = document;
    final controller = EditingController(session);
    final sources = <String, AssetRow>{};
    for (final (id, stored) in [
      ('current', imagePath),
      ('missing', 'file_workspaces/work/missing.png'),
    ]) {
      await app.assetDao.insertAsset(
        AssetsCompanion.insert(
          id: id,
          type: 'image',
          purpose: 'general',
          path: Value(stored),
          content: const Value(ImageAssetContent(mimeType: 'image/png')),
        ),
      );
      sources[id] = (await app.assetDao.getAsset(id))!;
    }
    controller.sources = {
      for (final asset in sources.values)
        asset.id: libraryAssetFromRow(asset, localSource),
    };
    try {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            assetResourcesProvider(
              localSource,
            ).overrideWithValue(LocalAssetResources(projects.library)),
          ],
          child: directorTestApp(
            EditingPreview(
              controller: controller,
              renderer: EditingRenderService(projects, runner),
              touch: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final still = find.descendant(
        of: find.byType(EditingPreview),
        matching: find.byType(Image),
      );
      await _waitForFrame(tester, () => still.evaluate().isNotEmpty);
      expect(still, findsOneWidget);
      final first = (tester.widget<Image>(still).image as MemoryImage).bytes;
      controller.seek(24);
      await _waitForFrame(tester, () => still.evaluate().isEmpty);
      expect(still, findsNothing);
      controller.seek(0);
      await _waitForFrame(tester, () => still.evaluate().isNotEmpty);
      expect(
        (tester.widget<Image>(still).image as MemoryImage).bytes,
        same(first),
      );
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        controller.dispose();
        session.dispose();
        await app.close();
        await db.close();
        await temporary.delete(recursive: true);
      });
    }
  });

  test(
    'Android media picker removes owned cache copies after success and failure',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final workspace = Directory.systemTemp.createTempSync(
        'editing-mobile-import-',
      );
      addTearDown(() => workspace.delete(recursive: true));
      final cache = Directory(p.join(workspace.path, 'cache'))..createSync();
      messenger.setMockMethodCallHandler(
        _pathProvider,
        (call) async => call.method == 'getApplicationCacheDirectory'
            ? cache.path
            : workspace.path,
      );
      await RevericPaths.initialize();
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      addTearDown(app.close);
      addTearDown(db.close);
      final projects = EditingService(
        db,
        MediaLibraryService(app, MediaService(FfmpegRunner()), workspace),
        novelId: 'work',
      );
      final previous = FileSelectorPlatform.instance;
      final picker = _Picker();
      FileSelectorPlatform.instance = picker;
      addTearDown(() => FileSelectorPlatform.instance = previous);
      const host = MobileEditingPlatform();
      expect(await host.pickImportMedia(projects, MediaCancellation()), isNull);

      Directory pickerDirectory(String id) => Directory(
        p.join(cache.path, '${id.padLeft(8, '0')}-0000-4000-8000-000000000000'),
      )..createSync();
      final selectedDirectory = pickerDirectory('1');
      final picked = File(p.join(selectedDirectory.path, '镜头.png'));
      File('assets/logo/reveric_app_icon_macos_1024.png').copySync(picked.path);
      picker.selection = XFile(picked.path);
      final asset = (await host.pickImportMedia(
        projects,
        MediaCancellation(),
      ))!;
      expect(asset.inLibrary, isTrue);
      expect(File(projects.library.resolve(asset)).existsSync(), isTrue);
      expect(selectedDirectory.existsSync(), isFalse);

      final invalidDirectory = pickerDirectory('2');
      final invalid = File(p.join(invalidDirectory.path, 'invalid.png'))
        ..writeAsStringSync('broken');
      picker.selection = XFile(invalid.path);
      await expectLater(
        host.pickImportMedia(projects, MediaCancellation()),
        throwsA(isA<MediaException>()),
      );
      expect(invalidDirectory.existsSync(), isFalse);

      final cancellation = MediaCancellation();
      await cancellation.cancel();
      final cancelledDirectory = pickerDirectory('3');
      final cancelled = File(p.join(cancelledDirectory.path, 'cancelled.png'))
        ..createSync();
      picker.selection = XFile(cancelled.path);
      expect(await host.pickImportMedia(projects, cancellation), isNull);
      expect(cancelledDirectory.existsSync(), isFalse);

      final occupiedDirectory = pickerDirectory('4');
      final ownedCopy = File(p.join(occupiedDirectory.path, 'cancelled.png'))
        ..createSync();
      final otherCopy = File(p.join(occupiedDirectory.path, 'unrelated.png'))
        ..writeAsStringSync('other');
      picker.selection = XFile(ownedCopy.path);
      expect(await host.pickImportMedia(projects, cancellation), isNull);
      expect(otherCopy.readAsStringSync(), 'other');
      expect(ownedCopy.existsSync(), isFalse);

      final ordinaryDirectory = Directory(p.join(cache.path, 'ordinary'))
        ..createSync();
      final ordinaryCopy = File(p.join(ordinaryDirectory.path, 'cancelled.png'))
        ..createSync();
      picker.selection = XFile(ordinaryCopy.path);
      expect(await host.pickImportMedia(projects, cancellation), isNull);
      expect(ordinaryDirectory.existsSync(), isTrue);
      expect(cache.existsSync(), isTrue);

      final original = File(p.join(workspace.path, 'original.png'))
        ..writeAsStringSync('not owned');
      picker.selection = XFile(original.path);
      await expectLater(
        host.pickImportMedia(projects, MediaCancellation()),
        throwsStateError,
      );
      expect(original.existsSync(), isTrue);

      final firstBatchDirectory = pickerDirectory('5');
      final secondBatchDirectory = pickerDirectory('6');
      final batchFiles = [
        for (final directory in [firstBatchDirectory, secondBatchDirectory])
          File(p.join(directory.path, 'batch.png'))..createSync(),
      ];
      picker.selections = [for (final file in batchFiles) XFile(file.path)];
      await expectLater(
        const MobileProductionPlatformAdapter().withPickedMedia(
          extensions: const ['png'],
          multiple: true,
          use: (files) async {
            expect(
              files.map((entry) => entry.file.path),
              batchFiles.map((file) => file.path),
            );
            expect(files.every((entry) => entry.file.existsSync()), isTrue);
            throw const FormatException('Import rejected');
          },
        ),
        throwsFormatException,
      );
      expect(firstBatchDirectory.existsSync(), isFalse);
      expect(secondBatchDirectory.existsSync(), isFalse);
    },
  );

  testWidgets(
    'shares named MP4 and SRT, then cleans copies on success or dismissal',
    (tester) async {
      final temporary = Directory.systemTemp.createTempSync(
        'editing-share-test-',
      );
      addTearDown(() => temporary.delete(recursive: true));
      messenger.setMockMethodCallHandler(
        _pathProvider,
        (_) async => temporary.path,
      );
      final source = File(p.join(temporary.path, 'source.mp4'))
        ..writeAsStringSync('rendered');
      BuildContext? context;
      await tester.pumpWidget(
        Builder(
          builder: (c) {
            context = c;
            return const SizedBox.shrink();
          },
        ),
      );
      var platformResult = 'test.activity';
      final paths = <String>[];
      messenger.setMockMethodCallHandler(_share, (call) async {
        final data = call.arguments as Map<Object?, Object?>;
        paths
          ..clear()
          ..addAll((data['paths'] as List).cast<String>());
        expect(paths.map(p.basename), ['镜头.mp4', '镜头.srt']);
        expect(File(paths.first).readAsStringSync(), 'rendered');
        expect(File(paths.last).readAsStringSync(), 'captions');
        return platformResult;
      });
      const host = MobileEditingPlatform();
      final delivered = await tester.runAsync(
        () => host.deliverExport(context!, source, '镜头.mp4', 'captions'),
      );
      expect(delivered, isNotNull);
      expect(paths.every((path) => !File(path).existsSync()), isTrue);

      platformResult = '';
      final cancelled = await tester.runAsync(
        () => host.deliverExport(context!, source, '镜头.mp4', 'captions'),
      );
      expect(cancelled, isNull);
      expect(paths.every((path) => !File(path).existsSync()), isTrue);
      expect(source.readAsStringSync(), 'rendered');
    },
  );
}
