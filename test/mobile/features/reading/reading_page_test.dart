// 职责: 验证移动端阅读页加载正文、按需展示控制，并在设置页前后切换沉浸式系统栏。
// 关联文件:
//   lib/mobile/features/reading/reading_page.dart
//   lib/shared/components/fullscreen_system_ui.dart
//   lib/shared/services/system_ui_service.dart
//   lib/shared/models/chapter.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/reading.json
//   assets/translations/zh-CN/reading.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md

import 'dart:async';

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/mobile/features/reading/reading_page.dart';
import 'package:reveric/mobile/pages/novel_chat_page.dart';
import 'package:reveric/mobile/pages/chapter_editor_page.dart';
import 'package:reveric/shared/providers/work_resume.dart';
import 'package:reveric/mobile/pages/novel_editor_page.dart';
import 'package:reveric/mobile/widgets/chapters_panel.dart';
import 'package:reveric/mobile/widgets/overview_panel.dart';
import 'package:reveric/mobile/widgets/section_chips.dart';
import 'package:reveric/mobile/widgets/section_scaffold.dart';
import 'package:reveric/shared/database/novel_content_database.dart'
    show documentTypeLore;
import 'package:reveric/mobile/pages/workspace_editor_page.dart';
import 'package:reveric/shared/database/app_database.dart'
    show AppDatabase, ReadingProgressData;
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/providers/reading_progress_providers.dart';
import '../../../helpers/novel_fixture.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/chapter.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';

