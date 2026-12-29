// 职责: 验证移动端书架、阅读与聊天的来源传递和紧凑视口布局。
// 关联文件:
//   lib/mobile/pages/library_page.dart
//   lib/mobile/features/reading/reading_page.dart
//   lib/mobile/widgets/tab_bar.dart
//   lib/shared/models/chapter.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
//   assets/translations/en/mobile.json
//   assets/translations/zh-CN/mobile.json
//   assets/translations/en/reading.json
//   assets/translations/zh-CN/reading.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md

import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:reveric/mobile/widgets/mobile_ai_session_app_bar.dart';
import 'package:reveric/mobile/widgets/chat_composer.dart';
import 'package:reveric/mobile/widgets/relation_panel.dart';
import 'package:reveric/shared/entity_graph/providers.dart';
import 'package:reveric/shared/providers/relation_providers.dart';
import 'package:reveric/shared/services/entity_relations_service.dart';
import 'package:reveric/shared/models/ai_chat_models.dart';
import 'package:reveric/shared/models/novel_workspace.dart';
import 'package:reveric/shared/providers/ai_providers.dart'
    show AiChatSessionState, aiChatRuntimeProvider, aiChatSessionProvider;
import 'package:reveric/shared/providers/session_access.dart';
import 'package:reveric/shared/providers/session_tools.dart';
import 'package:reveric/shared/services/ai/session_commands.dart';
import 'package:reveric/shared/services/ai/session_history_actions.dart';
import 'package:reveric/shared/services/ai/session_history_queries.dart';
import 'package:reveric/shared/services/ai/session_queries.dart';
import 'package:reveric/shared/heuristic/chat_next_action.dart';
import 'package:reveric/shared/services/ai/session_tools.dart';
import 'package:reveric/mobile/pages/chapter_editor_page.dart';
import 'package:reveric/mobile/pages/novel_chat_page.dart';
import 'package:reveric/mobile/features/library/empty_work_sheet.dart';
import 'package:reveric/mobile/features/library/resume.dart';
import 'package:reveric/shared/providers/work_resume.dart';
import 'package:reveric/mobile/pages/works_page.dart';
import 'package:reveric/mobile/pages/workspace_editor_page.dart';
import 'package:reveric/mobile/features/production/canvas_page.dart';
import 'package:reveric/shared/providers/remote_access_providers.dart';
import 'package:reveric/shared/providers/remote_production.dart';
import 'package:reveric/shared/services/remote_access/client.dart';
import 'package:reveric/shared/services/remote_access/pairing.dart';
import 'package:reveric/mobile/providers/tab_providers.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/screenplay_providers.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/services/novel_commands.dart';
import 'package:reveric/shared/services/novel_collection_queries.dart';
import 'package:reveric/shared/services/novel_queries.dart';
import 'package:reveric/shared/providers/workspace_capabilities.dart';
import 'package:reveric/shared/services/initialization/collection_seeds.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/mobile/features/reading/reading_page.dart';
import 'package:reveric/mobile/pages/library_page.dart';
import 'package:reveric/mobile/widgets/novel_cover.dart';
import 'package:reveric/mobile/widgets/section_chips.dart';
import 'package:reveric/shared/database/novel_content_database.dart'
    show NovelContentDatabase, documentTypeLore;
import 'package:reveric/mobile/widgets/tab_bar.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/widgets/ai/chat/todo_panel.dart';
import '../../helpers/test_asset_loader.dart';
import 'package:reveric/shared/models/chapter.dart';
import 'package:reveric/shared/models/content_status.dart';
import 'package:reveric/shared/models/novel_type.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/novel_collection_providers.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import '../../helpers/todo_fixture.dart';

class _PairedOffice extends RemoteAccess {
  _PairedOffice([this.link = RemoteLink.online]);

  final RemoteLink link;

  @override
  RemoteState build() => RemoteState(
    peers: {
      'computer': PairedDevice(
        'computer',
        'Office',
        'token',
        platform: 'macos',
        addresses: [Uri.parse('ws://10.0.0.2:42761/remote')],
      ),
    },
    links: {'computer': link},
    online: {if (link == RemoteLink.online) 'computer'},
  );

  void unpair() => state = const RemoteState();
}

