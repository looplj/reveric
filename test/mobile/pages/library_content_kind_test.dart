// 职责: 验证移动端独立书架、画布操作及分集剪辑入口。
// 关联文件:
//   lib/mobile/app.dart
//   lib/mobile/pages/library_page.dart
//   lib/mobile/features/screenplay/library_meta.dart
//   lib/mobile/features/editing/page.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
// 遵循的 Rules:
//   .agents/rules/testing.md

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:drift/native.dart';
import 'package:http/http.dart' as http;
import 'package:reveric/shared/providers/anonymous_reporting_providers.dart';
import 'package:reveric/shared/services/anonymous_outbox_service.dart';
import 'package:reveric/shared/database/novel_content_database.dart'
    show NovelContentDatabase;
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/mobile/app.dart';
import 'package:reveric/mobile/features/production/canvas_page.dart';
import 'package:reveric/mobile/features/screenplay/editor_page.dart';
import 'package:reveric/mobile/features/screenplay/library_meta.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:reveric/shared/widgets/novel_export_form.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/mobile/pages/library_page.dart';
import 'package:reveric/mobile/pages/novel_chat_page.dart';
import 'package:reveric/mobile/widgets/mobile_ai_session_app_bar.dart';
import 'package:reveric/shared/models/novel_workspace.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/services/ai/chat_attachments.dart';
import 'package:reveric/shared/services/ai/prompt_template.dart';
import 'package:reveric/shared/widgets/ai/chat/attachment_input.dart';
import 'package:reveric/shared/widgets/ai/chat/composer_controller.dart';
import 'package:reveric/mobile/pages/workspace_editor_page.dart';
import 'package:reveric/mobile/pages/novel_create_page.dart';
import 'package:reveric/mobile/widgets/section_chips.dart';
import 'package:reveric/mobile/widgets/tab_bar.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/editing/document.dart';
import 'package:reveric/shared/widgets/editing/clip.dart';
import 'package:reveric/shared/widgets/editing/region.dart';
import 'package:reveric/shared/widgets/md/reveric_markdown_editor.dart';
import 'package:reveric/shared/widgets/production/node_bar.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/widgets/production/editing_node.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/content_status.dart';
import 'package:reveric/shared/models/novel_type.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/services/initialization/collection_seeds.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import 'package:reveric/shared/widgets/guide/trigger.dart';
import 'package:reveric/third/flow/vyuh_node_flow.dart' as flow;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    await PromptTemplateService.loadAll();
    if (Platform.environment['LIBRARY_SCREENSHOT_DIR'] != null) {
      for (final family in [
        'Roboto',
        '.SF UI Text',
        '.SF UI Display',
        'Ahem',
      ]) {
        await (FontLoader(family)
              ..addFont(rootBundle.load('assets/fonts/LXGWWenKai-Regular.ttf')))
            .load();
      }
    }
  });
  const systemUi = MethodChannel('reveric/system_ui');
  setUp(() {
    rootBundle.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(systemUi, (_) async => null);
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(systemUi, null);
  });

  testWidgets('mobile canvas route saves a text node in the shared canvas', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppDatabase.forTest(NativeDatabase.memory());
    final db = NovelContentDatabase.forTest(NativeDatabase.memory());
    addTearDown(app.close);
    addTearDown(db.close);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    final temporary = await tester.runAsync(
      () => Directory.systemTemp.createTemp('mobile-canvas-'),
    );
    messenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => temporary!.path,
    );
    addTearDown(() async {
      messenger.setMockMethodCallHandler(pathProvider, null);
      await temporary!.delete(recursive: true);
    });
    await tester.runAsync(() => RevericPaths.initialize());
    const path = 'memory:mobile_canvas';
    final work = _novel(
      id: 'canvas',
      title: 'Phone canvas',
      kind: contentKindCanvas,
      path: path,
    );
    await app.into(app.novels).insert(work.toCompanion(true));
    await ScreenplayService(db).createCanvasStructure();
    final client = http.Client();
    final outbox = AnonymousOutboxService(
      database: app,
      httpClient: client,
      getBaseUrl: () => null,
      getEnabled: () => false,
    );
    addTearDown(client.close);
    addTearDown(outbox.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(app),
          appSettingsDatabaseProvider.overrideWithValue(app),
          anonymousOutboxServiceProvider.overrideWithValue(outbox),
          novelContentDatabaseProvider(path).overrideWithValue(db),
        ],
        child: _wrap(MobileWorkspaceEditorPage(novel: work)),
      ),
    );
    await tester.pumpAndSettle();
    final chat = find.byType(MobileNovelChatPage);
    expect(chat, findsOneWidget);
    expect(find.byType(MobileProductionCanvasPage), findsNothing);
    final scaffold = tester.widget<MobileAiSessionScaffold>(
      find.byType(MobileAiSessionScaffold),
    );
    expect(
      scaffold.novelContext.chatWorkspaceSection,
      NovelWorkspaceSection.storyboard,
    );
    expect(scaffold.currentSessionId, startsWith('__new__'));
    final input = find.byType(ChatAttachmentInput);
    final composer =
        tester.widget<ChatAttachmentInput>(input).controller
            as ChatComposerController;
    composer.text =
        'Draft before opening the board\nSecond\nThird\nFourth\nFifth';
    composer.insertFiles([
      NamedChatFile.data(Uint8List.fromList([65]), name: 'scene.txt'),
    ]);
    final before = composer.value;
    await tester.pumpAndSettle();
    expect(find.byTooltip('Open canvas'), findsOneWidget);
    await tester.tap(find.byTooltip('Open canvas'));
    tester.view.physicalSize = const Size(800, 380);
    await tester.pumpAndSettle();
    expect(find.byType(MobileProductionCanvasPage), findsOneWidget);
    await tester.tap(find.byTooltip('Add node'));
    await tester.pumpAndSettle();
    final addText = find.widgetWithText(ListTile, 'Text');
    final sheet = find.byKey(const ValueKey('mobile-side-sheet'));
    final menu = find.descendant(of: sheet, matching: find.byType(Scrollable));
    await tester.scrollUntilVisible(addText, 160, scrollable: menu);
    await tester.pumpAndSettle();
    await tester.tap(addText);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(ProductionNodeBar),
        matching: find.text('View'),
      ),
    );
    await tester.pumpAndSettle();
    tester
            .widget<RevericMarkdownEditor>(find.byType(RevericMarkdownEditor))
            .controller
            .text =
        'Start with a wide view.';
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    final node = await db.select(db.canvasNodes).getSingle();
    expect(node.content, 'Start with a wide view.');
    expect(find.byType(flow.NodeFlowEditor<String, String>), findsOneWidget);

    await tester.tap(find.byTooltip('Add to chat'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(320, 800);
    await tester.pumpAndSettle();
    expect(chat, findsOneWidget);
    expect(find.byType(MobileProductionCanvasPage), findsNothing);
    expect(
      tester
          .widget<MobileAiSessionScaffold>(find.byType(MobileAiSessionScaffold))
          .currentSessionId,
      scaffold.currentSessionId,
    );
    expect(
      tester.widget<ChatAttachmentInput>(input).controller,
      same(composer),
    );
    expect(composer.value, before);
    expect(composer.snapshot().attachments.values.single.name, 'scene.txt');
    expect(find.byTooltip(node.title), findsOneWidget);
    await tester.tap(find.byTooltip('Open canvas'));
    tester.view.physicalSize = const Size(640, 320);
    await tester.pumpAndSettle();
    final board = find.byType(flow.NodeFlowEditor<String, String>);
    final graph = tester
        .widget<flow.NodeFlowEditor<String, String>>(board)
        .controller;
    final note = graph.getNode(node.id)!;
    await tester.tapAt(
      tester.getTopLeft(board) +
          graph.viewport
              .toScreen(
                flow.GraphPosition(note.position.value + const Offset(14, 14)),
              )
              .offset,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add to chat'));
    await tester.pumpAndSettle();
    expect(find.byTooltip(node.title), findsOneWidget);
    expect(composer.value, before);
    await tester.tap(find.byTooltip('Open canvas'));
    tester.view.physicalSize = const Size(800, 380);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Add node'));
    await tester.pumpAndSettle();
    final addEditing = find.widgetWithText(ListTile, 'Editing');
    await tester.scrollUntilVisible(addEditing, 160, scrollable: menu);
    await tester.pumpAndSettle();
    await tester.tap(addEditing);
    await tester.pumpAndSettle();
    expect(find.byType(EditingRegion), findsOneWidget);
    final editing = await db.select(db.videoEditings).getSingle();
    expect(editing.document.clips, isEmpty);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('mobile episode opens a saved timeline and persists a split', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppDatabase.forTest(NativeDatabase.memory());
    final db = NovelContentDatabase.forTest(NativeDatabase.memory());
    addTearDown(app.close);
    addTearDown(db.close);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    final temporary = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('mobile-editing-'),
    ))!;
    messenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => temporary.path,
    );
    addTearDown(() async {
      messenger.setMockMethodCallHandler(pathProvider, null);
      await temporary.delete(recursive: true);
    });
    await tester.runAsync(() => RevericPaths.initialize());

    const path = 'memory:mobile_editing';
    final work = _novel(
      id: 'screenplay',
      title: 'Phone screenplay',
      kind: contentKindScreenplay,
      path: path,
    );
    await app.into(app.novels).insert(work.toCompanion(true));
    final episode = await ScreenplayService(db).createInitialStructure();
    final service = ProductionCanvasService(
      StoryboardService(db),
      MediaLibraryService(app, MediaService(FfmpegRunner()), temporary),
      work.id,
    );
    final canvas = await service.ensureCanvas(episode.episodeId);
    final node = await service.addEditing(canvas.id, title: 'Opening sequence');
    final current = await service.requireEditingNode(node.id);
    await db.editingDao.save(
      current.id,
      expectedRevision: current.revision,
      document: current.document.copyWith(
        clips: [
          const EditingClip(
            id: 'opening-card',
            trackId: 'T1',
            name: 'Opening card',
            startFrame: 0,
            durationFrames: 48,
            content: EditingTextContent(text: 'A cold open'),
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(app),
          novelContentDatabaseProvider(path).overrideWithValue(db),
        ],
        child: _wrap(MobileScreenplayEditorPage(novel: work)),
      ),
    );
    await tester.pumpAndSettle();
    final tabs = find.byType(MobileSectionChips);
    final videoTab = find.descendant(of: tabs, matching: find.text('Video'));
    await tester.scrollUntilVisible(
      videoTab,
      160,
      scrollable: find.descendant(of: tabs, matching: find.byType(Scrollable)),
    );
    await tester.tap(videoTab);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Production Canvas'));
    tester.view.physicalSize = const Size(800, 380);
    await tester.pumpAndSettle();
    final project = find.byType(ProductionEditingNode);
    await tester.tap(project);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(project);
    await tester.pumpAndSettle();
    final clip = find.byKey(const ValueKey('opening-card'));
    await tester.ensureVisible(clip);
    await tester.tap(clip);
    final ruler = find.byKey(const ValueKey('editing-timeline-ruler'));
    final framePx = tester.widget<EditingTimelineClip>(clip).framePx;
    await tester.ensureVisible(ruler);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getTopLeft(ruler) + Offset(framePx * 24, 17));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Split'));
    await tester.pumpAndSettle();
    final saved = await db.select(db.videoEditings).getSingle();
    expect(saved.id, current.id);
    expect(saved.document.clips.map((clip) => clip.durationFrames), [24, 24]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('work tabs show only their own kind and open workspaces', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final appDb = AppDatabase.forTest(NativeDatabase.memory());
    final contentDb = NovelContentDatabase.forTest(NativeDatabase.memory());
    final service = ScreenplayService(contentDb);
    final initial = await service.createInitialStructure();
    final root = (await contentDb.screenplayDao.getRoot())!;
    await service.createScene(
      screenplayId: root.id,
      episodeId: initial.episodeId,
    );
    const path = 'memory:library_screenplay';
    final script = _novel(
      id: 'script',
      title: 'Screenplay example',
      kind: contentKindScreenplay,
      path: path,
    );
    final novel = _novel(tags: ['Novel tag']);
    final canvas = _novel(
      id: 'canvas',
      title: 'Canvas example',
      kind: contentKindCanvas,
    );
    // 书架按集合取作品，集合结果来自数据库，作品和默认集合都得真的落库。
    for (final work in [novel, script, canvas]) {
      await appDb.into(appDb.novels).insert(work.toCompanion(true));
    }
    await seedCollections(
      appDb,
      names: {
        'all': 'All',
        'in_progress': 'In progress',
        'finished': 'Finished',
      },
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          novelContentDatabaseProvider(path).overrideWithValue(contentDb),
          novelsProvider(
            localSource,
          ).overrideWith((ref) => Stream.value([novel, script, canvas])),
          guideTourAutoTriggerProvider.overrideWithValue(false),
        ],
        child: _wrap(const MobileApp()),
      ),
    );
    await tester.pumpAndSettle();

    Finder tab(String label) => find.descendant(
      of: find.byType(MobileTabBar),
      matching: find.text(label),
    );
    Finder subTab(String kind) =>
        find.byKey(ValueKey('mobile_works_tab_$kind'));

    // 移动端默认落在创作首页，底部 4 个 Tab 中点「Works」切入作品页（默认落在小说子 Tab）。
    expect(tab('Home'), findsOneWidget);
    expect(tab('Works'), findsOneWidget);
    await tester.tap(tab('Works'));
    await tester.pumpAndSettle();
    expect(_inGrid('Canvas example'), findsNothing);
    // 小说页里没有剧本。
    expect(_inGrid('Compact test novel'), findsWidgets);
    expect(find.byType(MobileScreenplayMetaLabel), findsNothing);

    await tester.tap(subTab(contentKindCanvas));
    await tester.pumpAndSettle();
    expect(_inGrid('Canvas example'), findsOneWidget);
    expect(_inGrid('Compact test novel'), findsNothing);
    expect(_inGrid('Screenplay example'), findsNothing);
    expect(find.byTooltip('New canvas'), findsOneWidget);
    await tester.tap(_inGrid('Canvas example'));
    await tester.pumpAndSettle();
    // 这个测试作品未分配内容库，不得开启无法发送的会话。
    expect(find.text('Could not open this workspace.'), findsOneWidget);
    expect(find.byType(MobileNovelChatPage), findsNothing);
    expect(find.byType(MobileTabBar), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(_inGrid('Canvas example'), findsOneWidget);

    await tester.tap(subTab(contentKindScreenplay));
    await tester.pumpAndSettle();
    expect(_inGrid('Compact test novel'), findsNothing);
    expect(_inGrid('Canvas example'), findsNothing);
    expect(find.byType(MobileScreenplayMetaLabel), findsOneWidget);
    expect(find.text('1 eps · 1 scenes'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'absent');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byType(MobileScreenplayMetaLabel), findsNothing);
    // 书架非空只是被筛空：提示无匹配并可一键清除，而不是「还没有剧本」。
    expect(find.text('No screenplays yet'), findsNothing);
    expect(find.text('No matching works'), findsOneWidget);
    await tester.tap(find.text('Clear filters'));
    await tester.pumpAndSettle();
    expect(find.text('absent'), findsNothing);
    expect(find.byType(MobileScreenplayMetaLabel), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.longPress(find.byType(MobileScreenplayMetaLabel));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    expect(find.byType(NovelExportForm), findsOneWidget);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Script'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MobileScreenplayMetaLabel));
    await tester.pumpAndSettle();
    expect(find.byType(MobileScreenplayEditorPage), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await contentDb.close();
    await appDb.close();
  });

  testWidgets(
    'novel and screenplay pages keep resume, drafts and create apart',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      final works = [
        _novel(id: 'draft', title: 'Draft work', draft: true),
        for (var i = 0; i < 4; i++) _novel(id: 'novel_$i', title: 'Novel $i'),
        for (var i = 0; i < 4; i++)
          _novel(
            id: 'script_$i',
            title: 'Screenplay $i',
            kind: contentKindScreenplay,
          ),
      ];
      for (final work in works) {
        await db.into(db.novels).insert(work.toCompanion(true));
      }
      await seedCollections(
        db,
        names: {
          'all': 'All',
          'in_progress': 'In progress',
          'finished': 'Finished',
        },
      );
      Future<void> pumpPage(String contentKind) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              novelsProvider(
                localSource,
              ).overrideWith((ref) => Stream.value(works)),
            ],
            child: _wrap(
              MobileLibraryPage(
                key: ValueKey(contentKind),
                contentKind: contentKind,
              ),
              theme: RevericThemeData.revericDark,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pumpPage(contentKindNovel);
      await _capture(tester, 'novels');
      // 继续写、最近和网格都只有小说；小说草稿挂在小说页。
      expect(find.textContaining('Screenplay '), findsNothing);
      expect(_inGrid('Novel 0'), findsWidgets);
      expect(find.byTooltip('Drafts'), findsOneWidget);

      await tester.tap(find.byTooltip('New').first);
      await tester.pumpAndSettle();
      expect(find.text('Quick Start'), findsNothing);
      expect(find.text('Import TXT'), findsOneWidget);
      expect(find.text('Distill Novel'), findsOneWidget);
      Navigator.of(tester.element(find.text('Distill Novel'))).pop();
      await tester.pumpAndSettle();

      await pumpPage(contentKindScreenplay);
      await _capture(tester, 'screenplays');
      expect(find.textContaining('Novel '), findsNothing);
      expect(_inGrid('Screenplay 0'), findsWidgets);
      expect(find.byTooltip('Drafts'), findsNothing);

      // 剧本页没有快速开书，只有新建和导入剧本；新建进剧本表单，类型不可切换。
      await tester.tap(find.byTooltip('New').first);
      await tester.pumpAndSettle();
      expect(find.text('Quick Start'), findsNothing);
      expect(find.text('Import TXT'), findsNothing);
      expect(find.text('Distill Novel'), findsNothing);
      expect(find.text('Import Screenplay'), findsOneWidget);
      await tester.tap(find.text('New Screenplay'));
      await tester.pumpAndSettle();
      expect(find.byType(MobileNovelCreatePage), findsOneWidget);
      expect(find.text('New Screenplay'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}

/// 继续写和最近也会列出作品，断言只看作品网格。
Finder _inGrid(String title) =>
    find.descendant(of: find.byType(SliverGrid), matching: find.text(title));

Novel _novel({
  int wordCount = 0,
  String id = 'novel_test',
  String title = 'Compact test novel',
  String kind = contentKindNovel,
  String? path,
  List<String> tags = const [],
  bool draft = false,
}) {
  final now = DateTime(2026);
  return Novel(
    id: id,
    title: title,
    authorName: '',
    description: '',
    status: contentStatusInProgress,
    type: novelTypeOriginal,
    contentKind: kind,
    contentDatabasePath: path,
    wordCount: wordCount,
    draft: draft,
    category: '',
    tags: tags,
    createdAt: now,
    updatedAt: now,
    deletedAt: notDeletedSentinel,
  );
}

Widget _wrap(
  Widget child, {
  Locale locale = const Locale('en'),
  RevericThemeData theme = RevericThemeData.reveric,
}) {
  final mobileTheme = theme.copyWith(typography: RevericTypography.mobile);
  return EasyLocalization(
    supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
    path: 'assets/translations',
    assetLoader: const MergingAssetLoader(),
    fallbackLocale: const Locale('en'),
    startLocale: locale,
    child: Builder(
      builder: (context) {
        return RevericTheme(
          data: mobileTheme,
          child: MaterialApp(
            localizationsDelegates: context.revericLocalizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            theme: mobileTheme.toThemeData().copyWith(
              platform: TargetPlatform.iOS,
            ),
            home: RepaintBoundary(
              key: const ValueKey('library-capture'),
              child: Scaffold(body: child),
            ),
          ),
        );
      },
    ),
  );
}

Future<void> _capture(WidgetTester tester, String name) async {
  final directory = Platform.environment['LIBRARY_SCREENSHOT_DIR'];
  if (directory == null) {
    return;
  }
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('library-capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(directory).create(recursive: true);
    await File(
      '$directory/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