void main() {
  var batteryReadCount = 0;
  final batteryStateMethodCalls = <String>[];
  final systemUiModes = <String>[];
  final statusBarBrightnesses = <String?>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  setUp(() {
    rootBundle.clear();
    batteryReadCount = 0;
    batteryStateMethodCalls.clear();
    systemUiModes.clear();
    statusBarBrightnesses.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_batteryChannel, (call) async {
          if (call.method == 'getBatteryLevel') {
            batteryReadCount++;
            return 64;
          }
          return null;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_batteryStateChannel, (call) async {
          batteryStateMethodCalls.add(call.method);
          return null;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_systemUiChannel, (call) async {
          if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
            systemUiModes.add(call.arguments! as String);
          }
          if (call.method == 'SystemChrome.setSystemUIOverlayStyle') {
            final arguments = call.arguments as Map<Object?, Object?>;
            statusBarBrightnesses.add(
              arguments['statusBarBrightness'] as String?,
            );
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_batteryChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_batteryStateChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_systemUiChannel, null);
  });

  const work = (source: (sourceId: 'desktop'), workId: 'reading_test_novel');
  test('the last remote progress write survives closing the reader', () async {
    final db = AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    final key = readingProgressKey(work);
    final progress = novelReadingProgressProvider(key);
    await container.read(progress.future);
    final save = container
        .read(progress.notifier)
        .setChapterProgress(chapterId: 'second', scrollOffset: 120);
    container.dispose();
    await save;
    final saved = await db.readingProgressDao.getByNovelId(key);
    expect(saved?.chapterId, 'second');
    expect(saved?.scrollOffset, 120);
    expect(await db.readingProgressDao.getByNovelId(work.workId), isNull);
  });

  test('a failed progress save keeps the last saved position', () async {
    final db = AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer.test(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    final progress = novelReadingProgressProvider(readingProgressKey(work));
    container.listen(progress, (_, _) {});
    await container.read(progress.future);
    final notifier = container.read(progress.notifier);
    await notifier.setChapterProgress(chapterId: 'second', scrollOffset: 12);
    await db.customStatement('PRAGMA query_only = ON');
    await notifier.setScrollOffset(30);
    expect(container.read(progress).requireValue.scrollOffset, 12);
    await db.customStatement('PRAGMA query_only = OFF');
    await notifier.setScrollOffset(30);
    expect(container.read(progress).requireValue.scrollOffset, 30);
  });

  testWidgets(
    'remote reading waits for its own progress and saves the latest page on exit',
    (tester) async {
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      final restored = Completer<ReadingProgressData>();
      final loaded = <String>[];
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appSettingsDatabaseProvider.overrideWithValue(db),
          mobileReadingModeProvider.overrideWithValue(
            MobileReadingMode.horizontal_page,
          ),
          novelReadingProgressProvider(
            readingProgressKey(work),
          ).overrideWith(() => _DelayedProgress(restored.future)),
          chapterTreeProvider(work).overrideWith(
            (ref) => Stream.value([
              _chapter(content: ''),
              _chapter(id: 'second', title: 'Chapter two', content: ''),
            ]),
          ),
          chapterContentByIdProvider.overrideWith((ref, target) {
            expect(target.work, work);
            loaded.add(target.chapterId);
            return Stream.value(
              _chapter(
                id: target.chapterId,
                content: List.filled(120, 'Second text').join('\n'),
              ),
            );
          }),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: _wrap(
            MobileReadingPage(
              novelId: work.workId,
              source: work.source,
              novelTitle: 'Desktop',
            ),
          ),
        ),
      );
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(loaded, isEmpty);
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      final saved = ReadingProgressData(
        novelId: readingProgressKey(work),
        chapterId: 'second',
        scrollOffset: 3,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      await db.into(db.readingProgress).insert(saved);
      restored.complete(saved);
      await tester.pumpAndSettle();
      expect(loaded, ['second']);
      expect(find.text('Chapter two'), findsWidgets);
      expect(tester.takeException(), isNull);
      final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
      expect(pages.page, 3);
      pages.jumpToPage(2);
      await tester.pump(const Duration(milliseconds: 100));
      pages.jumpToPage(1);
      final before = await db.readingProgressDao.getByNovelId(saved.novelId);
      expect(before?.scrollOffset, 3);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      final after = await db.readingProgressDao.getByNovelId(saved.novelId);
      expect(after?.chapterId, 'second');
      expect(after?.scrollOffset, 1);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  testWidgets(
    'read-only work opens a selected chapter and its chat on the same source',
    (tester) async {
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      final novel = buildTestNovel(id: work.workId, title: 'Desktop novel');
      final observer = _ReadingObserver();
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appSettingsDatabaseProvider.overrideWithValue(db),
          mobileReadingModeProvider.overrideWithValue(
            MobileReadingMode.horizontal_page,
          ),
          novelProvider(work).overrideWith((_) => Stream.value(novel)),
          lastWrittenPreviewProvider(work).overrideWith(
            (_) => Stream.value((
              id: 'second',
              number: 2,
              title: 'Chapter two',
              excerpt: '“Second text”',
            )),
          ),
          characterProfilesProvider(work).overrideWith((_) => Stream.value([])),
          foreshadowingsProvider(work).overrideWith((_) => Stream.value([])),
          documentsProvider((
            work: work,
            type: documentTypeLore,
          )).overrideWith((_) => Stream.value([])),
          chapterTreeProvider(work).overrideWith(
            (_) => Stream.value([
              _chapter(content: ''),
              _chapter(
                id: 'v',
                title: 'Volume one',
                content: '',
                type: nodeTypeVolume,
              ),
              _chapter(
                id: 'second',
                title: 'Chapter two',
                content: '',
                parentId: 'v',
              ),
            ]),
          ),
          chapterContentByIdProvider((
            work: work,
            chapterId: 'chapter_test',
          )).overrideWith((_) => Stream.value(_chapter(content: 'First text'))),
          chapterContentByIdProvider((
            work: work,
            chapterId: 'second',
          )).overrideWith(
            (_) => Stream.value(
              _chapter(
                id: 'second',
                title: 'Chapter two',
                content: 'Second text',
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      for (final key in [work.workId, readingProgressKey(work)]) {
        await db
            .into(db.readingProgress)
            .insert(
              ReadingProgressData(
                novelId: key,
                chapterId: 'chapter_test',
                scrollOffset: 45,
                createdAt: DateTime(2026),
                updatedAt: DateTime(2026),
              ),
            );
      }
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: _wrap(
            MobileWorkspaceEditorPage(novel: novel, source: work.source),
            observer: observer,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MobileNovelEditorPage), findsOneWidget);
      expect(find.byType(MobileOverviewPanel), findsOneWidget);
      expect(find.text('Read Only'), findsOneWidget);
      expect(find.text('Continue Writing'), findsOneWidget);
      expect(find.text('“Second text”'), findsOneWidget);
      expect(find.text('Continue Reading'), findsOneWidget);
      expect(find.text('Adapt'), findsNothing);
      expect(find.text('AI Config'), findsNothing);
      expect(container.read(novelWriteServiceProvider.exists), isFalse);
      await tester.tap(
        find.descendant(
          of: find.byType(MobileSectionChips),
          matching: find.text('Chapters'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MobileChaptersPanel), findsOneWidget);
      expect(find.byTooltip('New Chapter'), findsNothing);
      expect(find.text('Chapter two'), findsNothing);
      await tester.tap(find.textContaining('Volume one'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<MobileSectionCard>(find.byType(MobileSectionCard))
            .every((card) => card.onDelete == null),
        isTrue,
      );
      expect(container.read(lastWrittenChapterProvider(work).exists), isFalse);
      await tester.tap(find.text('Chapter two'));
      await tester.pumpAndSettle();
      final editor = find.byType(MobileChapterEditorPage);
      expect(editor, findsOneWidget);
      expect(find.byType(MobileReadingPage), findsNothing);
      expect(
        tester.widget<MobileChapterEditorPage>(editor).source,
        work.source,
      );
      final fields = find.descendant(
        of: editor,
        matching: find.byType(TextField),
      );
      expect(fields, findsNWidgets(2));
      for (final field in tester.widgetList<TextField>(fields)) {
        expect(field.readOnly, isTrue);
      }
      expect(find.text('Second text'), findsOneWidget);
      expect(container.read(chapterCommandsProvider(work).exists), isFalse);
      expect(
        container.read(
          chapterCommandsProvider(localWorkRef(work.workId)).exists,
        ),
        isFalse,
      );
      final toc = find.byWidgetPredicate(
        (w) =>
            w is RevericIcon && w.assetPath == RevericIcons.list_alt_outlined,
      );
      await tester.tap(toc);
      await tester.pumpAndSettle();
      expect(find.text('New Chapter'), findsNothing);
      await tester.tap(find.text('Chapter one'));
      await tester.pumpAndSettle();
      expect(find.text('First text'), findsOneWidget);
      await tester.tap(toc);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chapter two'));
      await tester.pumpAndSettle();
      expect(find.text('Second text'), findsOneWidget);
      final mobile = await db.readingProgressDao.getByNovelId(work.workId);
      final remote = await db.readingProgressDao.getByNovelId(
        readingProgressKey(work),
      );
      expect(mobile?.chapterId, 'chapter_test');
      expect(mobile?.scrollOffset, 45);
      expect(remote?.chapterId, 'chapter_test');
      expect(remote?.scrollOffset, 45);
      await tester.tap(find.text('AI Assistant'));
      await tester.idle();
      final chat =
          observer.latest!.builder(tester.element(editor))
              as MobileNovelChatPage;
      expect(chat.work, work);
      expect(chat.chapterId, 'second');
      expect(chat.chapterTitle, 'Chapter two');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'loads body from chapter detail and reveals controls after a middle tap',
    (tester) async {
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      // 其他阅读用例也设置同样的全屏样式。重置平台侧缓存，独立验证首次发送。
      SystemChrome.handleAppLifecycleStateChanged(AppLifecycleState.detached);
      await tester.pump();
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      tester.view.physicalSize = const Size(390, 844);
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
              ).overrideWith((ref) => Stream.value([_chapter(content: '')])),
              chapterContentByIdProvider((
                work: localWorkRef('reading_test_novel'),
                chapterId: 'chapter_test',
              )).overrideWith(
                (ref) => Stream.value(_chapter(content: 'Reader content')),
              ),
            ],
            child: const MobileReadingPage(
              novelId: 'reading_test_novel',
              novelTitle: 'A long work title',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(batteryStateMethodCalls, contains('listen'));
      expect(systemUiModes, contains('SystemUiMode.immersiveSticky'));
      expect(statusBarBrightnesses, contains('Brightness.light'));
      expect(tester.widget<SafeArea>(find.byType(SafeArea).first).top, isFalse);
      final content = find.text('\u3000\u3000Reader content');
      expect(content, findsOneWidget);
      final contextTitle = find.byKey(const ValueKey('reading-context-title'));
      expect(contextTitle, findsOneWidget);
      expect(tester.widget<Text>(contextTitle).data, 'Chapter one');
      expect(find.text('64%'), findsOneWidget);
      expect(find.byTooltip('Contents'), findsNothing);

      await tester.tapAt(const Offset(195, 420));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Contents'), findsOneWidget);
      expect(find.byTooltip('Reading Settings'), findsOneWidget);
      expect(find.byTooltip('Night mode'), findsOneWidget);
      expect(find.byTooltip('Exit Reading'), findsOneWidget);
      expect(tester.takeException(), isNull);

      systemUiModes.clear();
      await tester.tap(find.byTooltip('Reading Settings'));
      await tester.pumpAndSettle();

      expect(systemUiModes, contains('SystemUiMode.edgeToEdge'));

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      expect(systemUiModes, contains('SystemUiMode.immersiveSticky'));

      final initialBatteryReadCount = batteryReadCount;
      await tester.pump(const Duration(minutes: 1));
      await tester.pump();
      expect(batteryReadCount, greaterThan(initialBatteryReadCount));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      final pausedBatteryReadCount = batteryReadCount;
      await tester.pump(const Duration(minutes: 1));
      expect(batteryReadCount, pausedBatteryReadCount);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(batteryReadCount, greaterThan(pausedBatteryReadCount));

      systemUiModes.clear();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(batteryStateMethodCalls, contains('cancel'));
      expect(systemUiModes, ['SystemUiMode.edgeToEdge']);
      final disposedBatteryReadCount = batteryReadCount;
      await tester.pump(const Duration(minutes: 2));
      expect(batteryReadCount, disposedBatteryReadCount);
      debugDefaultTargetPlatformOverride = null;
    },
  );
}

const _batteryChannel = MethodChannel('dev.fluttercommunity.plus/battery');
const _batteryStateChannel = MethodChannel(
  'dev.fluttercommunity.plus/charging',
);
const _systemUiChannel = MethodChannel('flutter/platform', JSONMethodCodec());

class _DelayedProgress extends NovelReadingProgress {
  _DelayedProgress(this.ready);
  final Future<ReadingProgressData> ready;
  @override
  Future<ReadingProgressData> build(String novelId) => ready;
}

Chapter _chapter({
  required String content,
  String id = 'chapter_test',
  String title = 'Chapter one',
  String type = nodeTypeChapter,
  String? parentId,
}) {
  final now = DateTime(2026);
  return Chapter(
    id: id,
    type: type,
    parentId: parentId,
    volumeNum: type == nodeTypeVolume ? 1 : null,
    siblingOrder: 0,
    title: title,
    content: content,
    createdAt: now,
    updatedAt: now,
    deletedAt: notDeletedSentinel,
  );
}

class _ReadingObserver extends NavigatorObserver {
  MaterialPageRoute<void>? latest;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is MaterialPageRoute<void>) {
      latest = route;
    }
  }
}

Widget _wrap(Widget child, {NavigatorObserver? observer}) {
  return EasyLocalization(
    supportedLocales: const [Locale('en')],
    path: 'assets/translations',
    assetLoader: const MergingAssetLoader(),
    fallbackLocale: const Locale('en'),
    startLocale: const Locale('en'),
    child: Builder(
      builder: (context) {
        return RevericTheme(
          data: RevericThemeData.reveric,
          child: MaterialApp(
            navigatorObservers: [?observer],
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
