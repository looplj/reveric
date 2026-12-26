// 职责: 验证移动制片画布支持竖屏/横屏自适应，仅在导演台与剪辑启用横屏，并支持引用回传和独立全屏任务对话。
// 关联文件:
//   lib/mobile/features/production/workspace_page.dart
//   lib/shared/widgets/ai/chat/floating.dart
//   lib/shared/widgets/production/region.dart

import 'package:reveric/shared/models/work_ref.dart';
import 'dart:io';

import 'package:drift/native.dart';
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/mobile/features/production/workspace_page.dart';
import 'package:reveric/mobile/pages/novel_chat_page.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/ai_message_block.dart';
import 'package:reveric/shared/components/reveric_button.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/novel_workspace.dart';
import 'package:reveric/shared/models/production/style.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/ai_providers.dart'
    show aiChatRuntimeProvider, aiChatSessionProvider;
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/providers/production_view.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/providers/todo_providers.dart';
import 'package:reveric/shared/database/daos/todo_dao.dart';
import 'package:reveric/shared/services/ai/prompt_template.dart';
import 'package:reveric/shared/services/ai/chat_attachments.dart';
import 'package:reveric/shared/services/director/session.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import 'package:reveric/shared/widgets/ai/chat/floating.dart';
import 'package:reveric/shared/widgets/ai/chat/attachment_input.dart';
import 'package:reveric/shared/widgets/ai/chat/composer_controller.dart';
import 'package:reveric/shared/widgets/ai/chat/todo_panel.dart';
import 'package:reveric/shared/widgets/canvas/floating_cluster.dart';
import 'package:reveric/shared/widgets/editing/region.dart';
import 'package:reveric/shared/widgets/md/reveric_markdown_editor.dart';
import 'package:reveric/shared/widgets/production/canvas_controls.dart';
import 'package:reveric/shared/widgets/production/canvas_empty.dart';
import 'package:reveric/shared/widgets/production/image_composer.dart';
import 'package:reveric/shared/widgets/production/node_bar.dart';
import 'package:reveric/shared/widgets/production/spec_panel.dart';
import 'package:reveric/shared/widgets/production/style_button.dart';
import 'package:reveric/shared/widgets/production/style_editor.dart';
import 'package:reveric/shared/widgets/production/style_picker.dart';
import 'package:reveric/shared/widgets/production/text_composer.dart';
import 'package:reveric/shared/widgets/production/text_input_tile.dart';
import 'package:reveric/third/flow/vyuh_node_flow.dart' as flow;

import '../../../desktop/director/harness.dart';

Future<void> _setVideoDefaults(
  WidgetTester tester, {
  required bool landscape,
}) async {
  final chip = find.byType(ProductionSpecChip);
  final style = find.byType(ProductionScreenplayStyle);
  expect(style.hitTestable(), findsOneWidget);
  expect(chip.hitTestable(), findsOneWidget);
  expect(tester.getRect(style).right, lessThan(tester.getRect(chip).left));
  await tester.tap(chip);
  await tester.pumpAndSettle();
  expect(
    landscape
        ? find.byKey(const ValueKey('mobile-side-sheet'))
        : find.byType(BottomSheet),
    findsOneWidget,
  );
  final panel = find.byType(ProductionSpecPanel);
  for (final label in ['1080P', '9:16']) {
    final option = find.descendant(of: panel, matching: find.text(label));
    await tester.ensureVisible(option);
    await tester.pumpAndSettle();
    await tester.tap(option);
    await tester.pumpAndSettle();
  }
  final selected = tester.widget<ProductionSpecPanel>(panel);
  expect((selected.ratio, selected.resolution), ('9:16', '1080p'));
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(
    find.descendant(of: chip, matching: find.textContaining('9:16')),
    findsOneWidget,
  );
  expect(
    find.descendant(of: chip, matching: find.textContaining('1080P')),
    findsOneWidget,
  );
}

