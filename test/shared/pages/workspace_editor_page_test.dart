// 职责: 验证移动端统一作品入口的剧本分派、画布聊天接力，以及小说首页 handoff 只打开一次对话。
// 关联文件:
//   lib/mobile/pages/workspace_editor_page.dart
//   lib/shared/models/content_kind.dart
//   lib/shared/providers/novel_providers.dart
//
// 桌面端这一侧没有对应用例：`WorkspaceEditorPage` 已经不按类型分叉，剧本和小说
// 都走 `NovelEditorPage`，分叉下沉到了 rail 导航表（见
// test/desktop/widgets/sidebar/rail_groups_test.dart）。把 `NovelEditorPage`
// 的页面集成行为由对应编辑器测试覆盖。

import 'dart:io';

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:reveric/shared/providers/anonymous_reporting_providers.dart';
import 'package:reveric/shared/services/anonymous_outbox_service.dart';
import 'package:reveric/mobile/features/screenplay/editor_page.dart';
import 'package:reveric/mobile/pages/novel_chat_page.dart';
import 'package:reveric/mobile/widgets/mobile_ai_session_app_bar.dart';
import 'package:reveric/mobile/pages/workspace_editor_page.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import '../../helpers/test_asset_loader.dart';
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/ai/prompt_template.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/widgets/ai/chat/attachment_input.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/content_status.dart';
import 'package:reveric/shared/models/novel_type.dart';
import 'package:reveric/shared/models/queued_chat_message.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';

