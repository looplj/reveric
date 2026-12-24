// 职责: 验证移动剧本概览、只读浏览、切换季集与聊天上下文。
// 关联文件:
//   lib/mobile/pages/workspace_editor_page.dart
//   lib/mobile/features/screenplay/editor_page.dart
//   lib/mobile/features/screenplay/episode_reading.dart
//   lib/mobile/features/screenplay/overview.dart
//   lib/mobile/features/screenplay/overview_cards.dart
//   lib/mobile/features/screenplay/episode_card.dart
//   lib/shared/providers/screenplay_providers.dart
// 遵循的 Rules:
//   .agents/rules/testing.md
//   .agents/rules/i18n.md

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/mobile/features/reading/work_references.dart';
import 'package:reveric/mobile/features/screenplay/overview.dart';
import 'package:reveric/mobile/features/screenplay/script_page.dart';
import 'package:reveric/mobile/features/screenplay/assistant_bar.dart';
import 'package:reveric/shared/providers/work_resume.dart';
import 'package:reveric/shared/providers/remote_reading.dart';
import 'package:reveric/shared/providers/settings_providers.dart'
    show appSettingsDatabaseProvider;
import 'package:reveric/mobile/features/screenplay/scene_card.dart';
import 'package:reveric/mobile/features/screenplay/production_entry.dart';
import 'package:reveric/mobile/widgets/workspace_header.dart';
import 'package:reveric/mobile/features/screenplay/support.dart';
import 'package:reveric/mobile/features/screenplay/editor_page.dart';
import 'package:reveric/mobile/widgets/section_chips.dart';
import 'package:reveric/mobile/pages/workspace_editor_page.dart';
import 'package:reveric/mobile/features/production/workspace_page.dart';
import 'package:reveric/mobile/features/production/asset_library_page.dart';
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/services/production/asset_queries.dart';
import 'package:reveric/shared/widgets/production/asset_picker_grid.dart';
import 'package:reveric/shared/providers/remote_production.dart';
import 'package:reveric/mobile/pages/novel_chat_page.dart';
import 'package:reveric/shared/models/novel_workspace.dart';
import 'package:reveric/shared/providers/screenplay_workspace_state_provider.dart';
import 'package:reveric/shared/providers/screenplay_providers.dart';
import 'package:reveric/shared/widgets/md/reveric_markdown_editor.dart';
import 'package:reveric/shared/widgets/screenplay/readonly_element.dart';
import 'package:reveric/shared/widgets/screenplay/scene_properties_form.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/content_status.dart';
import 'package:reveric/shared/models/novel_type.dart';
import 'package:reveric/shared/models/screenplay.dart';
import 'package:reveric/shared/models/screenplay_element.dart';
import 'package:reveric/shared/providers/maps_providers.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/widgets/collections/cover.dart';
import 'package:reveric/shared/widgets/screenplay/inline_stat.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';