void main() {
  setUpAll(() async {
    await initializeDirectorTest();
    await PromptTemplateService.loadAll();
  });
  setUp(() => rootBundle.clear());

  for (final size in [const Size(640, 320)]) {
    testWidgets('full-screen workspace saves side edits at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      if (size.width == 640) {
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const systemUi = MethodChannel('reveric/system_ui');
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      final statusBarRequests = <bool>[];
      final orientations = <List<Object?>>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          orientations.add(List<Object?>.of(call.arguments as List));
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('landscape-workspace-'),
      ))!;
      messenger.setMockMethodCallHandler(systemUi, (call) async {
        if (call.method == 'setStatusBarHidden') {
          statusBarRequests.add(call.arguments['enabled'] as bool);
        }
        return null;
      });
      messenger.setMockMethodCallHandler(pathProvider, (_) async => root.path);
      await tester.runAsync(RevericPaths.initialize);

      const id = 'workspace-canvas';
      const path = 'memory:workspace-canvas';
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final library = MediaLibraryService(
        app,
        MediaService(FfmpegRunner()),
        root,
      );
      try {
        await app.novelDao.create(
          id: id,
          title: 'Production workspace',
          description: '',
          contentKind: contentKindCanvas,
          contentDatabasePath: path,
        );
        final novel = (await app.novelDao.get(id))!;
        await ScreenplayService(db).createCanvasStructure();
        final service = ProductionCanvasService(
          StoryboardService(db, contentKind: contentKindCanvas),
          library,
          id,
        );
        final canvas = await service.ensureCanvas('');
        final image = await service.addImage(canvas.id);
        await service.move(image.id, 380, 210);
        final text = await service.addText(
          canvas.id,
          title: 'Title card',
          content: 'Opening text',
        );
        await service.move(text.id, 40, 200);
        final link = ProductionInput.text(text.id);
        await service.shots.restoreInputs(image.clipId!, [link.toJson()]);

        late BuildContext libraryContext;
        final viewport = find.byKey(const ValueKey('test-director-viewport'));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(app),
              appSettingsDatabaseProvider.overrideWithValue(app),
              novelContentDatabaseProvider(path).overrideWithValue(db),
              mediaLibraryServiceProvider.overrideWithValue(library),
            ],
            child: directorTestApp(
              Builder(
                builder: (context) {
                  libraryContext = context;
                  return const Text('Test library');
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final attached = <AiContextReference>[];
        Future<void> openWorkspace() => Navigator.of(libraryContext).push<void>(
          MaterialPageRoute(
            builder: (_) => MobileProductionWorkspacePage.canvas(
              novel: novel,
              onAttachReference: attached.add,
              directorViewportBuilder: (_, _) => const ColoredBox(
                key: ValueKey('test-director-viewport'),
                color: Colors.black,
              ),
            ),
          ),
        );
        var finished = openWorkspace();
        await tester.pumpAndSettle();

        expect(find.text('Storyboard'), findsNothing);
        final cluster = tester.getRect(find.byType(CanvasFloatingCluster));
        final dock = tester.getRect(find.byType(ProductionAddDock));
        expect(cluster.width, greaterThan(cluster.height));
        expect(cluster.right, lessThanOrEqualTo(dock.left));
        expect(dock.center.dx, closeTo(size.width / 2, 1));
        await tester.tap(find.byTooltip('Rename'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('mobile-side-sheet')), findsOneWidget);
        await tester.enterText(find.byType(EditableText), 'Discard me');
        await tester.tap(find.byTooltip('Cancel'));
        await tester.pumpAndSettle();
        expect((await app.novelDao.get(id))!.title, novel.title);
        expect(find.text(novel.title), findsOneWidget);
        final board = find.byType(flow.NodeFlowEditor<String, String>);
        final editor = tester.widget<flow.NodeFlowEditor<String, String>>(
          board,
        );
        Offset point(String nodeId) {
          final position = editor.controller.getNode(nodeId)!.position.value;
          return tester.getTopLeft(board) +
              editor.controller.viewport
                  .toScreen(flow.GraphPosition(position + const Offset(14, 14)))
                  .offset;
        }

        await tester.tapAt(point(image.id));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('production-open-composer')),
        );
        await tester.pumpAndSettle();
        final leftSheet = find.byKey(const ValueKey('mobile-side-sheet'));
        expect(find.byType(ProductionImageComposer), findsOneWidget);
        expect(tester.getTopLeft(leftSheet).dx, 0);
        final linkedText = find.descendant(
          of: find.byType(ProductionImageComposer),
          matching: find.byType(ProductionTextInputTile),
        );
        await tester.ensureVisible(linkedText);
        await tester.pumpAndSettle();
        await tester.tap(linkedText);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, 'Disconnect'));
        await tester.pumpAndSettle();
        expect(await service.inputs(image.id), isEmpty);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Undo'));
        await tester.pumpAndSettle();
        expect((await service.inputs(image.id)).single.id, link.id);
        await tester.tap(find.byTooltip('Redo'));
        await tester.pumpAndSettle();
        expect(await service.inputs(image.id), isEmpty);

        expect(
          tester
              .getRect(find.byType(ProductionNodeBar))
              .contains(point(text.id)),
          isFalse,
        );
        await tester.tapAt(point(text.id));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(ProductionNodeBar),
            matching: find.text('View'),
          ),
        );
        await tester.pumpAndSettle();
        final markdown = find.byType(RevericMarkdownEditor);
        expect(tester.getTopLeft(leftSheet).dx, 0);
        tester.widget<RevericMarkdownEditor>(markdown).controller.text =
            'Saved in the workspace';
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(
          (await service.requireNode(text.id)).content,
          'Saved in the workspace',
        );

        final chat = find.byType(FloatingAiChat, skipOffstage: false);
        expect(chat, findsNothing);
        expect(find.byTooltip('Open AI panel'), findsNothing);
        if (size.width == 800) {
          await tester.tap(find.byTooltip('Add to chat'));
          await tester.pumpAndSettle();
          await finished;
          expect(attached.single.itemId, text.id);
          expect(attached.single.path, '/production/canvas/nodes/${text.id}');
          expect(find.text('Test library'), findsOneWidget);
          expect(
            find.byType(MobileProductionWorkspacePage, skipOffstage: false),
            findsNothing,
          );
          expect(statusBarRequests, isEmpty);
          expect(orientations, isEmpty);
          attached.clear();
          statusBarRequests.clear();
          finished = openWorkspace();
          await tester.pumpAndSettle();
        }

        Future<void> add(String label) async {
          await tester.tap(find.byTooltip('Add node'));
          await tester.pumpAndSettle();
          final item = find.widgetWithText(ListTile, label);
          await tester.scrollUntilVisible(
            item,
            140,
            scrollable: find.descendant(
              of: leftSheet,
              matching: find.byType(Scrollable),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(item);
          await tester.pumpAndSettle();
        }

        await add('3D Director');
        final loadingDirector = Stopwatch()..start();
        while (viewport.evaluate().isEmpty &&
            loadingDirector.elapsed < const Duration(seconds: 5)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(viewport, findsOneWidget);
        expect(
          find.byKey(const ValueKey('director-recognize-image')),
          findsNothing,
        );
        expect(board, findsNothing);
        expect(chat, findsNothing);
        expect(statusBarRequests, [true]);
        final stage = (await db.select(db.videoStagings).getSingle());
        final directorLabel = ProviderScope.containerOf(
          tester.element(viewport),
        ).read(productionSubpageProvider(localWorkRef(id)))!;
        expect(directorLabel.stagingId, stage.id);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(board, findsOneWidget);
        expect(statusBarRequests, [true, false]);
        expect(orientations.last, isEmpty);

        await add('Editing');
        expect(find.byType(EditingRegion), findsOneWidget);
        expect(chat, findsNothing);
        expect(statusBarRequests, [true, false, true]);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(board, findsOneWidget);
        expect(statusBarRequests, [true, false, true, false]);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await finished;
        expect(attached, isEmpty);
        expect(find.text('Test library'), findsOneWidget);
        expect(statusBarRequests, [true, false, true, false]);
        expect(orientations.last, isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        messenger.setMockMethodCallHandler(systemUi, null);
        messenger.setMockMethodCallHandler(pathProvider, null);
        await tester.runAsync(() async {
          await db.close();
          await app.close();
          await root.delete(recursive: true);
        });
      }
    });
  }

  testWidgets(
    'episode storyboard follows scene changes and opens the corresponding canvas node',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 320);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const systemUi = MethodChannel('reveric/system_ui');
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      final root = Directory.systemTemp.createTempSync('episode-storyboard-');
      messenger.setMockMethodCallHandler(systemUi, (_) async => null);
      messenger.setMockMethodCallHandler(pathProvider, (_) async => root.path);
      await tester.runAsync(RevericPaths.initialize);
      const id = 'episode-work';
      const path = 'memory:episode-work';
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final library = MediaLibraryService(
        app,
        MediaService(FfmpegRunner()),
        root,
      );
      try {
        await app.novelDao.create(
          id: id,
          title: 'Episode workspace',
          description: '',
          contentKind: contentKindScreenplay,
          contentDatabasePath: path,
        );
        final novel = (await app.novelDao.get(id))!;
        final screenplay = ScreenplayService(db);
        final episode = await screenplay.createInitialStructure();
        final scene = await screenplay.createScene(
          screenplayId: (await db.screenplayDao.getRoot())!.id,
          episodeId: episode.episodeId,
          title: 'Courtyard',
        );
        final service = ProductionCanvasService(
          StoryboardService(db, contentKind: contentKindScreenplay),
          library,
          id,
        );
        await service.ensureCanvas(episode.episodeId);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(app),
              appSettingsDatabaseProvider.overrideWithValue(app),
              novelContentDatabaseProvider(path).overrideWithValue(db),
              mediaLibraryServiceProvider.overrideWithValue(library),
            ],
            child: directorTestApp(
              MobileProductionWorkspacePage.episode(
                novel: novel,
                seasonId: episode.seasonId,
                episodeId: episode.episodeId,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final board = find.byType(flow.NodeFlowEditor<String, String>);
        expect(board, findsOneWidget);
        await _setVideoDefaults(tester, landscape: true);
        await tester.tap(find.text('Storyboard'));
        await tester.pumpAndSettle();
        expect(board, findsNothing);
        expect(find.textContaining('Courtyard'), findsOneWidget);
        expect(find.textContaining('No segments yet'), findsOneWidget);
        final shot = await service.shots.create(
          scene,
          values: {
            'title': 'Lantern',
            'prompt': 'The light flickers.',
            'duration_ms': 4000,
          },
        );
        await tester.pumpAndSettle();
        expect((shot.ratio, shot.resolution), ('9:16', '1080p'));
        final row = find.textContaining('Lantern');
        expect(row, findsOneWidget);
        expect(find.byTooltip('View source'), findsOneWidget);
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(board, findsOneWidget);
        final node = await service.ensureShotNode(shot.id);
        expect(
          tester
              .widget<flow.NodeFlowEditor<String, String>>(board)
              .controller
              .getNode(node.id),
          isNotNull,
        );
        expect(
          find.byKey(const ValueKey('production-open-composer')),
          findsOneWidget,
        );
        tester.view.physicalSize = const Size(320, 680);
        await tester.pumpAndSettle();
        expect(find.byType(ProductionSpecChip).hitTestable(), findsOneWidget);
        expect(
          find.byType(ProductionScreenplayStyle).hitTestable(),
          findsOneWidget,
        );
        expect(
          tester.getSize(find.byType(ProductionScreenplayStyle)).width,
          greaterThanOrEqualTo(48),
        );
        expect(
          tester.getSize(find.byType(ProductionSpecChip)).width,
          greaterThanOrEqualTo(48),
        );
        await tester.tap(find.byTooltip('Storyboard'));
        await tester.pumpAndSettle();
        expect(row, findsOneWidget);
        await tester.tap(find.byTooltip('Canvas'));
        await tester.pumpAndSettle();
        expect(board, findsOneWidget);
        expect(
          find.byKey(const ValueKey('production-open-composer')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        messenger.setMockMethodCallHandler(systemUi, null);
        messenger.setMockMethodCallHandler(pathProvider, null);
        await tester.runAsync(() async {
          await db.close();
          await app.close();
          await root.delete(recursive: true);
        });
      }
    },
  );

  testWidgets(
    'text generation and episode recognition preserve the workspace draft and pending turn',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 320);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final root = Directory.systemTemp.createTempSync(
        'episode-director-scan-',
      );
      final cache = Directory('${root.path}/cache')..createSync();
      final selected = Directory(
        '${cache.path}/00000001-0000-4000-8000-000000000000',
      )..createSync();
      final picked = File(
        'assets/logo/reveric_app_icon_macos_1024.png',
      ).copySync('${selected.path}/scene.png');
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      const systemUi = MethodChannel('reveric/system_ui');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(systemUi, (_) async => null);
      messenger.setMockMethodCallHandler(
        pathProvider,
        (call) async => call.method == 'getApplicationCacheDirectory'
            ? cache.path
            : root.path,
      );
      await tester.runAsync(RevericPaths.initialize);
      final priorPicker = FileSelectorPlatform.instance;
      final picker = _ImagePicker(XFile(picked.path));
      FileSelectorPlatform.instance = picker;
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final library = MediaLibraryService(
        app,
        MediaService(FfmpegRunner()),
        root,
      );
      final builtin = aiProviderBuiltinById('openai')!;
      final settings = ValueNotifier(
        AiSettings(
          providers: [
            builtin.copyWith(
              id: 'text',
              enabled: true,
              apiKey: 'test',
              baseUrl: 'http://127.0.0.1:9',
              models: ['text-only'],
            ),
          ],
          defaultChatModelId: 'text::text-only',
        ),
      );
      try {
        const id = 'recognition-work';
        const path = 'memory:recognition-work';
        await app.novelDao.create(
          id: id,
          title: 'Episode workspace',
          description: '',
          contentKind: contentKindScreenplay,
          contentDatabasePath: path,
        );
        final novel = (await app.novelDao.get(id))!;
        final episode = await ScreenplayService(db).createInitialStructure();
        const originalId = 'original-chat';
        const originalTitle = 'Original chat';
        const referenceTitle = 'Notes for the original chat';
        const draftText = 'Still drafting the original plan';
        const queuedText = 'Already queued for the original turn';
        await app.aiChatSessionDao.upsert(
          id: originalId,
          novelId: id,
          title: originalTitle,
          mode: 'chat',
          model: 'text-only',
        );
        final production = ProductionCanvasService(
          StoryboardService(db, contentKind: contentKindScreenplay),
          library,
          id,
        );
        final canvas = await production.ensureCanvas(episode.episodeId);
        final note = await production.addText(
          canvas.id,
          title: referenceTitle,
          content: 'Existing shot notes',
        );
        await production.move(note.id, 65, 174);
        late DirectorSession director;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(app),
              appSettingsDatabaseProvider.overrideWithValue(app),
              novelContentDatabaseProvider(path).overrideWithValue(db),
              mediaLibraryServiceProvider.overrideWithValue(library),
              todoDaoProvider.overrideWith((_) async => TodoDao(app)),
              aiSettingsProvider.overrideWith((ref) {
                final invalidate = ref.invalidateSelf;
                settings.addListener(invalidate);
                ref.onDispose(() => settings.removeListener(invalidate));
                return settings.value;
              }),
            ],
            child: directorTestApp(
              MobileNovelChatPage(
                work: localWorkRef(id),
                workspaceSection: NovelWorkspaceSection.storyboard,
                currentSeasonId: episode.seasonId,
                currentEpisodeId: episode.episodeId,
                existingSessionId: originalId,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        Future<void> waitUntil(bool Function() ready) async {
          final watch = Stopwatch()..start();
          while (!ready() && watch.elapsed < const Duration(seconds: 10)) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump();
          }
          expect(ready(), isTrue);
        }

        Future<void> waitFor(Finder finder) async {
          await waitUntil(() => finder.evaluate().isNotEmpty);
          expect(finder, findsOneWidget);
          await tester.pumpAndSettle();
        }

        final sheet = find.byKey(const ValueKey('mobile-side-sheet'));
        final overlay = find.byType(FloatingAiChat, skipOffstage: false);
        final attachmentInput = find.byType(ChatAttachmentInput);
        final input = find.descendant(
          of: attachmentInput,
          matching: find.byType(TextField),
        );
        final container = ProviderScope.containerOf(
          tester.element(attachmentInput),
        );
        final originalRuntime = container.read(
          aiChatRuntimeProvider(originalId).notifier,
        );
        final requestId = originalRuntime.startRequest();
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Leave this page?'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(originalRuntime.hasActiveRequest, isTrue);
        await tester.enterText(input, queuedText);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Send'));
        await waitUntil(
          () => originalRuntime.queuedMessage?.text == queuedText,
        );
        final originalQueue = originalRuntime.queuedMessage!;
        expect(originalQueue.sessionId, originalId);
        await tester.enterText(input, draftText);
        final originalComposer =
            tester.widget<ChatAttachmentInput>(attachmentInput).controller
                as ChatComposerController;
        originalComposer.insertFiles([
          NamedChatFile.data(Uint8List.fromList([65]), name: 'draft-notes.txt'),
        ]);
        final originalValue = originalComposer.value;
        expect(
          originalComposer.snapshot().attachments.values.single.name,
          'draft-notes.txt',
        );
        await tester.pumpAndSettle();

        Navigator.of(tester.element(attachmentInput)).push<void>(
          MaterialPageRoute(
            builder: (_) => MobileProductionWorkspacePage.episode(
              novel: novel,
              seasonId: episode.seasonId,
              episodeId: episode.episodeId,
              directorViewportBuilder: (session, _) {
                director = session;
                return const SizedBox.expand(key: ValueKey('scan-viewport'));
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(overlay, findsNothing);

        final board = find.byType(flow.NodeFlowEditor<String, String>);
        final graph = tester
            .widget<flow.NodeFlowEditor<String, String>>(board)
            .controller;
        final node = graph.getNode(note.id)!;
        await tester.tapAt(
          tester.getTopLeft(board) +
              graph.viewport
                  .toScreen(
                    flow.GraphPosition(
                      node.position.value + const Offset(14, 14),
                    ),
                  )
                  .offset,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Add to chat'));
        await tester.pumpAndSettle();
        final referencePage = tester.widget<MobileNovelChatPage>(
          find.byType(MobileNovelChatPage),
        );
        expect(referencePage.currentEpisodeId, episode.episodeId);
        expect(referencePage.handoff!.autoSend, isFalse);
        final reference = referencePage.handoff!.references.single;
        expect(reference.label, referenceTitle);
        expect(reference.itemId, note.id);
        expect(
          reference.path,
          '/episodes/${episode.episodeId}/production/canvas/nodes/${note.id}',
        );
        expect(find.text(referenceTitle), findsOneWidget);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(board, findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('production-open-composer')),
        );
        await tester.pumpAndSettle();
        final textComposer = find.byType(ProductionTextComposer);
        const task = 'Write an opening scene';
        await tester.enterText(
          find.descendant(of: textComposer, matching: find.byType(TextField)),
          task,
        );
        await tester.pumpAndSettle();
        final sendTask = find.descendant(
          of: textComposer,
          matching: find.byTooltip('Send'),
        );
        await tester.ensureVisible(sendTask);
        await tester.pumpAndSettle();
        await tester.tap(sendTask);
        await tester.pumpAndSettle();
        expect(originalComposer.value, originalValue);
        expect(originalRuntime.queuedMessage, same(originalQueue));
        final taskPage = find.byType(MobileNovelChatPage);
        final taskChat = tester.widget<MobileNovelChatPage>(taskPage);
        expect(taskChat.workspaceSection, NovelWorkspaceSection.storyboard);
        expect(taskChat.currentEpisodeId, episode.episodeId);
        expect(taskChat.handoff!.model, 'text-only');
        expect(taskChat.handoff!.initialText, contains(note.id));
        Future<String> finishedChatId(Finder page) async {
          final todo = find.descendant(
            of: page,
            matching: find.byType(TodoPanel),
          );
          String? chatId() => tester.widget<TodoPanel>(todo).sessionId;
          await waitUntil(() {
            final id = chatId();
            return id != null &&
                !id.startsWith('__new__') &&
                !container.read(aiChatRuntimeProvider(id)).isEditing &&
                ModalRoute.of(tester.element(todo))!.popDisposition ==
                    RoutePopDisposition.pop;
          });
          await tester.pumpAndSettle();
          return chatId()!;
        }

        final taskId = await finishedChatId(taskPage);
        expect(taskId, isNot(originalId));
        final taskMessages = container
            .read(aiChatSessionProvider(taskId))
            .messages;
        expect(taskMessages.any((m) => m.effectiveText.contains(task)), isTrue);
        expect(
          taskMessages.expand((m) => m.blocks).whereType<AiAttachmentBlock>(),
          isEmpty,
        );
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(board, findsOneWidget);
        expect(textComposer, findsNothing);

        final addDirector = find.widgetWithText(ListTile, '3D Director');
        await tester.tap(find.byTooltip('Add node'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          addDirector,
          140,
          scrollable: find.descendant(
            of: sheet,
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(addDirector);
        await waitFor(find.byKey(const ValueKey('scan-viewport')));

        final scan = find.byKey(const ValueKey('director-recognize-image'));
        expect(scan, findsNothing);
        settings.value = settings.value.copyWith(
          providers: [
            ...settings.value.providers,
            builtin.copyWith(
              id: 'vision',
              enabled: true,
              apiKey: 'test',
              // Widget tests intercept HttpClient. There is no real model endpoint.
              baseUrl: 'http://127.0.0.1:9',
              models: ['gpt-5.2'],
            ),
          ],
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(scan);
        await tester.pumpAndSettle();
        await tester.tap(scan);
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(sheet).dx, 0);
        final upload = find.byKey(const ValueKey('scene-recognition-upload'));
        final submit = find.byKey(const ValueKey('scene-recognition-confirm'));
        await tester.tap(upload);
        await waitUntil(
          () => tester.widget<RevericButton>(submit).onPressed != null,
        );
        await tester.pumpAndSettle();
        expect(picker.calls, 1);
        expect(selected.existsSync(), isFalse);
        expect(tester.widget<RevericButton>(submit).onPressed, isNotNull);
        expect(
          tester
              .widget<RadioGroup<bool>>(find.byType(RadioGroup<bool>))
              .groupValue,
          isFalse,
        );
        final overwrite = find.byKey(
          const ValueKey('scene-recognition-mode:true'),
        );
        await tester.ensureVisible(overwrite);
        await tester.pumpAndSettle();
        await tester.tap(overwrite);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<RadioGroup<bool>>(find.byType(RadioGroup<bool>))
              .groupValue,
          isTrue,
        );
        expect(tester.takeException(), isNull);

        director.history.addObject('actor.male.v1', 'Before scan');
        final stageId = (await db.select(db.videoStagings).getSingle()).id;
        expect(
          container
              .read(productionSubpageProvider(localWorkRef(id)))
              ?.stagingId,
          stageId,
        );
        await tester.tap(submit);
        final chat = find.byWidgetPredicate(
          (widget) =>
              widget is MobileNovelChatPage &&
              widget.handoff?.files.isNotEmpty == true,
        );
        await waitFor(chat);
        final stillMounted = find.byWidgetPredicate(
          (widget) =>
              widget is ChatAttachmentInput &&
              identical(widget.controller, originalComposer),
          skipOffstage: false,
        );
        expect(stillMounted, findsOneWidget);
        expect(originalRuntime.queuedMessage, same(originalQueue));
        expect(chat, findsOneWidget);
        final panel = tester.widget<MobileNovelChatPage>(chat);
        final request = panel.handoff!;
        expect(panel.currentEpisodeId, episode.episodeId);
        expect(request.providerId, 'vision');
        expect(request.model, 'gpt-5.2');
        expect(request.autoSend, isTrue);
        expect(request.initialText, contains(stageId));
        expect(request.initialText, contains('导演台已清空'));
        expect(File(request.files.single.path).readAsBytesSync(), isNotEmpty);
        expect(request.files.single.path, isNot(startsWith(cache.path)));
        expect(director.history.document.objects, isEmpty);
        expect(
          (await db.screenplayDao.getStaging(stageId))!.document!['objects'],
          isEmpty,
        );
        final scanId = await finishedChatId(chat);
        expect(scanId, isNot(originalId));
        expect(scanId, isNot(taskId));
        final messages = container.read(aiChatSessionProvider(scanId)).messages;
        final sentText = messages
            .map((message) => message.effectiveText)
            .join(' ');
        expect(sentText, isNot(contains(draftText)));
        expect(sentText, isNot(contains(referenceTitle)));
        expect(sentText, isNot(contains(queuedText)));
        expect(
          messages.map((message) => message.effectiveText),
          contains(
            allOf(
              startsWith("<system-remind type='current_workspace_context'"),
              contains("staging_id='$stageId'"),
            ),
          ),
        );
        final image = messages
            .expand((message) => message.blocks)
            .whereType<AiAttachmentBlock>()
            .single;
        expect(image.isImage, isTrue);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(chat, findsNothing);
        expect(find.byKey(const ValueKey('scan-viewport')), findsOneWidget);
        expect(overlay, findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(board, findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(MobileNovelChatPage), findsOneWidget);
        expect(
          tester.widget<ChatAttachmentInput>(attachmentInput).controller,
          same(originalComposer),
        );
        expect(originalComposer.value, originalValue);
        expect(originalComposer.text, contains(draftText));
        expect(
          originalComposer.snapshot().attachments.values.single.name,
          'draft-notes.txt',
        );
        expect(find.text(referenceTitle), findsNothing);
        expect(originalRuntime.queuedMessage, same(originalQueue));
        expect(find.textContaining(queuedText), findsOneWidget);
        expect(
          container.read(aiChatSessionProvider(originalId)).messages,
          isEmpty,
        );
        originalRuntime.markRequestIdle(requestId, notifyOnComplete: false);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        settings.dispose();
        FileSelectorPlatform.instance = priorPicker;
        messenger.setMockMethodCallHandler(systemUi, null);
        messenger.setMockMethodCallHandler(pathProvider, null);
        await tester.runAsync(() async {
          await db.close();
          await app.close();
          await root.delete(recursive: true);
        });
      }
    },
  );
  for (final size in [const Size(360, 780)]) {
    testWidgets(
      'portrait canvas stays upright, clears safe areas and avoids dock overlap at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.view.padding = const FakeViewPadding(top: 48, bottom: 34);
        tester.view.viewPadding = const FakeViewPadding(top: 48, bottom: 34);
        addTearDown(tester.view.reset);
        if (size.width == 360) {
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        }
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const systemUi = MethodChannel('reveric/system_ui');
        const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
        final statusBarRequests = <bool>[];
        final orientations = <List<Object?>>[];
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'SystemChrome.setPreferredOrientations') {
            orientations.add(List<Object?>.of(call.arguments as List));
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        final root = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('portrait-workspace-'),
        ))!;
        messenger.setMockMethodCallHandler(systemUi, (call) async {
          if (call.method == 'setStatusBarHidden') {
            statusBarRequests.add(call.arguments['enabled'] as bool);
          }
          return null;
        });
        messenger.setMockMethodCallHandler(
          pathProvider,
          (_) async => root.path,
        );
        await tester.runAsync(RevericPaths.initialize);

        const id = 'portrait-canvas';
        const path = 'memory:portrait-canvas';
        final app = AppDatabase.forTest(NativeDatabase.memory());
        final db = NovelContentDatabase.forTest(NativeDatabase.memory());
        final library = MediaLibraryService(
          app,
          MediaService(FfmpegRunner()),
          root,
        );
        try {
          await app.novelDao.create(
            id: id,
            title: 'Portrait Production Canvas Title',
            description: '',
            contentKind: contentKindCanvas,
            contentDatabasePath: path,
          );
          final novel = (await app.novelDao.get(id))!;
          await ScreenplayService(db).createCanvasStructure();
          final service = ProductionCanvasService(
            StoryboardService(db, contentKind: contentKindCanvas),
            library,
            id,
          );
          await service.ensureCanvas('');

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(app),
                appSettingsDatabaseProvider.overrideWithValue(app),
                novelContentDatabaseProvider(path).overrideWithValue(db),
                mediaLibraryServiceProvider.overrideWithValue(library),
              ],
              child: directorTestApp(
                MobileProductionWorkspacePage.canvas(
                  novel: novel,
                  directorViewportBuilder: (_, _) => const ColoredBox(
                    key: ValueKey('portrait-director-viewport'),
                    color: Colors.black,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Opening canvas must not force landscape or hide status bar.
          expect(statusBarRequests, isEmpty);
          expect(orientations, isEmpty);

          // Top back capsule clears top safe area.
          final backRect = tester.getRect(find.byTooltip('Back'));
          expect(backRect.top, greaterThanOrEqualTo(48));

          final rename = find.byTooltip('Rename');
          final style = find.byType(ProductionScreenplayStyle);
          expect(
            tester.getRect(rename).right,
            lessThan(tester.getRect(style).left),
          );
          expect(tester.getRect(style).top, greaterThanOrEqualTo(48));
          await tester.tap(find.text(novel.title));
          await tester.pumpAndSettle();
          final titleInput = find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(EditableText),
          );
          expect(
            tester.widget<EditableText>(titleInput).controller.text,
            novel.title,
          );
          await tester.enterText(titleInput, '   ');
          await tester.tap(find.text('Save'));
          await tester.pumpAndSettle();
          expect(find.text('Required'), findsOneWidget);
          await app.novelDao.create(
            id: 'other',
            title: 'Taken',
            description: '',
          );
          await tester.enterText(titleInput, 'Taken');
          await tester.tap(find.text('Save'));
          await tester.pumpAndSettle();
          expect(find.textContaining('"Taken"'), findsOneWidget);
          expect((await app.novelDao.get(id))!.title, novel.title);
          await tester.enterText(titleInput, '  新画布  ');
          await tester.pump();
          expect(find.textContaining('"Taken"'), findsNothing);
          await tester.tap(find.text('Save'));
          await tester.pumpAndSettle();
          expect(find.byType(BottomSheet), findsNothing);
          expect(find.text('新画布'), findsOneWidget);
          expect((await app.novelDao.get(id))!.title, '新画布');

          await app.productionStyleDao.insertStyle(
            'warm',
            'Warm',
            ProductionStylePrompt(before: 'Warm light', after: ''),
          );
          await tester.tap(style);
          await tester.pumpAndSettle();
          expect(find.byType(ProductionStylePicker), findsOneWidget);
          final edit = find.descendant(
            of: find.byType(ProductionStylePicker),
            matching: find.byTooltip('Edit'),
          );
          await tester.ensureVisible(edit);
          await tester.pumpAndSettle();
          await tester.tap(edit);
          await tester.pumpAndSettle();
          await tester.enterText(
            find
                .descendant(
                  of: find.byType(ProductionStyleEditor),
                  matching: find.byType(EditableText),
                )
                .first,
            'Warm film',
          );
          await tester.tap(find.text('Save'));
          await tester.pumpAndSettle();
          expect(find.text('Warm film'), findsOneWidget);
          expect(
            (await app.productionStyleDao.getStyle('warm'))!.name,
            'Warm film',
          );

          final preset = builtinProductionStyles.first;
          await tester.ensureVisible(find.text(preset.name));
          await tester.pumpAndSettle();
          await tester.tap(find.text(preset.name));
          await tester.pumpAndSettle();
          expect(find.byType(ProductionStylePicker), findsNothing);
          expect(find.text(preset.name), findsOneWidget);
          expect(
            (await db.screenplayDao.getRoot())!.styleId,
            PresetProductionStyle(preset.id).stored,
          );

          // 竖屏工具条在顶栏和底部居中的添加按钮之间，内部各组也按列排列。
          final clusterRect = tester.getRect(
            find.byType(CanvasFloatingCluster),
          );
          final addDockRect = tester.getRect(find.byType(ProductionAddDock));
          expect(clusterRect.height, greaterThan(clusterRect.width));
          expect(clusterRect.right, lessThanOrEqualTo(addDockRect.left));
          expect(clusterRect.top, greaterThanOrEqualTo(backRect.bottom));
          expect(clusterRect.bottom, lessThanOrEqualTo(addDockRect.top));
          expect(addDockRect.center.dx, closeTo(size.width / 2, 1));
          expect(addDockRect.bottom, lessThanOrEqualTo(size.height - 34));
          for (final label in [
            'Fit to View',
            'Undo',
            'Redo',
            'Import',
            'Zoom options',
          ]) {
            final button = find.descendant(
              of: find.byType(CanvasFloatingCluster),
              matching: find.byTooltip(label),
            );
            expect(
              tester.getCenter(button).dx,
              closeTo(clusterRect.center.dx, 1),
            );
          }
          expect(find.byTooltip('Add node').hitTestable(), findsOneWidget);

          // Empty start tiles render cleanly without overflow and clear chrome.
          expect(find.byType(CanvasEmptyStart), findsOneWidget);
          final writePromptRect = tester.getRect(
            find.byKey(const ValueKey('canvas-write-prompt')),
          );
          expect(writePromptRect.overlaps(clusterRect), isFalse);
          expect(
            tester
                .getRect(find.byKey(const ValueKey('canvas-import-media')))
                .overlaps(clusterRect),
            isFalse,
          );
          expect(writePromptRect.top, greaterThanOrEqualTo(backRect.bottom));
          expect(
            writePromptRect.bottom,
            lessThanOrEqualTo(addDockRect.top + 1),
          );

          // Adding a node via the portrait bottom-sheet menu works and stays upright.
          await tester.tap(find.byTooltip('Add node'));
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('mobile-side-sheet')), findsNothing);
          expect(find.byType(BottomSheet), findsOneWidget);
          await tester.tap(find.widgetWithText(ListTile, 'Images'));
          await tester.pumpAndSettle();
          expect(find.byType(CanvasEmptyStart), findsNothing);
          expect(
            tester
                .getRect(find.byType(ProductionNodeBar))
                .overlaps(clusterRect),
            isFalse,
          );
          expect(statusBarRequests, isEmpty);

          // Opening composer in portrait uses a bottom sheet, not a left side sheet.
          await tester.tap(
            find.byKey(const ValueKey('production-open-composer')),
          );
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('mobile-side-sheet')), findsNothing);
          expect(find.byType(ProductionImageComposer), findsOneWidget);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byType(ProductionImageComposer), findsNothing);

          await _setVideoDefaults(tester, landscape: false);
          final defaults = (await db.screenplayDao.getRoot())!;
          expect((defaults.ratio, defaults.resolution), ('9:16', '1080p'));
          expect(defaults.styleId, PresetProductionStyle(preset.id).stored);
          await tester.tap(find.byTooltip('Add node'));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(ListTile, 'Video'));
          await tester.pumpAndSettle();
          final clips = await db.select(db.productionClips).get();
          final video = clips.singleWhere((clip) => clip.kind == 'video');
          final image = clips.singleWhere((clip) => clip.kind == 'image');
          expect((video.ratio, video.resolution), ('9:16', '1080p'));
          expect((image.ratio, image.resolution), ('1:1', '1K'));

          await tester.tap(find.byTooltip('Fit to View'));
          await tester.pumpAndSettle();
          final graph = tester
              .widget<flow.NodeFlowEditor<String, String>>(
                find.byType(flow.NodeFlowEditor<String, String>),
              )
              .controller;
          for (final node in graph.nodes.values) {
            final origin = graph.viewport
                .toScreen(flow.GraphPosition(node.position.value))
                .offset;
            expect(origin.dx, greaterThanOrEqualTo(clusterRect.right));
          }

          // Opening 3D Director acquires landscape and releases it on return.
          await tester.tap(find.byTooltip('Add node'));
          await tester.pumpAndSettle();
          final addDirector = find.widgetWithText(ListTile, '3D Director');
          await tester.scrollUntilVisible(
            addDirector,
            120,
            scrollable: find.descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(Scrollable),
            ),
          );
          await tester.pumpAndSettle();
          final importItem = find.widgetWithText(ListTile, 'Import');
          await tester.ensureVisible(importItem);
          await tester.pumpAndSettle();
          final sheet = find.byType(BottomSheet);
          double labelX(String label) => tester
              .getTopLeft(
                find.descendant(of: sheet, matching: find.text(label)),
              )
              .dx;
          expect(labelX('Import'), closeTo(labelX('3D Director'), 1));
          await tester.ensureVisible(addDirector);
          await tester.pumpAndSettle();
          await tester.tap(addDirector);
          final viewport = find.byKey(
            const ValueKey('portrait-director-viewport'),
          );
          final watch = Stopwatch()..start();
          while (viewport.evaluate().isEmpty &&
              watch.elapsed < const Duration(seconds: 5)) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump();
          }
          await tester.pumpAndSettle();
          expect(viewport, findsOneWidget);
          expect(statusBarRequests, [true]);

          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(viewport, findsNothing);
          expect(find.text('新画布'), findsOneWidget);
          expect(find.text(preset.name), findsOneWidget);
          expect(statusBarRequests, [true, false]);
          expect(orientations.last, isEmpty);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          messenger.setMockMethodCallHandler(systemUi, null);
          messenger.setMockMethodCallHandler(pathProvider, null);
          await tester.runAsync(() async {
            await db.close();
            await app.close();
            await root.delete(recursive: true);
          });
        }
      },
    );
  }
}

class _ImagePicker extends FileSelectorPlatform {
  _ImagePicker(this.file);

  final XFile file;
  int calls = 0;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    calls++;
    return file;
  }
}