void main() {
  setUp(() => rootBundle.clear());
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    await PromptTemplateService.loadAll();
  });

  testWidgets('mobile routes screenplay works to the screenplay editor', (
    tester,
  ) async {
    final screenplay = _work();
    await tester.pumpWidget(
      _wrap(
        ProviderScope(
          overrides: [
            novelProvider(
              localWorkRef(screenplay.id),
            ).overrideWith((ref) => Stream.value(screenplay)),
          ],
          child: MobileWorkspaceEditorPage(novel: screenplay),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MobileScreenplayEditorPage), findsOneWidget);
    expect(
      tester
          .widget<MobileScreenplayEditorPage>(
            find.byType(MobileScreenplayEditorPage),
          )
          .novel
          .id,
      screenplay.id,
    );
  });

  testWidgets('mobile opens the target work chat with an unsent handoff', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 380);
    addTearDown(tester.view.reset);
    const path = 'memory:handoff';
    final app = AppDatabase.forTest(NativeDatabase.memory());
    final db = NovelContentDatabase.forTest(NativeDatabase.memory());
    addTearDown(app.close);
    addTearDown(db.close);
    await app.novelDao.create(
      id: 'target',
      title: 'Target',
      description: '',
      contentKind: contentKindCanvas,
      contentDatabasePath: path,
    );
    final work = (await app.novelDao.get('target'))!;
    await ScreenplayService(db).createCanvasStructure();
    const preferred = 'preferred-chat';
    await app.aiChatSessionDao.upsert(
      id: preferred,
      novelId: work.id,
      title: 'Current plan',
      mode: 'chat',
    );
    await db.novelStateDao.setActiveChatSessionId(preferred);
    final library = MediaLibraryService(
      app,
      MediaService(FfmpegRunner()),
      Directory.systemTemp,
    );
    final client = http.Client();
    final outbox = AnonymousOutboxService(
      database: app,
      httpClient: client,
      getBaseUrl: () => null,
      getEnabled: () => false,
    );
    addTearDown(client.close);
    addTearDown(outbox.dispose);
    const handoff = PendingChatHandoff(
      label: '原对话',
      content: '<user-remind work-id="source"/>',
      initialText: '根据原作写第一集',
    );
    Widget entry(PendingChatHandoff? draft) => ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(app),
        anonymousOutboxServiceProvider.overrideWithValue(outbox),
        appSettingsDatabaseProvider.overrideWithValue(app),
        novelContentDatabaseProvider(path).overrideWithValue(db),
        mediaLibraryServiceProvider.overrideWithValue(library),
      ],
      child: _wrap(
        MobileWorkspaceEditorPage(
          key: ValueKey(draft),
          novel: work,
          initialChatHandoff: draft,
        ),
      ),
    );
    await tester.pumpWidget(entry(null));
    await tester.pumpAndSettle();
    final shell = find.byType(MobileAiSessionScaffold);
    expect(
      tester.widget<MobileAiSessionScaffold>(shell).currentSessionId,
      preferred,
    );
    await tester.pumpWidget(entry(handoff));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MobileAiSessionScaffold>(shell).currentSessionId,
      startsWith('__new__'),
    );

    final chat = tester.widget<MobileNovelChatPage>(
      find.byType(MobileNovelChatPage),
    );
    expect(chat.novelId, work.id);
    expect(chat.work, localWorkRef(work.id));
    expect(chat.existingSessionId, isNull);
    expect(chat.handoff, same(handoff));
    expect(chat.handoff!.autoSend, isFalse);
    expect(chat.visible, isTrue);
    final input = tester.widget<ChatAttachmentInput>(
      find.byType(ChatAttachmentInput),
    );
    expect(input.controller.text, handoff.initialText);
    await tester.tap(find.byTooltip('Session History'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Current plan'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MobileAiSessionScaffold>(shell).currentSessionId,
      preferred,
    );
    expect(find.byTooltip('Open canvas'), findsOneWidget);
    await tester.tap(find.byTooltip('New Session'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MobileAiSessionScaffold>(shell).currentSessionId,
      startsWith('__new__'),
    );
    expect(find.byTooltip('Open canvas'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'mobile novel home handoff opens a single chat page',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      const path = 'memory:novel-home-handoff';
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      addTearDown(app.close);
      addTearDown(db.close);
      await db.seedDefaultWorkspace();
      await app.novelDao.create(
        id: 'novel_home',
        title: 'Untitled Novel',
        description: '',
        contentKind: contentKindNovel,
        contentDatabasePath: path,
        draft: true,
      );
      final work = (await app.novelDao.get('novel_home'))!;
      const handoff = PendingChatHandoff(
        label: 'Novel',
        content: '写一个雨夜重逢的故事',
        initialText: '写一个雨夜重逢的故事',
        autoSend: true,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(app),
            appSettingsDatabaseProvider.overrideWithValue(app),
            novelContentDatabaseProvider(path).overrideWithValue(db),
            novelProvider(
              localWorkRef(work.id),
            ).overrideWith((ref) => Stream.value(work)),
          ],
          child: _wrap(
            MobileWorkspaceEditorPage(
              novel: work,
              initialChatHandoff: handoff,
              openChatOnEntry: true,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final chats = tester
          .widgetList<MobileNovelChatPage>(
            find.byType(MobileNovelChatPage, skipOffstage: false),
          )
          .toList();
      expect(chats, hasLength(1));
      expect(chats.single.handoff, same(handoff));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  testWidgets(
    'mobile novel work handoff opens a single chat page',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      const path = 'memory:novel-work-handoff';
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      addTearDown(app.close);
      addTearDown(db.close);
      await db.seedDefaultWorkspace();
      await app.novelDao.create(
        id: 'novel_handoff',
        title: 'Target Novel',
        description: '',
        contentKind: contentKindNovel,
        contentDatabasePath: path,
      );
      final work = (await app.novelDao.get('novel_handoff'))!;
      const handoff = PendingChatHandoff(
        label: '原对话',
        content: '<user-remind work-id="source"/>',
        initialText: '根据原作继续写',
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(app),
            appSettingsDatabaseProvider.overrideWithValue(app),
            novelContentDatabaseProvider(path).overrideWithValue(db),
            novelProvider(
              localWorkRef(work.id),
            ).overrideWith((ref) => Stream.value(work)),
          ],
          child: _wrap(
            MobileWorkspaceEditorPage(novel: work, initialChatHandoff: handoff),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final chats = tester
          .widgetList<MobileNovelChatPage>(
            find.byType(MobileNovelChatPage, skipOffstage: false),
          )
          .toList();
      expect(chats, hasLength(1));
      expect(chats.single.handoff, same(handoff));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}

Novel _work({String kind = contentKindScreenplay, String? path}) {
  final now = DateTime(2026);
  return Novel(
    id: 'screenplay_test',
    title: 'Screenplay Test',
    authorName: '',
    description: '',
    status: contentStatusInProgress,
    type: novelTypeOriginal,
    contentKind: kind,
    contentDatabasePath: path,
    wordCount: 0,
    draft: false,
    category: '',
    tags: const [],
    createdAt: now,
    updatedAt: now,
    deletedAt: notDeletedSentinel,
  );
}

Widget _wrap(Widget child) {
  return EasyLocalization(
    supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
    path: 'assets/translations',
    assetLoader: const TestMergingAssetLoader(),
    fallbackLocale: const Locale('en'),
    startLocale: const Locale('en'),
    child: Builder(
      builder: (context) => RevericTheme(
        data: RevericThemeData.reveric,
        child: MaterialApp(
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