void main() {
  setUp(() => rootBundle.clear());
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  const work = (source: (sourceId: 'pc'), workId: 'screenplay_1');
  testWidgets(
    'read-only screenplay shares editor navigation without using local state',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      final assets = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(assets.close);
      final dao = db.screenplayDao;
      final service = ScreenplayService(db, novelId: work.workId);
      final first = await service.createInitialStructure();
      final root = (await dao.getRoot())!;
      final second = await service.createSeason(
        screenplayId: root.id,
        title: 'Storm',
      );
      final finale = await service.createEpisode(
        seasonId: second.seasonId,
        title: 'Finale',
      );
      await service.updateEpisodeOutline(
        episodeId: finale,
        outline: 'The crew decides.',
      );
      await db
          .into(db.characterProfiles)
          .insert(
            CharacterProfilesCompanion.insert(id: 'captain', name: 'Mira'),
          );
      await db
          .into(db.locations)
          .insert(LocationsCompanion.insert(id: 'port', name: 'East pier'));
      for (final (episode, action) in [
        (first.episodeId, 'First dock'),
        (second.episodeId, 'The crossing'),
        (finale, 'Safe harbour'),
      ]) {
        final scene = await service.createScene(
          screenplayId: root.id,
          episodeId: episode,
          title: 'Dock',
          locationId: episode == second.episodeId ? 'port' : null,
          synopsis: 'Synopsis of $action',
        );
        await service.writeElements(
          sceneId: scene,
          elements: [
            if (episode == second.episodeId)
              const ScreenplayElement(
                type: ScreenplayElementType.character,
                characterId: 'captain',
              ),
            ScreenplayElement(type: ScreenplayElementType.action, text: action),
          ],
        );
      }
      final resumeScene = (await dao.watchScenes(first.episodeId).first).single;
      final novel = _screenplay(null);
      final observer = _RouteObserver();
      final loaded = <String>[];
      final detailRequests = <String>[];
      final stats = StreamController<ScreenplayOverview>.broadcast();
      addTearDown(stats.close);
      final container = ProviderContainer(
        overrides: [
          novelProvider(work).overrideWith((_) => Stream.value(novel)),
          appSettingsDatabaseProvider.overrideWithValue(assets),
          remoteSceneDetailsProvider.overrideWith((_, target) async {
            expect(target.work, work);
            detailRequests.add(target.sceneId);
            final scene = await dao.getScene(target.sceneId);
            if (scene == null) {
              return null;
            }
            return (
              episodeId: scene.episodeId,
              cast: ['Mira'],
              events: [
                {
                  'title': 'Crew',
                  'summary': 'A landing',
                  'state_change': 'At rest',
                },
              ],
            );
          }),
          screenplayResumeProvider(work).overrideWith(
            (_) => Stream.value((
              seasonNumber: 1,
              episodeId: first.episodeId,
              episodeNumber: 1,
              episodeTitle: '',
              scene: resumeScene,
              excerpt: 'First dock',
            )),
          ),
          remoteSceneHeadersProvider((
            work: work,
            episodeId: finale,
          )).overrideWith((_) => dao.watchScenes(finale)),
          assetQueriesProvider(
            work.source,
          ).overrideWithValue(LocalAssetQueries(assets, source: work.source)),
          screenplayRootProvider(work).overrideWith((_) => dao.watchRoot()),
          characterProfilesProvider(
            work,
          ).overrideWith((_) => db.characterProfileDao.watchAll()),
          locationsProvider(
            work,
          ).overrideWith((_) => db.locationDao.watchAll()),
          screenplaySeasonsProvider(
            work,
            root.id,
          ).overrideWith((_) => dao.watchSeasons(root.id)),
          screenplayEpisodesOfScreenplayProvider(
            work,
            root.id,
          ).overrideWith((_) => dao.watchEpisodesOfScreenplay(root.id)),
          screenplayScenesOfScreenplayProvider(
            work,
            root.id,
          ).overrideWith((_) => dao.watchScenesOfScreenplay(root.id)),
          screenplayOverviewProvider(
            work,
            root.id,
          ).overrideWith((_) => stats.stream),
          remoteStoryboardShotsProvider((
            work: work,
            episodeId: finale,
          )).overrideWith((_) => Stream.value(const [])),
          productionEpisodeCanvasProvider((
            work: work,
            episodeId: finale,
          )).overrideWith((_) => Stream.value(null)),
          screenplayEpisodeScriptPreviewProvider.overrideWith((_, args) {
            expect(args.$1, work);
            loaded.add(args.$2);
            return dao.watchEpisodeScriptPreview(args.$2);
          }),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: _wrap(
            MobileWorkspaceEditorPage(novel: novel, source: work.source),
            observer: observer,
          ),
        ),
      );
      // 根记录、季和集逐次加载，等概览真正订阅统计后再发事件。
      for (var frame = 0; frame < 10 && !stats.hasListener; frame++) {
        await tester.pump();
      }
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('Logline'), findsOneWidget);
      expect(
        find.widgetWithText(MobileScreenplayCard, 'Episode 2 · Finale'),
        findsOneWidget,
      );
      stats.addError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(find.text('Failed to load'), findsOneWidget);
      expect(find.text('Logline'), findsOneWidget);
      expect(
        find.widgetWithText(MobileScreenplayCard, 'Episode 2 · Finale'),
        findsOneWidget,
      );
      stats.add(await dao.getOverview(root.id));
      await tester.pumpAndSettle();
      expect(find.byType(ScreenplayInlineStat), findsWidgets);
      stats.addError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(find.text('Failed to load'), findsNothing);
      expect(find.byType(ScreenplayInlineStat), findsWidgets);
      expect(find.byType(MobileScreenplayEditorPage), findsOneWidget);
      expect(find.byType(MobileScreenplayOverview), findsOneWidget);
      // 继续写作卡片占据视口后，末集滚入视口前不会挂载。
      expect(
        tester
            .widget<MobileScreenplayOverview>(
              find.byType(MobileScreenplayOverview),
            )
            .episodes
            .map((e) => e.id),
        unorderedEquals([first.episodeId, second.episodeId, finale]),
      );
      expect(find.text('Keep writing'), findsOneWidget);
      expect(find.text('First dock'), findsOneWidget);
      expect(find.byTooltip('Asset Library'), findsNothing);
      expect(find.text('Read Only'), findsOneWidget);
      expect(find.text('Logline'), findsOneWidget);
      expect(loaded, isEmpty);
      Future<void> tap(String text) async {
        await tester.tap(find.text(text).first);
        await tester.pumpAndSettle();
      }

      Future<void> selectTab(String label) async {
        final tabs = find.byType(MobileSectionChips).first;
        final tab = find.descendant(of: tabs, matching: find.text(label));
        await tester.scrollUntilVisible(
          tab,
          label == 'Characters' ? -100 : 100,
          scrollable: find.descendant(
            of: tabs,
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(tab);
        await tester.pumpAndSettle();
      }

      Future<void> picker() async {
        await tester.tap(
          find.descendant(
            of: find.byType(MobileWorkspaceHeader),
            matching: find.text('Night Boat'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(Dismissible), findsNothing);
        expect(find.text('Add season'), findsNothing);
      }

      await tap('Keep writing');
      expect(find.byType(MobileScreenplayScriptPage), findsOneWidget);
      expect(find.byType(MobileScreenplayAssistantBar), findsOneWidget);
      expect(find.text('First dock'), findsOneWidget);
      expect(container.read(characterProfilesProvider(work).exists), isFalse);
      expect(container.read(locationsProvider(work).exists), isFalse);
      await picker();
      await tap('Season 1');
      await tap('Season 2 · Storm');
      await tap('Episode 1');
      expect(find.text('The crossing'), findsOneWidget);
      expect(find.textContaining('Mira', findRichText: true), findsWidgets);
      expect(
        find.textContaining('East pier', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('First dock'), findsNothing);
      await picker();
      await tap('Episode 2 · Finale');
      expect(find.text('Safe harbour'), findsOneWidget);
      expect(container.read(characterProfilesProvider(work).exists), isFalse);
      expect(container.read(locationsProvider(work).exists), isFalse);
      expect(find.byType(ScreenplayReadonlyElement), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      await selectTab('Scenes');
      expect(find.byType(MobileScreenplaySceneCard), findsOneWidget);
      expect(find.text('Synopsis of Safe harbour'), findsOneWidget);
      expect(detailRequests, isEmpty);
      await tap('Synopsis of Safe harbour');
      expect(detailRequests, hasLength(1));
      expect(find.text('Mira'), findsOneWidget);
      expect(find.textContaining('A landing'), findsOneWidget);
      expect(find.textContaining('At rest'), findsOneWidget);
      expect(find.text('Scene properties'), findsOneWidget);
      expect(find.byType(ScenePropertiesForm), findsOneWidget);
      expect(find.text('Safe harbour'), findsNothing);
      expect(find.text('Save'), findsNothing);
      final fields = tester.widgetList<EditableText>(find.byType(EditableText));
      expect(fields, isNotEmpty);
      expect(fields.every((field) => field.readOnly), isTrue);
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Script'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MobileScreenplayScriptPage), findsOneWidget);
      expect(find.text('Safe harbour'), findsOneWidget);
      expect(loaded, [first.episodeId, second.episodeId, finale, finale]);
      await selectTab('Characters');
      final references = tester.widget<MobileWorkReferences>(
        find.byType(MobileWorkReferences),
      );
      expect(references.work, work);
      expect(references.actions, isNull);
      await selectTab('Video');
      expect(find.byType(MobileEpisodeProductionEntry), findsOneWidget);
      expect(find.text('0/0 adopted'), findsOneWidget);
      await selectTab('Asset Library');
      expect(find.byType(MobileAssetLibraryView), findsOneWidget);
      final grid = tester.widget<AssetPickerGrid>(find.byType(AssetPickerGrid));
      expect(grid.source, work.source);
      expect(grid.filter.novelId, work.workId);
      expect(grid.filter.includeShared, isTrue);
      expect(find.text('No matching media'), findsOneWidget);
      await selectTab('Outline');
      expect(
        tester
            .widget<RevericMarkdownPreview>(find.byType(RevericMarkdownPreview))
            .data,
        'The crew decides.',
      );
      await tester.tap(find.byTooltip('Open Production Canvas'));
      await tester.pumpAndSettle();
      final workspace = find.byType(MobileProductionWorkspacePage);
      final opened = tester.widget<MobileProductionWorkspacePage>(workspace);
      expect(opened.work, work);
      expect(opened.episodeId, finale);
      await tester.tap(find.byTooltip('Storyboard'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('View source'));
      await tester.pumpAndSettle();
      expect(workspace, findsNothing);
      expect(find.byType(MobileScreenplayScriptPage), findsOneWidget);
      expect(find.text('Safe harbour'), findsOneWidget);
      await selectTab('Outline');
      // 关系证据只有场次 ID；跨季定位到第二场，不能悄悄打开首集或第一场。
      final target = await service.createScene(
        screenplayId: root.id,
        episodeId: finale,
        title: 'After the storm',
      );
      await service.writeElements(
        sceneId: target,
        elements: [
          const ScreenplayElement(
            type: ScreenplayElementType.action,
            text: 'Land ahead',
          ),
        ],
      );
      final editor = tester.element(find.byType(MobileScreenplayEditorPage));
      unawaited(openRemoteScreenplay(editor, work, sceneId: target));
      await tester.pumpAndSettle();
      expect(find.text('Land ahead').hitTestable(), findsOneWidget);
      expect(detailRequests.last, target);
      await tester.tap(
        find.textContaining('2、', findRichText: true).hitTestable().first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Scene properties'), findsOneWidget);
      expect(detailRequests.where((id) => id == target), hasLength(1));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Safe harbour').hitTestable(), findsNothing);
      expect(find.byType(EditableText), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('AI Assistant'));
      final chat =
          observer.latest!.builder(
                tester.element(find.byType(MobileScreenplayEditorPage)),
              )
              as MobileNovelChatPage;
      expect(chat.work, work);
      expect(chat.currentSeasonId, second.seasonId);
      expect(chat.currentEpisodeId, finale);
      expect(chat.hasMultipleSeasons, isTrue);
      expect(chat.workspaceSection, NovelWorkspaceSection.screenplay_outline);
      expect(container.read(appDatabaseProvider.exists), isFalse);
      expect(container.read(screenplayCommandsProvider(work).exists), isFalse);
      expect(
        container.read(screenplayWorkspaceStateControllerProvider(work).exists),
        isFalse,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  testWidgets(
    'empty remote screenplay can open chat without a content database',
    (tester) async {
      final novel = _screenplay(null);
      final observer = _RouteObserver();
      final works = StreamController<Novel?>.broadcast();
      addTearDown(works.close);
      final container = ProviderContainer(
        overrides: [
          novelProvider(work).overrideWith((_) => works.stream),
          screenplayRootProvider(work).overrideWith((_) => Stream.value(null)),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: _wrap(
            MobileWorkspaceEditorPage(novel: novel, source: work.source),
            observer: observer,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(MobileScreenplayEditorPage), findsOneWidget);
      expect(find.byType(MobileSectionChips), findsNothing);
      works.addError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(find.text('Failed to load'), findsOneWidget);
      expect(find.byType(MobileSectionChips), findsNothing);
      works.add(novel);
      await tester.pumpAndSettle();
      expect(find.byType(MobileSectionChips), findsOneWidget);
      expect(find.text(novel.description), findsOneWidget);
      expect(
        tester
            .widget<CollectionWorkCover>(find.byType(CollectionWorkCover))
            .source,
        work.source,
      );
      expect(find.byType(ScreenplayInlineStat), findsNothing);
      expect(find.text('No scenes yet'), findsNothing);
      await tester.tap(find.byTooltip('AI Assistant'));
      final chat =
          observer.latest!.builder(
                tester.element(find.byType(MobileScreenplayEditorPage)),
              )
              as MobileNovelChatPage;
      expect(chat.work, work);
      expect(chat.currentEpisodeId, isNull);
      expect(container.read(appDatabaseProvider.exists), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  testWidgets('continue card quotes the current scene and board counts '
      'finals and adopted storyboard items', (tester) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final appDb = AppDatabase.forTest(NativeDatabase.memory());
    final contentDb = NovelContentDatabase.forTest(NativeDatabase.memory());
    final service = ScreenplayService(contentDb, novelId: 'screenplay_1');
    final initial = await service.createInitialStructure();
    final root = (await contentDb.screenplayDao.getRoot())!;
    await service.updateEpisode(
      episodeId: initial.episodeId,
      title: const Optional.present('Boarding'),
    );
    await service.createEpisode(seasonId: initial.seasonId, title: 'Fog');
    final sceneIds = <String>[];
    for (final (title, stage) in [
      ('Dock', screenplayStageFinal),
      ('Cabin', screenplayStageFinal),
      ('Hidden box', screenplayStageDraft),
    ]) {
      sceneIds.add(
        await service.createScene(
          screenplayId: root.id,
          episodeId: initial.episodeId,
          title: title,
          stage: stage,
        ),
      );
    }
    await service.writeElements(
      sceneId: sceneIds.first,
      elements: const [
        ScreenplayElement(
          type: ScreenplayElementType.action,
          text: 'He slides the box under the bench.',
        ),
        ScreenplayElement(
          type: ScreenplayElementType.action,
          text: 'The lamp gutters; nobody moves.',
        ),
      ],
    );
    final storyboard = StoryboardService(contentDb);
    await storyboard.create(sceneIds.first);
    await storyboard.create(sceneIds.first);
    const databasePath = 'memory:mobile_screenplay_overview';
    final novel = _screenplay(databasePath);
    await appDb.into(appDb.novels).insert(novel.toCompanion(true));
    addTearDown(() async {
      await contentDb.close();
      await appDb.close();
    });
    final boundary = GlobalKey();

    await tester.pumpWidget(
      _wrap(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(appDb),
            novelContentDatabaseProvider(
              databasePath,
            ).overrideWithValue(contentDb),
          ],
          child: RepaintBoundary(
            key: boundary,
            child: MobileScreenplayEditorPage(novel: novel),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    if (Platform.environment['OVERVIEW_SCREENSHOTS'] != null) {
      await tester.runAsync(() async {
        final image =
            await (boundary.currentContext!.findRenderObject()
                    as RenderRepaintBoundary)
                .toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '/tmp/screenplay-overview-mobile.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    expect(find.text('Logline'), findsOneWidget);
    expect(
      find.text('Six strangers, one boat, three days of fog.'),
      findsOneWidget,
    );
    // 工作区默认选中本集第一场 → 继续写作落在这一场，并引它的最后一句。
    expect(find.text('The lamp gutters; nobody moves.'), findsOneWidget);
    expect(find.text('Final 2/3'), findsOneWidget);
    expect(find.text('Storyboard 0/2'), findsOneWidget);
    expect(find.text('Episode 2 · Fog'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}

Novel _screenplay(String? databasePath) {
  final now = DateTime(2026);
  return Novel(
    id: 'screenplay_1',
    title: 'Night Boat',
    authorName: '',
    description: 'Six strangers, one boat, three days of fog.',
    status: contentStatusInProgress,
    type: novelTypeOriginal,
    contentKind: contentKindScreenplay,
    contentDatabasePath: databasePath,
    wordCount: 0,
    draft: false,
    category: '',
    tags: const [],
    createdAt: now,
    updatedAt: now,
    deletedAt: notDeletedSentinel,
  );
}

class _RouteObserver extends NavigatorObserver {
  MaterialPageRoute<void>? latest;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is MaterialPageRoute<void>) {
      latest = route;
    }
  }
}

Widget _wrap(Widget child, {NavigatorObserver? observer}) {
  if (child is ProviderScope) {
    return ProviderScope(overrides: child.overrides, child: _wrap(child.child));
  }
  return EasyLocalization(
    supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
    path: 'assets/translations',
    assetLoader: const MergingAssetLoader(),
    fallbackLocale: const Locale('en'),
    startLocale: const Locale('en'),
    child: Builder(
      builder: (context) => RevericTheme(
        data: RevericThemeData.reveric,
        child: MaterialApp(
          navigatorObservers: [?observer],
          localizationsDelegates: context.revericLocalizationDelegates,
          supportedLocales: context.supportedLocales,
          locale: context.locale,
          theme: RevericThemeData.reveric.toThemeData(),
          home: child,
        ),
      ),
    ),
  );
}
