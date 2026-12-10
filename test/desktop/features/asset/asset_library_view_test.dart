// 职责: 验证统一媒体资产库视图的全局与作品级筛选、状态切换、分页和添加到画布回调。
// 关联文件:
//   lib/desktop/features/asset/asset_library_view.dart
//   lib/shared/database/daos/asset_dao.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/providers/production_media.dart
// 遵循的 Rules:
//   .agents/rules/testing.md
//   .agents/rules/i18n.md
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/desktop/features/asset/asset_library_view.dart';
import 'package:reveric/shared/components/reveric_filter_chip.dart';
import 'package:reveric/shared/components/reveric_search_field.dart';
import 'package:reveric/shared/database/app_database.dart'
    show AppDatabase, AssetRow, AssetsCompanion;
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/novel.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/production/builtin_voices.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/app_background.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory root;
  late AppDatabase db;
  late MediaLibraryService library;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  setUp(() {
    rootBundle.clear();
    root = Directory.systemTemp.createTempSync('asset-library-view-');
    db = AppDatabase.forTest(NativeDatabase.memory());
    library = MediaLibraryService(db, MediaService(FfmpegRunner()), root);
  });

  tearDown(() async {
    await db.close();
    if (root.existsSync()) {
      root.deleteSync(recursive: true);
    }
  });

  String writeDummyAssetFile(String relativePath) {
    final file = File(p.join(root.path, relativePath));
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(const [1, 2, 3, 4]);
    return relativePath;
  }

  Widget wrap(Widget child, {List<Novel> works = const []}) {
    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        mediaLibraryServiceProvider.overrideWithValue(library),
        novelsProvider(localSource).overrideWith((ref) => Stream.value(works)),
        appBackgroundActiveProvider.overrideWith((ref) => false),
      ],
      child: EasyLocalization(
        supportedLocales: const [Locale('en')],
        path: 'assets/translations',
        assetLoader: const MergingAssetLoader(),
        fallbackLocale: const Locale('en'),
        startLocale: const Locale('en'),
        child: Builder(
          builder: (context) {
            return MaterialApp(
              localizationsDelegates: context.revericLocalizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              theme: RevericThemeData.reveric.toThemeData(),
              home: RevericTheme(
                data: RevericThemeData.reveric,
                child: Scaffold(body: child),
              ),
            );
          },
        ),
      ),
    );
  }

  testWidgets(
    'global mode starts in the asset library, can show all assets, and filters favorites',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime(2026, 6, 1);
      final works = [
        Novel(
          id: 'script_1',
          title: 'Starfall Script',
          description: '',
          authorName: '',
          category: '',
          type: 'original',
          tags: const [],
          wordCount: 0,
          status: 'writing',
          draft: false,
          contentKind: contentKindScreenplay,
          createdAt: now,
          updatedAt: now,
          deletedAt: DateTime.fromMillisecondsSinceEpoch(0),
        ),
      ];

      final p1 = writeDummyAssetFile('file_workspaces/script_1/audio/bgm.mp3');
      final p2 = writeDummyAssetFile('file_workspaces/shared/audio/sfx.mp3');
      final p3 = writeDummyAssetFile('file_workspaces/script_1/images/art.png');

      await tester.runAsync(() async {
        await db.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: 'a1',
            type: 'audio',
            name: const Value('bgm.mp3'),
            novelId: const Value('script_1'),
            purpose: 'production.generated',
            path: Value(p1),
            inLibrary: const Value(false),
            favorite: const Value(false),
            content: const Value(
              AudioAssetContent(mimeType: 'audio/mpeg', durationMs: 4000),
            ),
            createdAt: Value(now),
          ),
        );
        await db.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: 'a2',
            type: 'audio',
            name: const Value('sfx.mp3'),
            novelId: const Value(null),
            purpose: 'library.general',
            path: Value(p2),
            inLibrary: const Value(true),
            favorite: const Value(true),
            content: const Value(
              AudioAssetContent(mimeType: 'audio/mpeg', durationMs: 2000),
            ),
            createdAt: Value(now.add(const Duration(minutes: 1))),
          ),
        );
        await db.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: 'a3',
            type: 'image',
            name: const Value('art.png'),
            novelId: const Value('script_1'),
            purpose: 'production.generated',
            path: Value(p3),
            inLibrary: const Value(false),
            content: const Value(
              ImageAssetContent(mimeType: 'image/png', width: 640, height: 480),
            ),
            createdAt: Value(now.add(const Duration(minutes: 2))),
          ),
        );
      });

      await tester.pumpWidget(
        wrap(const AssetLibraryView(pageSize: 2), works: works),
      );
      await tester.pumpAndSettle();

      final chips = find.byType(RevericFilterChip);
      Iterable<String> selectedChips() => tester
          .widgetList<RevericFilterChip>(chips)
          .where((chip) => chip.selected)
          .map((chip) => chip.label);
      expect(selectedChips(), ['All', 'In library']);
      expect(find.text('1 assets'), findsOneWidget);
      expect(find.text('sfx.mp3'), findsOneWidget);
      expect(find.text('art.png'), findsNothing);
      expect(find.text('bgm.mp3'), findsNothing);

      // 类型与状态互不影响：切到音频不改变「已入库」，切回全部类型再关掉状态开关。
      await tester.tap(find.widgetWithText(RevericFilterChip, 'Audio'));
      await tester.pumpAndSettle();
      expect(selectedChips(), ['Audio', 'In library']);
      await tester.tap(find.widgetWithText(RevericFilterChip, 'All'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(RevericFilterChip, 'In library'));
      await tester.pumpAndSettle();

      expect(selectedChips(), ['All']);
      expect(find.text('3 assets'), findsOneWidget);
      expect(find.text('art.png'), findsOneWidget);
      expect(find.text('sfx.mp3'), findsOneWidget);
      expect(find.text('bgm.mp3'), findsNothing);
      expect(find.text('Load more'), findsOneWidget);

      await tester.tap(find.text('Load more'));
      await tester.pumpAndSettle();
      expect(find.text('bgm.mp3'), findsOneWidget);

      await tester.tap(find.widgetWithText(RevericFilterChip, 'Favorites'));
      await tester.pumpAndSettle();
      expect(find.text('sfx.mp3'), findsOneWidget);
      expect(find.text('art.png'), findsNothing);
      expect(find.text('bgm.mp3'), findsNothing);

      // 在收藏筛选下取消收藏：卡片从列表消失，详情栏保持打开并可重新收藏。
      await tester.tap(find.byKey(const ValueKey('asset_library_card_a2')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from favorites'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('asset_library_card_a2')), findsNothing);
      expect(find.text('Add to favorites'), findsOneWidget);
      final updated = await tester.runAsync(() => db.assetDao.getAsset('a2'));
      expect(updated?.favorite, isFalse);

      // 筛选结果为空时提供清除筛选，而不是引导导入。
      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();
      expect(selectedChips(), ['All']);
      expect(find.text('3 assets'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'work compact mode scopes to current work, switches to shared, and triggers addToCanvas',
    (tester) async {
      tester.view.physicalSize = const Size(520, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime(2026, 6, 1);
      final pOwn = writeDummyAssetFile(
        'file_workspaces/canvas_1/audio/own.mp3',
      );
      final pShared = writeDummyAssetFile(
        'file_workspaces/shared/audio/pub.mp3',
      );
      final pOther = writeDummyAssetFile(
        'file_workspaces/other/audio/other.mp3',
      );

      await tester.runAsync(() async {
        await db.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: 'own',
            type: 'audio',
            name: const Value('own.mp3'),
            novelId: const Value('canvas_1'),
            purpose: 'production.generated',
            path: Value(pOwn),
            content: const Value(
              AudioAssetContent(mimeType: 'audio/mpeg', durationMs: 3000),
            ),
            createdAt: Value(now),
          ),
        );
        await db.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: 'pub',
            type: 'audio',
            name: const Value('pub.mp3'),
            novelId: const Value(null),
            purpose: 'library.general',
            path: Value(pShared),
            inLibrary: const Value(true),
            content: const Value(
              AudioAssetContent(mimeType: 'audio/mpeg', durationMs: 3000),
            ),
            createdAt: Value(now.add(const Duration(minutes: 1))),
          ),
        );
        await db.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: 'other',
            type: 'audio',
            name: const Value('other.mp3'),
            novelId: const Value('other'),
            purpose: 'production.generated',
            path: Value(pOther),
            content: const Value(
              AudioAssetContent(mimeType: 'audio/mpeg', durationMs: 3000),
            ),
            createdAt: Value(now.add(const Duration(minutes: 2))),
          ),
        );
      });

      final placed = <String>[];
      await tester.pumpWidget(
        wrap(
          AssetLibraryView(
            fixedNovelId: 'canvas_1',
            compact: true,
            onAddToCanvas: (AssetRow asset) async {
              placed.add(asset.id);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 默认仅展示当前作品资产
      expect(find.text('own.mp3'), findsOneWidget);
      expect(find.text('pub.mp3'), findsNothing);
      expect(find.text('other.mp3'), findsNothing);

      // 选中并点击卡片上的「Add to canvas」按钮
      await tester.tap(find.byKey(const ValueKey('asset_library_card_own')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add to canvas'));
      await tester.pumpAndSettle();
      expect(placed, ['own']);

      // 切换到 Current + Shared 后可以看到共享资产，仍看不到其他作品
      await tester.tap(find.text('Current + Shared'));
      await tester.pumpAndSettle();
      expect(find.text('own.mp3'), findsOneWidget);
      expect(find.text('pub.mp3'), findsOneWidget);
      expect(find.text('other.mp3'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'search finds protected bundled voices by their translated names',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final voice = productionBuiltinVoices.first;
      final path = writeDummyAssetFile(
        'file_workspaces/shared/audio/builtin_voice_${voice.id}.wav',
      );
      await tester.runAsync(() async {
        await db.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: voice.assetId,
            type: 'audio',
            name: Value(voice.defaultName),
            novelId: const Value(null),
            purpose: 'production.upload',
            source: const Value('bundled'),
            path: Value(path),
            inLibrary: const Value(true),
            content: Value(
              AudioAssetContent(
                mimeType: 'audio/wav',
                durationMs: voice.durationMs,
              ),
            ),
          ),
        );
      });

      await tester.pumpWidget(wrap(const AssetLibraryView()));
      await tester.pumpAndSettle();

      // 卡片展示本地化名称与 Built-in voices 来源标签。
      expect(find.text('Warm female'), findsOneWidget);
      expect(find.text('Built-in voices'), findsOneWidget);

      final search = find.descendant(
        of: find.byType(RevericSearchField),
        matching: find.byType(EditableText),
      );
      final card = find.byKey(ValueKey('asset_library_card_${voice.assetId}'));
      await tester.enterText(search, 'cool female');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(card, findsNothing);

      await tester.enterText(search, 'Warm female');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);

      // 选中后右侧详情栏不展示 Delete 和 Remove from library 按钮。
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(find.text('Delete'), findsNothing);
      expect(find.text('Remove from library'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
