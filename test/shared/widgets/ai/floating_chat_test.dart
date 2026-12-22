// 职责: 验证移动悬浮聊天在旋转、键盘、收起和切换会话时保留工作台路由。
// 关联文件:
//   lib/shared/widgets/ai/chat/floating.dart
//   lib/mobile/pages/novel_chat_page.dart
//   lib/mobile/widgets/chat_composer.dart

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/mobile/pages/chapter_editor_page.dart';
import 'package:reveric/mobile/pages/novel_chat_page.dart';
import 'package:reveric/mobile/widgets/model_selector.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/daos/todo_dao.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/novel_workspace.dart';
import 'package:reveric/shared/models/todo.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/providers/todo_providers.dart';
import 'package:reveric/shared/providers/workspace_navigation_provider.dart';
import 'package:reveric/shared/services/ai/prompt_template.dart';
import '../../../helpers/novel_write_fixture.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/working_overlay.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/ai/chat/floating.dart';
import 'package:reveric/shared/widgets/ai/chat/todo_panel.dart';
import 'package:reveric/shared/widgets/ai/tool_permission_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    await PromptTemplateService.loadAll();
  });
  setUp(() => rootBundle.clear());

  for (final landscape in [const Size(800, 380), const Size(640, 320)]) {
    testWidgets('embedded chat keeps its draft and route at $landscape', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);

      const workId = 'floating-work';
      const databasePath = 'memory:floating-work';
      const historyId = 'history-chat';
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final work = NovelContentDatabase.forTest(NativeDatabase.memory());
      final todos = TodoDao(app);
      await app.novelDao.create(
        id: workId,
        title: 'Canvas work',
        description: '',
        contentKind: contentKindCanvas,
        contentDatabasePath: databasePath,
      );
      await app.aiChatSessionDao.upsert(
        id: historyId,
        novelId: workId,
        title: 'Previous chat',
        mode: 'chat',
      );
      await todos.insertTodo(
        createTodo(content: 'Plan the next shot', sessionId: historyId),
      );
      final content = NovelContentService(work);
      final overlay = WorkingOverlayService(
        work,
        content,
        novelWriteService: buildNovelWriteService(app),
        readNovel: app.novelDao.get,
      );
      final chapterId = await content.createChapter(
        siblingOrder: 1,
        title: 'Chapter with a local change',
      );
      await overlay.stageTextChange(
        resourcePath: 'chapters/$chapterId/content',
        resourceType: 'chapters',
        resourceId: chapterId,
        field: 'content',
        oldText: '',
        newText: 'New draft text',
        source: workingChangeSourceAi,
        sourceSessionId: historyId,
        sourceTurnId: 'turn-1',
      );

      String? activeSession;
      late BuildContext workspaceContext;
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(app),
              appSettingsDatabaseProvider.overrideWithValue(app),
              novelContentDatabaseProvider(
                databasePath,
              ).overrideWithValue(work),
              aiModelDirectoryProvider(
                localSource,
                AiModelKind.chat,
              ).overrideWithValue(
                AiModelDirectory(
                  kind: AiModelKind.chat,
                  providers: const [],
                  options: const [
                    AiModelOption(
                      providerId: 'openai',
                      providerDisplayName: 'Provider',
                      model: 'test-chat',
                      kind: AiModelKind.chat,
                    ),
                  ],
                ),
              ),
              todoDaoProvider.overrideWith((_) async => todos),
            ],
            child: _testApp(
              HookBuilder(
                builder: (context) {
                  workspaceContext = context;
                  final open = useState(false);
                  final session = useState<String?>(null);
                  return FloatingAiChat(
                    open: open.value,
                    onOpenChanged: (value) => open.value = value,
                    sessionId: session.value,
                    mobileWorkspace: true,
                    panel: MobileNovelChatPanel(
                      novelId: workId,
                      databasePath: databasePath,
                      visible: open.value,
                      onCollapse: () => open.value = false,
                      onSessionIdChanged: (value) {
                        session.value = value;
                        activeSession = value;
                      },
                    ),
                  );
                },
              ),
              largeText: landscape.width == 640,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final route = ModalRoute.of(workspaceContext);
        final panel = find.byKey(const ValueKey('floating-chat-panel'));
        final input = find.byType(TextField);
        final openButton = find.byTooltip('Open AI panel');

        expect(panel, findsNothing);
        await tester.tap(openButton);
        await tester.pumpAndSettle();
        expect(panel, findsOneWidget);
        final draftSession = activeSession;
        expect(draftSession, startsWith('__new__'));
        expect(
          tester.widget<TodoPanel>(find.byType(TodoPanel)).sessionId,
          draftSession,
        );
        expect(find.byTooltip('Assistant permissions'), findsOneWidget);
        await tester.enterText(input, 'Keep this draft');

        tester.view.physicalSize = landscape;
        await tester.pumpAndSettle();
        expect(
          tester.getSize(panel).width,
          closeTo(landscape.width * .52, .01),
        );
        final bottomWithoutKeyboard = tester.getBottomLeft(panel).dy;
        tester.view.viewInsets = const FakeViewPadding(bottom: 140);
        await tester.pumpAndSettle();

        final bottomWithKeyboard = tester.getBottomLeft(panel).dy;
        expect(bottomWithKeyboard, lessThan(bottomWithoutKeyboard));
        expect(bottomWithKeyboard, lessThan(landscape.height - 140));
        expect(bottomWithKeyboard, greaterThan(landscape.height - 155));
        expect(
          tester.getBottomLeft(input).dy,
          lessThan(landscape.height - 140),
        );
        expect(find.byTooltip('Minimize to bubble'), findsOneWidget);
        expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
        expect(tester.takeException(), isNull);

        await tester.tap(find.byTooltip('Minimize to bubble'));
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
        final hiddenInput = find.byType(TextField, skipOffstage: false);
        expect(
          tester.widget<TextField>(hiddenInput).focusNode!.hasFocus,
          isFalse,
        );
        expect(activeSession, draftSession);
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();

        final oldCenter = tester.getCenter(openButton);
        await tester.drag(openButton, const Offset(0, -110));
        await tester.pumpAndSettle();
        expect(tester.getCenter(openButton).dy, lessThan(oldCenter.dy - 60));
        expect(panel, findsNothing);

        final container = ProviderScope.containerOf(workspaceContext);
        const canvasRequest = WorkspaceNavigationRequest(
          section: NovelWorkspaceSection.screenplay_script,
          itemId: 'scene-source',
        );
        container
            .read(workspaceNavigationProvider.notifier)
            .request(canvasRequest);
        await tester.pumpAndSettle();
        expect(
          container.read(workspaceNavigationProvider),
          same(canvasRequest),
        );
        expect(route!.isCurrent, isTrue);

        await tester.tap(openButton);
        await tester.pumpAndSettle();
        expect(find.text('Keep this draft'), findsOneWidget);
        expect(ModalRoute.of(workspaceContext), same(route));
        expect(route.isCurrent, isTrue);

        final side = find.byKey(const ValueKey('mobile-side-sheet'));
        final model = find.byType(MobileModelSelector);
        await tester.tap(model);
        await tester.pumpAndSettle();
        expect(side, findsOneWidget);
        await tester.tap(
          find.descendant(of: side, matching: find.text('test-chat')),
        );
        await tester.pumpAndSettle();
        expect(find.text('test-chat'), findsOneWidget);
        await tester.tap(model);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: side,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is RevericIcon &&
                  widget.assetPath == RevericIcons.check,
            ),
          ),
          findsOneWidget,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Add context'));
        await tester.pumpAndSettle();
        expect(side, findsOneWidget);
        final search = find.descendant(
          of: side,
          matching: find.byType(TextField),
        );
        await tester.enterText(search, 'Chapter');
        tester.view.viewInsets = FakeViewPadding(
          bottom: landscape.height - 128,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.text('Chapter with a local change').hitTestable(),
          findsOneWidget,
        );
        tester.view.resetViewInsets();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Keep this draft'), findsOneWidget);
        await tester.tap(find.byTooltip('Session History'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('mobile-side-sheet')), findsOneWidget);
        await tester.enterText(search, 'Previous');
        tester.view.viewInsets = FakeViewPadding(
          bottom: landscape.height - 128,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Previous chat').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Previous chat'));
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        expect(activeSession, historyId);
        expect(
          tester.widget<TodoPanel>(find.byType(TodoPanel)).sessionId,
          historyId,
        );
        expect(find.text('Keep this draft'), findsNothing);
        expect(find.text('0/1'), findsOneWidget);
        expect(route.isCurrent, isTrue);

        await tester.tap(find.byTooltip('Assistant permissions'));
        await tester.pumpAndSettle();
        final permissions = tester.widget<ToolPermissionEditor>(
          find.byType(ToolPermissionEditor),
        );
        expect(permissions.permissionContext.sessionId, historyId);
        expect(permissions.permissionContext.workId, workId);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        final viewChanges = find.text('View Changes');
        await tester.ensureVisible(viewChanges);
        await tester.pumpAndSettle();
        await tester.tap(viewChanges);
        await tester.pumpAndSettle();
        expect(find.text('Recent Changes'), findsOneWidget);
        expect(side, findsOneWidget);
        await tester.tap(find.text('Chapter with a local change'));
        await tester.pumpAndSettle();
        expect(find.byType(MobileChapterEditorPage), findsOneWidget);
        expect(find.text('Recent Changes'), findsNothing);
        expect(
          container.read(workspaceNavigationProvider),
          same(canvasRequest),
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(route.isCurrent, isTrue);
        expect(activeSession, historyId);

        await tester.tap(find.byTooltip('New Session'));
        await tester.pumpAndSettle();
        expect(activeSession, startsWith('__new__'));
        expect(activeSession, isNot(draftSession));
        expect(route.isCurrent, isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await work.close();
        await app.close();
      }
    });
  }
}

Widget _testApp(Widget child, {required bool largeText}) => EasyLocalization(
  supportedLocales: const [Locale('en')],
  path: 'assets/translations',
  assetLoader: const MergingAssetLoader(),
  startLocale: const Locale('en'),
  fallbackLocale: const Locale('en'),
  saveLocale: false,
  child: Builder(
    builder: (context) => MaterialApp(
      localizationsDelegates: context.revericLocalizationDelegates,
      supportedLocales: context.supportedLocales,
      locale: context.locale,
      theme: RevericThemeData.reveric.toThemeData().copyWith(
        platform: TargetPlatform.android,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(largeText ? 1.3 : 1)),
        child: RevericTheme(data: RevericThemeData.reveric, child: child!),
      ),
      home: Scaffold(resizeToAvoidBottomInset: false, body: child),
    ),
  ),
);