void main() {
  setUp(() => rootBundle.clear());
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets(
    'volume dialogs release the input after exit and edit only the name',
    (tester) async {
      const path = 'memory:volumes';
      final novel = _novel().copyWith(contentDatabasePath: const Value(path));
      final main = await _libraryDatabase(novel);
      final content = NovelContentDatabase.forTest(NativeDatabase.memory());
      addTearDown(main.close);
      addTearDown(content.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(main),
            appSettingsDatabaseProvider.overrideWithValue(main),
            novelContentDatabaseProvider(path).overrideWithValue(content),
          ],
          child: _wrap(MobileWorkspaceEditorPage(novel: novel)),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(
        find.descendant(
          of: find.byType(MobileSectionChips),
          matching: find.text('Chapters'),
        ),
      );
      await tap(find.byTooltip('New Chapter'));
      await tap(find.text('New Volume'));
      final field = find.byType(EditableText);
      await tester.enterText(field, '  Harbor  ');
      await tap(find.text('New'));
      expect(find.textContaining('Harbor'), findsOneWidget);
      await tap(find.byTooltip('More actions'));
      await tap(find.text('Rename Volume'));
      expect(tester.widget<EditableText>(field).controller.text, 'Harbor');
      await tester.enterText(field, '  Departure  ');
      await tap(find.text('Rename'));
      expect(find.textContaining('Departure'), findsOneWidget);
      expect((await content.chapterDao.getAll()).single.title, 'Departure');
      await tap(find.byTooltip('More actions'));
      await tap(find.text('Rename Volume'));
      // 组词期间取消，退出动画中输入框仍会收到失焦通知。
      await tester.showKeyboard(field);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'gang',
          selection: TextSelection.collapsed(offset: 4),
          composing: TextRange(start: 0, end: 4),
        ),
      );
      await tester.pump();
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      await tap(find.text('Cancel'));
      expect(find.textContaining('Departure'), findsOneWidget);
      expect((await content.chapterDao.getAll()).single.title, 'Departure');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'switching shelves does not open or edit the local work with the same ID',
    (tester) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const remote = (sourceId: 'computer');
      final db = await _libraryDatabase(_novel());
      final computer = _ComputerShelf();
      addTearDown(db.close);

      final source = ValueNotifier(localSource);
      addTearDown(source.dispose);
      await tester.pumpWidget(
        _wrap(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              appSettingsDatabaseProvider.overrideWithValue(db),
              novelQueriesProvider(remote).overrideWithValue(computer),
              novelCollectionQueriesProvider(remote).overrideWithValue(
                _ComputerCollections(
                  computer,
                  await db.select(db.novelCollections).get(),
                ),
              ),
            ],
            child: ValueListenableBuilder(
              valueListenable: source,
              builder: (_, value, _) => MobileLibraryPage(
                contentKind: contentKindNovel,
                source: value,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('New'), findsWidgets);
      source.value = remote;
      await tester.pumpAndSettle();
      expect(find.byTooltip('New'), findsNothing);
      expect(find.text('Compact test novel'), findsNothing);
      final work = find.text('Computer novel').last;
      expect(work, findsOneWidget);
      await tester.longPress(work);
      await tester.tap(work);
      await tester.pumpAndSettle();
      expect(work, findsOneWidget);
      expect(find.text('Delete'), findsNothing);
      expect(find.text('Export'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('the three shelves open and create on the selected device', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 750);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const computer = (sourceId: 'computer');
    final local = await _libraryDatabase(_novel());
    const work = (source: computer, workId: 'novel_test');
    const board = (source: computer, workId: contentKindCanvas);
    final desktop = _ComputerShelf();
    desktop.works['older'] = _novel(
      id: 'older',
      title: 'Older',
    ).copyWith(updatedAt: DateTime(2024));
    desktop.works['recent'] = _novel(
      id: 'recent',
      title: 'Recent novel',
    ).copyWith(updatedAt: DateTime(2025));
    final chat = _ComputerChat();
    const session = (work: work, sessionId: 'same-id');
    await local.aiChatSessionDao.upsert(
      id: session.sessionId,
      novelId: work.workId,
      title: 'Phone only',
    );
    final second = _chapter(
      id: 'second',
      title: 'Chapter two',
      content: 'Second text',
    );
    addTearDown(local.close);

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(local),
        appSettingsDatabaseProvider.overrideWithValue(local),
        remoteAccessProvider.overrideWith(_PairedOffice.new),
        workspaceCapabilitiesProvider(computer).overrideWithValue(
          const WorkspaceCapabilities(canOpen: true, canCreate: true),
        ),
        novelQueriesProvider(computer).overrideWithValue(desktop),
        for (final provider in [
          chapterResumeProvider,
          lastWrittenPreviewProvider,
        ])
          provider(work).overrideWith(
            (_) => Stream.value((
              id: second.id,
              number: 2,
              title: second.title,
              excerpt: '“Second text”',
            )),
          ),
        novelCollectionQueriesProvider(computer).overrideWithValue(
          _ComputerCollections(
            desktop,
            await local.select(local.novelCollections).get(),
          ),
        ),
        novelCommandsProvider(computer).overrideWithValue(desktop),
        mobileReadingModeProvider.overrideWithValue(
          MobileReadingMode.horizontal_page,
        ),
        characterProfilesProvider(work).overrideWith((_) => Stream.value([])),
        foreshadowingsProvider(work).overrideWith((_) => Stream.value([])),
        documentsProvider((
          work: work,
          type: documentTypeLore,
        )).overrideWith((_) => Stream.value([])),
        chapterTreeProvider(
          work,
        ).overrideWith((_) => Stream.value([_chapter(), second])),
        chapterContentByIdProvider((
          work: work,
          chapterId: 'chapter_test',
        )).overrideWith((_) => Stream.value(_chapter())),
        chapterByIdProvider((
          work: work,
          chapterId: 'second',
        )).overrideWith((_) => Stream.value(second)),
        chapterContentByIdProvider((
          work: work,
          chapterId: 'second',
        )).overrideWith((_) => Stream.value(second)),
        sessionCommandsProvider(work).overrideWithValue(chat),
        sessionHistoryActionsProvider(work).overrideWithValue(chat),
        sessionHistoryQueriesProvider(computer).overrideWithValue(chat),
        sessionQueriesProvider(work).overrideWithValue(chat),
        sessionToolsProvider(work).overrideWithValue(chat),
        screenplayRootProvider((
          source: computer,
          workId: contentKindScreenplay,
        )).overrideWith((_) => Stream.value(null)),
        sessionHistoryActionsProvider(board).overrideWithValue(chat),
        sessionToolsProvider(board).overrideWithValue(chat),
        productionEpisodeCanvasProvider((
          work: board,
          episodeId: '',
        )).overrideWith((_) => Stream.value(null)),
        for (final id in [contentKindNovel, contentKindScreenplay])
          novelProvider((
            source: computer,
            workId: id,
          )).overrideWith((_) => Stream.value(null)),
      ],
    );
    addTearDown(container.dispose);
    Set<String> watchedKinds(SourceRef source) => {
      for (final kind in contentKinds)
        if (container.read(collectionCountsProvider(source, kind).exists)) kind,
    };

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: _wrap(const MobileWorksPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(watchedKinds(localSource), {contentKindNovel});
    await container.read(appSettingsProvider.notifier).setUsername('River');
    await container
        .read(appSettingsProvider.notifier)
        .setAiAgentNextActionSuggestions(false);
    expect(container.read(aiAgentNextActionSuggestionsProvider), isFalse);
    await tester.pumpAndSettle();
    expect(find.textContaining(', River'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'filter');
    await tester.pumpAndSettle();
    container.read(mobileWorksKindProvider.notifier).set(contentKindScreenplay);
    await tester.pumpAndSettle();
    expect(watchedKinds(localSource), {
      contentKindNovel,
      contentKindScreenplay,
    });
    await tester.tap(
      find.byKey(const ValueKey('mobile_works_tab_$contentKindNovel')),
    );
    await tester.pumpAndSettle();
    expect(find.text('filter'), findsOneWidget);
    await tester.tap(find.text('This device'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Office'));
    await tester.pumpAndSettle();
    expect(watchedKinds(computer), {contentKindNovel});
    expect(find.textContaining(', River'), findsOneWidget);
    expect(find.text('filter'), findsNothing);
    expect(find.text('Compact test novel'), findsNothing);
    expect(find.text('Computer novel'), findsWidgets);
    Future<void> verifyWorkspace(String id) async {
      await tester.pumpAndSettle();
      final page = tester.widget<MobileWorkspaceEditorPage>(
        find.byType(MobileWorkspaceEditorPage),
      );
      expect(page.work, (source: computer, workId: id));
      if (id == contentKindCanvas) {
        final draft = find.descendant(
          of: find.byType(MobileChatComposer),
          matching: find.byType(EditableText),
        );
        await tester.enterText(draft, 'Keep this draft');
        await tester.pump();
        await tester.tap(find.byTooltip('Open canvas'));
        await tester.pumpAndSettle();
        final workspace = find.byType(MobileProductionCanvasPage);
        expect(
          tester.widget<MobileProductionCanvasPage>(workspace).work,
          board,
        );
        Navigator.of(tester.element(workspace)).pop();
        await tester.pumpAndSettle();
        expect(
          tester.widget<EditableText>(draft).controller.text,
          'Keep this draft',
        );
      }
      Navigator.of(
        tester.element(find.byType(MobileWorkspaceEditorPage)),
      ).pop();
      await tester.pumpAndSettle();
    }

    final resume = find.byType(MobileResumeCard);
    final recent = find.byType(MobileRecentStrip);
    expect(tester.widget<MobileResumeCard>(resume).work.id, work.workId);
    expect(find.text('“Second text”'), findsOneWidget);
    expect(tester.widget<MobileRecentStrip>(recent).works.map((n) => n.id), [
      'recent',
      'older',
    ]);
    for (final section in [resume, recent]) {
      final covers = find.descendant(
        of: section,
        matching: find.byType(MobileNovelCover),
      );
      expect(covers, findsWidgets);
      expect(
        tester.widgetList<MobileNovelCover>(covers).map((c) => c.source),
        everyElement(computer),
      );
    }
    await tester.tap(find.text('Continue writing'));
    await tester.pumpAndSettle();
    final chapterPage = find.byType(MobileChapterEditorPage);
    final resumed = tester.widget<MobileChapterEditorPage>(chapterPage);
    expect(resumed.source, computer);
    expect(resumed.novel.id, work.workId);
    expect(resumed.initialChapterId, second.id);
    expect(find.text('Second text'), findsOneWidget);
    Navigator.of(tester.element(chapterPage)).pop();
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: recent, matching: find.text('Recent novel')).last,
    );
    await verifyWorkspace('recent');
    await tester.enterText(find.byType(TextField).first, 'Computer');
    await tester.pumpAndSettle();
    expect(resume, findsNothing);
    expect(recent, findsNothing);
    await tester.longPress(find.text('Computer novel').last);
    await tester.pumpAndSettle();
    expect(find.text('Edit'), findsNothing);
    expect(find.text('Delete'), findsNothing);
    expect(find.text('Export'), findsNothing);
    await tester.tap(find.text('Read'));
    await tester.pumpAndSettle();
    final reader = find.byType(MobileReadingPage);
    expect(tester.widget<MobileReadingPage>(reader).work, work);
    expect(chapterPage, findsNothing);
    Navigator.of(tester.element(reader)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Computer novel').last);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Asset Library'), findsNothing);
    expect(
      tester.widget<MobileSectionChips>(find.byType(MobileSectionChips)).labels,
      isNot(contains('Asset Library')),
    );
    await tester.tap(
      find.descendant(
        of: find.byType(MobileSectionChips),
        matching: find.text('Chapters'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chapter two'));
    await tester.pumpAndSettle();
    expect(chapterPage, findsOneWidget);
    expect(find.byType(MobileReadingPage), findsNothing);
    expect(find.text('Second text'), findsOneWidget);
    await tester.tap(find.text('AI Assistant'));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byType(MobileChatComposer),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, 'Discuss chapter two');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    final (target, input) = chat.sent.single;
    expect(target.work, work);
    expect(target.sessionId, startsWith('__new__'));
    expect(input.draft.text, 'Discuss chapter two');
    expect(input.workspace.section, NovelWorkspaceSection.chapters);
    expect(input.workspace.chapterId, second.id);
    expect(input.workspace.chapterTitle, second.title);
    await tester.enterText(field, 'Next draft');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    expect(chat.sent, hasLength(1));
    chat.started.complete(SubmitStarted('turn', sessionId: session.sessionId));
    await tester.pumpAndSettle();
    expect(chat.transcripts, [session]);
    expect(
      tester
          .widget<MobileAiSessionScaffold>(find.byType(MobileAiSessionScaffold))
          .currentSessionId,
      session.sessionId,
    );
    expect(find.text('Reply from desktop', findRichText: true), findsOneWidget);
    await tester.tap(find.text('Chapter two'));
    await tester.pumpAndSettle();
    final linked = tester.widget<MobileChapterEditorPage>(chapterPage);
    expect(linked.source, computer);
    expect(linked.initialChapterId, second.id);
    Navigator.of(tester.element(chapterPage)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open recent novel'));
    await verifyWorkspace('recent');
    expect(tester.widget<EditableText>(field).controller.text, 'Next draft');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(chat.sent.last.$1, session);
    expect(chat.sent.last.$2.draft.text, 'Next draft');
    expect(find.text('Review the chapter'), findsOneWidget);
    await tester.tap(find.text('Use'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(field).controller.text,
      'Review the chapter',
    );
    expect(chat.sent, hasLength(2));
    await tester.enterText(field, '');
    await tester.pumpAndSettle();
    expect(find.text('Review the chapter'), findsOneWidget);
    expect(find.text('Use'), findsOneWidget);
    expect(find.text('Open recent novel'), findsOneWidget);
    expect(
      container.read(aiChatRuntimeProvider(session.sessionId).exists),
      isFalse,
    );
    expect(
      container.read(aiChatSessionProvider(session.sessionId).exists),
      isFalse,
    );
    expect(
      (await local.aiChatSessionDao.getById(session.sessionId))?.title,
      'Phone only',
    );
    Navigator.of(tester.element(field)).popUntil((route) => route.isFirst);
    await tester.pumpAndSettle();
    final visited = <String>{};
    for (final kind in [
      contentKindNovel,
      contentKindScreenplay,
      contentKindCanvas,
    ]) {
      await tester.tap(find.byKey(ValueKey('mobile_works_tab_$kind')));
      await tester.pumpAndSettle();
      visited.add(kind);
      expect(watchedKinds(computer), visited);
      await tester.tap(
        find.byTooltip(kind == contentKindCanvas ? 'New canvas' : 'New'),
      );
      if (kind != contentKindCanvas) {
        await tester.pumpAndSettle();
        final sheet = find.byType(EmptyWorkSheet);
        expect(find.text('Import'), findsNothing);
        await tester.enterText(
          find.descendant(of: sheet, matching: find.byType(TextField)),
          'New $kind',
        );
        await tester.pump();
        final creating = desktop.pendingCreate = Completer<void>();
        await tester.tap(
          find.descendant(of: sheet, matching: find.text('New')),
        );
        await tester.pump();
        await tester.dragFrom(
          tester.getTopLeft(sheet) + const Offset(60, 20),
          const Offset(0, 400),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(sheet, findsOneWidget);
        creating.complete();
      }
      await verifyWorkspace(kind);
      final created = desktop.works[kind];
      expect(created?.contentKind, kind);
      expect(created?.draft, isFalse);
      expect(await local.novelDao.get(kind), isNull);
    }
    (container.read(remoteAccessProvider.notifier) as _PairedOffice).unpair();
    await tester.pumpAndSettle();
    expect(watchedKinds(localSource), {contentKindCanvas});
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mobile_works_source')),
        matching: find.text('This device'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('mobile_works_tab_$contentKindNovel')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Compact test novel'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'remote canvas centers loading, switches send and stop, and exits directly',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const computer = (sourceId: 'computer');
      const work = (source: computer, workId: 'board');
      const session = (work: work, sessionId: 'existing');
      final board = _novel(
        id: work.workId,
      ).copyWith(contentKind: contentKindCanvas);
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      final chat = _ComputerChat();
      final transcript = StreamController<AiChatSessionState>();
      final runtime = StreamController<SessionRuntimeSnapshot>();
      addTearDown(transcript.close);
      addTearDown(runtime.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appSettingsDatabaseProvider.overrideWithValue(db),
            workspaceCapabilitiesProvider(
              computer,
            ).overrideWithValue(const WorkspaceCapabilities(canOpen: true)),
            novelProvider(work).overrideWith((_) => Stream.value(board)),
            sessionHistoryActionsProvider(work).overrideWithValue(chat),
            sessionToolsProvider(work).overrideWithValue(chat),
            sessionCommandsProvider(work).overrideWithValue(chat),
            sessionTranscriptProvider(
              session,
            ).overrideWith((_) => transcript.stream),
            sessionRuntimeProvider(session).overrideWith((_) => runtime.stream),
          ],
          child: _wrap(const Text('Shelf')),
        ),
      );
      await tester.pumpAndSettle();
      final navigator = Navigator.of(tester.element(find.text('Shelf')));
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => MobileNovelChatPage(
            work: work,
            existingSessionId: session.sessionId,
          ),
        ),
      );
      final todos = [
        createTodo(content: 'Render', sessionId: session.sessionId),
      ];
      runtime.add(
        SessionRuntimeSnapshot(phase: SessionPhase.idle, todos: todos),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      final loading = find.byType(CircularProgressIndicator);
      expect(loading, findsOneWidget);
      expect(find.byType(MobileChatComposer), findsNothing);
      final top = tester.getRect(find.byType(AppBar)).bottomCenter;
      final bottom = tester.getRect(find.byType(TodoPanel)).topCenter;
      expect(tester.getCenter(loading), (top + bottom) / 2);

      transcript.add(
        AiChatSessionState(sessionId: session.sessionId, isLoaded: true),
      );
      await tester.pumpAndSettle();
      expect(loading, findsNothing);
      final field = find.descendant(
        of: find.byType(MobileChatComposer),
        matching: find.byType(EditableText),
      );
      await tester.enterText(field, 'Continue');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      expect(chat.sent.single.$1, session);
      // 运行态推送可能比提交回执先到，输入框里还是刚提交的文本。
      runtime.add(
        SessionRuntimeSnapshot(phase: SessionPhase.running, todos: todos),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byTooltip('Stop'), findsOneWidget);
      expect(find.byTooltip('Send'), findsNothing);
      chat.started.complete(const SubmitStarted('turn', sessionId: 'existing'));
      await tester.pumpAndSettle();
      expect(tester.widget<EditableText>(field).controller.text, isEmpty);
      expect(find.byTooltip('Stop'), findsOneWidget);
      expect(find.byTooltip('Send'), findsNothing);
      await tester.enterText(field, 'Next draft');
      await tester.pump();
      expect(find.byTooltip('Send'), findsOneWidget);
      expect(find.byTooltip('Stop'), findsNothing);
      for (final state in const [
        SessionRuntimeSnapshot(
          phase: SessionPhase.running,
          isPreparingQueuedMessage: true,
        ),
        SessionRuntimeSnapshot(
          phase: SessionPhase.running,
          isSessionMutationInFlight: true,
        ),
        SessionRuntimeSnapshot(phase: SessionPhase.cancelling),
      ]) {
        runtime.add(state);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Stop'), findsOneWidget);
        expect(find.byTooltip('Send'), findsNothing);
        expect(
          tester.widget<EditableText>(field).controller.text,
          'Next draft',
        );
      }
      runtime.add(const SessionRuntimeSnapshot(phase: SessionPhase.running));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      expect(chat.sent.map((entry) => entry.$2.draft.text), [
        'Continue',
        'Next draft',
      ]);
      expect(find.byTooltip('Stop'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Shelf'), findsOneWidget);
      expect(find.byType(MobileNovelChatPage), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('remote relation opens chapter evidence without write actions', (
    tester,
  ) async {
    const work = (source: (sourceId: 'computer'), workId: 'novel_test');
    final phone = await _libraryDatabase(_novel());
    final content = NovelContentDatabase.forTest(NativeDatabase.memory());
    addTearDown(phone.close);
    addTearDown(content.close);
    final relations = EntityRelationsService(content);
    final chapter = _chapter(title: 'The bridge', content: 'Remote proof');
    final id = await relations.createRelation(
      sourceType: 'character',
      sourceId: 'a',
      targetType: 'character',
      targetId: 'b',
      relationType: 'friend',
      proof: 'First meeting',
    );
    await content.chapterDao.insert(
      ChaptersCompanion.insert(
        id: chapter.id,
        type: nodeTypeChapter,
        siblingOrder: 1,
      ),
    );
    await relations.recordChange(
      id: id,
      proof: 'New evidence',
      reason: 'Allies',
      chapterId: chapter.id,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(phone),
          appSettingsDatabaseProvider.overrideWithValue(phone),
          workspaceCapabilitiesProvider(
            work.source,
          ).overrideWithValue(const WorkspaceCapabilities(canOpen: true)),
          novelProvider(
            work,
          ).overrideWith((_) => Stream.value(_novel(title: 'Office'))),
          allRelationsProvider(
            work,
          ).overrideWith((_) => relations.watchAllRelations()),
          relationDetailProvider((
            work: work,
            relationId: id,
          )).overrideWith((_) => relations.watchRelationById(id)),
          chapterTreeProvider(
            work,
          ).overrideWith((_) => Stream.value([chapter])),
          chapterContentByIdProvider((
            work: work,
            chapterId: chapter.id,
          )).overrideWith((_) => Stream.value(chapter)),
          screenplayRootProvider(work).overrideWith((_) => Stream.value(null)),
        ],
        child: _wrap(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showRelationListSheet(
                context,
                work,
                'character_a',
                const {'character_a': 'Aster', 'character_b': 'Briar'},
              ),
              child: const Text('Relations'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Relations'));
    await tester.pumpAndSettle();
    expect(find.text('Create relation'), findsNothing);
    await tester.tap(find.byKey(ValueKey('relation-row-$id')));
    await tester.pumpAndSettle();
    expect(find.text('Allies'), findsOneWidget);
    expect(find.text('Record change'), findsNothing);
    expect(find.text('Delete mistaken change'), findsNothing);
    await tester.tap(find.text('Chapter · The bridge').first);
    await tester.pumpAndSettle();
    final page = find.byType(MobileChapterEditorPage);
    expect(tester.widget<MobileChapterEditorPage>(page).source, work.source);
    expect(find.text('Remote proof'), findsOneWidget);
    Navigator.of(tester.element(page)).pop();
    await tester.pumpAndSettle();
    expect(find.text('Allies'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('offline computer shelf explains why and disables actions', (
    tester,
  ) async {
    const computer = (sourceId: 'computer');
    final db = await _libraryDatabase(_novel());
    addTearDown(db.close);
    await tester.pumpWidget(
      _wrap(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appSettingsDatabaseProvider.overrideWithValue(db),
            remoteAccessProvider.overrideWith(
              () => _PairedOffice(RemoteLink.offline),
            ),
            workspaceCapabilitiesProvider(computer).overrideWithValue(
              const WorkspaceCapabilities(
                online: false,
                canOpen: true,
                canCreate: true,
              ),
            ),
          ],
          child: const MobileLibraryPage(
            contentKind: contentKindNovel,
            source: computer,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("Can't reach “Office”"), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    final create = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == 'New',
    );
    expect(tester.widget<IconButton>(create).onPressed, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'action sheet scrolls instead of overflowing on compact heights',
    (tester) async {
      tester.view.physicalSize = const Size(390, 480);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = await _libraryDatabase(_novel());
      addTearDown(db.close);
      await tester.pumpWidget(
        _wrap(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              appSettingsDatabaseProvider.overrideWithValue(db),
              novelsProvider(
                localSource,
              ).overrideWith((ref) => Stream.value([_novel()])),
            ],
            child: const MobileLibraryPage(contentKind: contentKindNovel),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Compact test novel').last);
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Compact test novel').last);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(ListView), findsWidgets);

      await tester.dragUntilVisible(
        find.text('Delete'),
        find.byType(ListView).last,
        const Offset(0, -200),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Delete'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('library formats novel word count with its localized unit', (
    tester,
  ) async {
    final db = await _libraryDatabase(_novel(wordCount: 37000));
    addTearDown(db.close);
    await tester.pumpWidget(
      _wrap(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appSettingsDatabaseProvider.overrideWithValue(db),
            novelsProvider(
              localSource,
            ).overrideWith((ref) => Stream.value([_novel(wordCount: 37000)])),
          ],
          child: const MobileLibraryPage(contentKind: contentKindNovel),
        ),
        locale: const Locale('zh', 'CN'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('3.7 万字'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('library keeps two works side by side across compact widths', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = await _libraryDatabase(_novel());
    addTearDown(db.close);
    await db
        .into(db.novels)
        .insert(
          _novel(
            id: 'second_novel',
            title: 'Second compact test novel',
          ).toCompanion(true),
        );
    await tester.pumpWidget(
      _wrap(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appSettingsDatabaseProvider.overrideWithValue(db),
          ],
          child: const MobileLibraryPage(contentKind: contentKindNovel),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final width in [320.0, 339.0, 340.0, 390.0]) {
      tester.view.physicalSize = Size(width, 700);
      await tester.pumpAndSettle();
      // 继续写和最近也有封面，这里只看作品网格。
      final covers = find.descendant(
        of: find.byType(SliverGrid),
        matching: find.byType(MobileNovelCover),
      );
      expect(covers, findsNWidgets(2));
      final first = tester.getRect(covers.at(0));
      final second = tester.getRect(covers.at(1));
      expect(
        first.top,
        closeTo(second.top, 0.1),
        reason: 'Both works must share a row at width $width',
      );
      expect(first.right, lessThan(second.left));
      expect(first.width, closeTo(second.width, 0.1));
      expect(second.right, lessThanOrEqualTo(width));
      expect(find.byTooltip('Filter & sort').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('tabs fit within a narrow viewport', (tester) async {
    tester.view.physicalSize = const Size(200, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(
      _wrap(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appSettingsDatabaseProvider.overrideWithValue(db),
          ],
          child: MobileTabBar(currentIndex: 0, onTap: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('reader builds within a narrow available width', (tester) async {
    final db = AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(db.close);
    tester.view.physicalSize = const Size(178, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      _wrap(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appSettingsDatabaseProvider.overrideWithValue(db),
            chapterTreeProvider(
              localWorkRef('reading_test_novel'),
            ).overrideWith((ref) => Stream.value([_chapter()])),
            chapterContentByIdProvider((
              work: localWorkRef('reading_test_novel'),
              chapterId: 'chapter_test',
            )).overrideWith((ref) => Stream.value(_chapter())),
          ],
          child: const MobileReadingPage(
            novelId: 'reading_test_novel',
            novelTitle: 'A long work title',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}

Novel _novel({
  int wordCount = 0,
  String id = 'novel_test',
  String title = 'Compact test novel',
}) {
  final now = DateTime(2026);
  return Novel(
    id: id,
    title: title,
    authorName: '',
    description: '',
    status: contentStatusInProgress,
    type: novelTypeOriginal,
    contentKind: contentKindNovel,
    wordCount: wordCount,
    draft: false,
    category: '',
    tags: const [],
    createdAt: now,
    updatedAt: now,
    deletedAt: notDeletedSentinel,
  );
}

Chapter _chapter({
  String id = 'chapter_test',
  String title = 'Chapter one',
  String content = 'Reader content',
}) {
  final now = DateTime(2026);
  return Chapter(
    id: id,
    type: nodeTypeChapter,
    siblingOrder: 0,
    title: title,
    content: content,
    createdAt: now,
    updatedAt: now,
    deletedAt: notDeletedSentinel,
  );
}

Widget _wrap(Widget child, {Locale locale = const Locale('en')}) {
  return EasyLocalization(
    supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
    path: 'assets/translations',
    assetLoader: const TestMergingAssetLoader(),
    fallbackLocale: const Locale('en'),
    startLocale: locale,
    child: Builder(
      builder: (context) {
        return RevericTheme(
          data: RevericThemeData.reveric,
          child: MaterialApp(
            localizationsDelegates: context.revericLocalizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            theme: RevericThemeData.reveric.toThemeData(),
            home: Scaffold(body: child),
          ),
        );
      },
    ),
  );
}

Future<AppDatabase> _libraryDatabase(Novel novel) async {
  final db = AppDatabase.forTest(NativeDatabase.memory());
  await seedCollections(
    db,
    names: {'all': 'All', 'in_progress': 'In progress', 'finished': 'Finished'},
  );
  await db.into(db.novels).insert(novel.toCompanion(true));
  return db;
}

class _ComputerShelf extends Fake implements NovelCommands, NovelQueries {
  final works = {'novel_test': _novel(title: 'Computer novel')};
  Completer<void>? pendingCreate;

  @override
  Stream<List<Novel>> watchWorks(SourceRef source) =>
      Stream.value(works.values.toList());

  @override
  Stream<Novel?> watchWork(WorkRef work) => Stream.value(works[work.workId]);

  @override
  Future<Novel?> getWork(WorkRef work) async => works[work.workId];

  @override
  Future<String> createNovel({
    required String title,
    required String description,
    String? authorName,
    String? coverSourcePath,
    List<String>? tags,
    String? category,
    String? type,
    String contentKind = contentKindNovel,
    String? sourceNovelId,
    int? plannedEpisodeCount,
    bool setNovelOnboardingEligible = true,
    bool draft = false,
  }) async {
    expect(coverSourcePath, isNull);
    expect(description, isEmpty);
    expect(draft, isFalse);
    await pendingCreate?.future;
    works[contentKind] = _novel(
      id: contentKind,
      title: title,
    ).copyWith(contentKind: contentKind);
    return contentKind;
  }

  @override
  Future<String> createCanvas({required String defaultTitle}) => createNovel(
    title: defaultTitle,
    description: '',
    contentKind: contentKindCanvas,
  );
}

class _ComputerCollections extends Fake implements NovelCollectionQueries {
  _ComputerCollections(this.shelf, this.definitions);

  final _ComputerShelf shelf;
  final List<NovelCollection> definitions;
  @override
  Stream<List<NovelCollection>> watchDefinitions() => Stream.value(definitions);

  @override
  Stream<Map<String, int?>> watchCounts({String? contentKind}) =>
      Stream.value({});

  @override
  Stream<List<Novel>> watchWorks(String id, {String? contentKind}) =>
      Stream.value(
        shelf.works.values
            .where((work) => work.contentKind == contentKind)
            .toList(),
      );
}

class _ComputerChat extends Fake
    implements
        SessionCommands,
        SessionQueries,
        SessionHistoryActions,
        SessionHistoryQueries,
        SessionTools {
  final started = Completer<SubmitOutcome>();
  final sent = <(SessionRef, SessionInput)>[];
  final transcripts = <SessionRef>[];
  @override
  Future<SubmitOutcome> submit(SessionRef target, SessionInput input) {
    sent.add((target, input));
    return sent.length == 1
        ? started.future
        : Future.value(SubmitStarted('second', sessionId: target.sessionId));
  }

  @override
  Future<String?> preferredId() async => null;

  @override
  void Function() bind(String id, {required bool activate}) => () {};

  @override
  Stream<List<AiChatSession>> watchSessions(WorkRef work) => Stream.value([]);

  @override
  Stream<SessionRuntimeSnapshot> watchRuntime(SessionRef target) =>
      Stream.value(
        const SessionRuntimeSnapshot(
          phase: SessionPhase.idle,
          nextActions: SessionNextActions(
            requestId: 1,
            prompt: 'Review the chapter',
            buttons: [
              ChatNextAction(
                id: 'open',
                label: 'Open recent novel',
                target: WorkActionTarget('recent'),
              ),
            ],
          ),
        ),
      );

  @override
  Provider<List<SessionBackgroundRun>> runs(String sessionId) =>
      Provider((_) => const []);

  @override
  Stream<AiChatSessionState> watchTranscript(SessionRef target) {
    transcripts.add(target);
    return Stream.value(
      AiChatSessionState(
        sessionId: target.sessionId,
        isLoaded: true,
        messages: [
          AiMessage.assistant(
            id: 'reply',
            content:
                'Reply from desktop\n<a2ui>root = ChapterCard("second")</a2ui>',
            blocks: const [
              AiTextBlock(
                id: 'text',
                text:
                    'Reply from desktop\n<a2ui>root = ChapterCard("second")</a2ui>',
              ),
            ],
          ),
        ],
      ),
    );
  }
}
