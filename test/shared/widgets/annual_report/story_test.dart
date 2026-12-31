// 职责: 验证年度回顾双端翻页、稀疏数据、年度切换、主题及分享隐私。
// 关联文件:
//   lib/shared/widgets/annual_report/story.dart
//   lib/shared/widgets/annual_report/entry.dart
//   lib/shared/widgets/annual_report/card.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json

import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
// 使用项目锁定的文件选择器平台接口，测试时不弹出系统窗口。
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:reveric/shared/services/annual_card_orchestrator.dart';
import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/shared/components/reveric_checkbox.dart';
import 'package:reveric/shared/components/reveric_select.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/annual_report.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/widgets/settings/usage_view.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/app_background.dart';
import 'package:reveric/shared/widgets/annual_report/card.dart';
import 'package:reveric/shared/widgets/annual_report/charts.dart';
import 'package:reveric/shared/widgets/annual_report/entry.dart';
import 'package:reveric/shared/widgets/annual_report/story.dart';
import 'package:reveric/shared/widgets/media_asset_image.dart';
import 'package:reveric/shared/widgets/production/asset_thumbnail.dart'
    show AssetFileImage;
import 'package:qr_flutter/qr_flutter.dart';
import '../../../desktop/director/harness.dart' show initializeDirectorTest;

Widget wrap(
  Widget child,
  TargetPlatform platform, {
  RevericThemeData theme = RevericThemeData.reveric,
  Locale locale = const Locale('en'),
}) => EasyLocalization(
  supportedLocales: [locale],
  startLocale: locale,
  fallbackLocale: locale,
  path: 'assets/translations',
  assetLoader: const MergingAssetLoader(),
  child: Builder(
    builder: (context) => MaterialApp(
      localizationsDelegates: context.revericLocalizationDelegates,
      supportedLocales: context.supportedLocales,
      locale: context.locale,
      theme: theme.toThemeData(platform: platform),
      builder: (context, child) => RevericTheme(data: theme, child: child!),
      home: Scaffold(body: child),
    ),
  ),
);
AnnualReport fixture({String? cover, String? secondCover}) {
  final r = AnnualReport(2026)
    ..add(
      ReportWork(
        id: 'a',
        title: 'Private title',
        coverAssetId: cover,
        created: true,
        screenplay: false,
        days: {DateTime.utc(2026, 12, 31): (chapters: 3, words: 2450)},
        characters: 2,
        names: ['A', 'B'],
        places: 3,
        items: 2,
        hints: 1,
        resolved: 1,
        thread: (title: 'Secret', setup: 1, payoff: 3),
        chats: [(title: 'Private chat', sent: 2, messages: 4)],
      ),
    )
    ..add(
      ReportWork(
        id: 'b',
        title: 'Second',
        coverAssetId: secondCover,
        created: true,
        screenplay: true,
        episodes: 1,
        scenes: 2,
      ),
    )
    ..input = 400
    ..output = 300
    ..requests = 4
    ..aiDays = 2;
  r.models['Model'] = 4;
  r.sources['chat'] = 700;
  return r;
}

class _Picker extends FileSelectorPlatform {
  String? path;
  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    expect(options.suggestedName, 'Reveric-2026.png');
    return path == null ? null : FileSaveLocation(path!);
  }
}

void main() {
  setUpAll(initializeDirectorTest);
  setUp(() => rootBundle.clear());
  testWidgets(
    'book pages use the work cover at responsive sizes and keep the jacket for missing assets',
    (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final coverFile = File('assets/images/demo/novel_cover.webp').absolute;
      await tester.binding.setSurfaceSize(const Size(880, 620));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mediaAssetFileProvider.overrideWith(
              (_, asset) => asset.assetId == 'a-cover'
                  ? AssetFileImage(coverFile, (asset: asset, version: '1'))
                  : null,
            ),
          ],
          child: wrap(
            ReportStory(
              report: fixture(cover: 'a-cover', secondCover: 'missing'),
              header: const SizedBox(height: 48),
              onRetry: () {},
            ),
            TargetPlatform.macOS,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open my year'));
      await tester.pumpAndSettle();
      final cover = find.byWidgetPredicate(
        (w) => w is MediaAssetImage && w.assetId == 'a-cover',
      );
      final image = find.descendant(of: cover, matching: find.byType(Image));
      expect(tester.widget<Image>(image).fit, BoxFit.contain);
      expect(find.text('Private title'), findsNothing);
      final wide = tester.getSize(cover);
      expect(wide.width, greaterThan(230));
      expect(wide.height, lessThan(400));
      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpAndSettle();
      expect(tester.getSize(cover).width, 200);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(image, findsOneWidget);
      expect(find.text('Second'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Your featured work'));
      await tester.pumpAndSettle();
      expect(image, findsOneWidget);
      tester
          .widget<RevericSelect<String>>(find.byType(RevericSelect<String>))
          .onChanged('b');
      await tester.pumpAndSettle();
      expect(cover, findsNothing);
      expect(
        find.descendant(
          of: find.byType(MediaAssetImage),
          matching: find.text('Second'),
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.linux,
    TargetPlatform.windows,
    TargetPlatform.macOS,
  ]) {
    testWidgets('home dismissal follows the report year on $platform', (
      tester,
    ) async {
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      await tester.binding.setSurfaceSize(
        platform == TargetPlatform.android || platform == TargetPlatform.iOS
            ? const Size(320, 568)
            : const Size(880, 620),
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Future<void> show(DateTime now, {bool seasonal = true}) async {
        await tester.pumpWidget(
          ProviderScope(
            // 换掉整个容器，验证重新打开后仍从本地库读取关闭记录。
            key: UniqueKey(),
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              appBackgroundActiveProvider.overrideWithValue(false),
            ],
            child: wrap(
              AnnualReportEntry(seasonal: seasonal, clock: () => now),
              platform,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      final banner = find.text('Your 2026 writing year');
      await show(DateTime(2026, 12, 31));
      expect(banner, findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
      expect(find.byType(RevericSelect<int>), findsNothing);
      expect(tester.getSize(find.byType(AnnualReportEntry)).height, 0);

      await show(DateTime(2027, 1, 1));
      expect(banner, findsNothing);
      await show(DateTime(2027, 1, 1), seasonal: false);
      expect(banner, findsOneWidget);
      expect(find.byTooltip('Close'), findsNothing);
      await show(DateTime(2027, 11, 30));
      expect(find.byTooltip('Close'), findsNothing);
      await show(DateTime(2027, 12, 1));
      expect(find.text('Your 2027 writing year'), findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
    testWidgets('all 15 pages and private card on $platform', (tester) async {
      final mobile =
          platform == TargetPlatform.android || platform == TargetPlatform.iOS;
      await tester.binding.setSurfaceSize(
        mobile ? const Size(320, 568) : const Size(880, 620),
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        wrap(
          ReportStory(
            report: fixture(),
            header: const SizedBox(height: 48),
            onRetry: () {},
          ),
          platform,
        ),
      );
      await tester.pumpAndSettle();
      for (var i = 1; i <= 15; i++) {
        expect(find.text('$i / 15'), findsOneWidget);
        if (i == 5) {
          expect(find.byType(WritingCalendar), findsOneWidget);
        }
        if (i == 10) {
          expect(find.text('Private chat'), findsOneWidget);
        }
        if (i == 13) {
          final select = tester.widget<RevericSelect<String>>(
            find.byType(RevericSelect<String>),
          );
          select.onChanged('b');
          await tester.pumpAndSettle();
          expect(find.textContaining('Scenes'), findsOneWidget);
        }
        if (i < 15) {
          if (i == 1 && mobile) {
            await tester.fling(
              find.byType(ReportStory),
              const Offset(-200, 0),
              600,
            );
          } else {
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          }
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      }
      await tester.tap(find.text('Create a keepsake'));
      await tester.pumpAndSettle();
      expect(find.byType(AnnualCard), findsOneWidget);
      final poster = find.byType(AnnualCard);
      for (final label in [
        'Words in new chapters',
        '2,450',
        'Awarded the title of',
      ]) {
        expect(
          find.descendant(of: poster, matching: find.text(label)),
          findsOneWidget,
        );
      }
      expect(find.text('Second'), findsNothing);
      expect(find.text('Private chat'), findsNothing);
      await tester.ensureVisible(find.byType(RevericCheckbox));
      await tester.tap(find.byType(RevericCheckbox));
      await tester.pumpAndSettle();
      expect(find.text('Featured work: Second'), findsOneWidget);
      expect(
        find.descendant(of: poster, matching: find.text('2,450')),
        findsOneWidget,
      );
      expect(find.text('Your 2026 writing year'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('15 / 15'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }
  testWidgets(
    'card renders a PNG and desktop export distinguishes cancellation and write failure',
    (tester) async {
      final old = FileSelectorPlatform.instance;
      final picker = _Picker();
      FileSelectorPlatform.instance = picker;
      addTearDown(() => FileSelectorPlatform.instance = old);
      final r = fixture()
        ..missing = 1
        ..add(
          ReportWork(
            id: 'c',
            title: '另一部作品',
            created: true,
            screenplay: false,
            days: {DateTime.utc(2026, 6): (chapters: 2, words: 1000000)},
          ),
        );
      await tester.pumpWidget(
        wrap(
          AnnualCard(report: r, work: r.works.first),
          TargetPlatform.macOS,
          locale: const Locale('zh', 'CN'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(RevericCheckbox));
      await tester.tap(find.byType(RevericCheckbox));
      await tester.pumpAndSettle();
      final card = find.descendant(
        of: find.byType(AnnualCard),
        matching: find.byWidgetPredicate(
          (widget) => widget is RepaintBoundary && widget.key is GlobalKey,
        ),
      );
      for (final label in [
        '2026 年度创作报告',
        '年度创作称号',
        '新章字数',
        '1,002,450',
        '写作天数',
        '新建章节',
        '代表作《Private title》',
        '颁发：Reveric 编辑部',
      ]) {
        expect(
          find.descendant(of: card, matching: find.textContaining(label)),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(of: card, matching: find.byType(QrImageView)),
        findsOneWidget,
      );
      final target = tester.renderObject<RenderRepaintBoundary>(card);
      await tester.runAsync(() async {
        final image = await target.toImage(pixelRatio: 3);
        try {
          expect(image.width, 1080);
          expect(image.height, 1800);
          final png = (await image.toByteData(
            format: ui.ImageByteFormat.png,
          ))!.buffer.asUint8List();
          final export = AnnualCardOrchestrator();
          expect(await export.export(png, 2026), isFalse);
          final dir = await Directory.systemTemp.createTemp('annual_test_');
          try {
            final file = File('${dir.path}/年度.png');
            picker.path = file.path;
            expect(await export.export(png, 2026), isTrue);
            expect(await file.readAsBytes(), png);
            picker.path = dir.path;
            await expectLater(
              export.export(png, 2026),
              throwsA(isA<FileSystemException>()),
            );
          } finally {
            await dir.delete(recursive: true);
          }
        } finally {
          image.dispose();
        }
      });
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'Chinese report skips unsupported pages and stops autoplay in contents',
    (tester) async {
      final r = AnnualReport(2026)
        ..add(
          const ReportWork(
            id: '1',
            title: '海',
            created: true,
            screenplay: false,
          ),
        );
      await tester.pumpWidget(
        wrap(
          ReportStory(report: r, header: const SizedBox(), onRetry: () {}),
          TargetPlatform.android,
          locale: const Locale('zh', 'CN'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 / 5'), findsOneWidget);
      await tester.tap(find.byTooltip('自动播放'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.text('2 / 5'), findsOneWidget);
      await tester.tap(find.byTooltip('目录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('年度代表作'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 10));
      expect(find.text('3 / 5'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.linux,
    TargetPlatform.windows,
    TargetPlatform.macOS,
  ]) {
    testWidgets(
      'entry loads an empty snapshot and switches to a populated year on $platform',
      (tester) async {
        final mobile =
            platform == TargetPlatform.android ||
            platform == TargetPlatform.iOS;
        await tester.binding.setSurfaceSize(
          mobile ? const Size(320, 568) : const Size(1800, 1000),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final db = AppDatabase.forTest(NativeDatabase.memory());
        addTearDown(db.close);
        final current = DateTime.now();
        final first = current.month == 1 ? current.year - 1 : current.year;
        final previous = first - 1;
        final time = DateTime(previous, 7).millisecondsSinceEpoch ~/ 1000;
        await db.customStatement(
          "INSERT INTO novels (id,title,description,created_at,updated_at) VALUES ('work',?,'',?,?)",
          [
            'The long title of the book in this year’s library ' * 4,
            time,
            time,
          ],
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              appBackgroundActiveProvider.overrideWithValue(false),
            ],
            child: wrap(
              const AnnualReportEntry(),
              platform,
              theme: RevericThemeData.revericDark,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byType(AnnualReportEntry));
        await tester.pumpAndSettle(
          const Duration(milliseconds: 100),
          EnginePhase.sendSemanticsUpdate,
          const Duration(seconds: 4),
        );
        expect(find.text('No records for this year yet.'), findsOneWidget);
        expect(find.text('Your writing year'), findsOneWidget);
        final select = tester.widget<RevericSelect<int>>(
          find.byType(RevericSelect<int>),
        );
        expect(select.items.map((i) => i.value), contains(previous));
        await tester.tap(find.byType(RevericSelect<int>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('$previous').last);
        await tester.pumpAndSettle();
        expect(find.byType(ReportStory), findsOneWidget);
        expect(find.byType(Dialog), mobile ? findsNothing : findsOneWidget);
        final story = find.byType(ReportStory);
        expect(
          RevericTheme.of(tester.element(story)),
          RevericThemeData.revericDark,
        );
        final expected = mobile ? const Size(320, 568) : const Size(880, 620);
        expect(tester.getSize(story), expected);
        expect(find.text('Your writing year'), findsOneWidget);
        await tester.tap(find.text('Open my year'));
        await tester.pumpAndSettle();
        expect(find.text('2 / 5'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(find.text('3 / 5'), findsOneWidget);
        expect(find.text('Your writing year'), findsOneWidget);
        expect(tester.getSize(story), expected);
        if (!mobile) {
          await tester.tap(find.byTooltip('Contents'));
          await tester.pumpAndSettle();
          expect(tester.getSize(story), expected);
          await tester.binding.setSurfaceSize(const Size(1100, 750));
          await tester.pumpAndSettle();
          expect(tester.getSize(story), expected);
          await tester.binding.setSurfaceSize(const Size(740, 550));
          await tester.pumpAndSettle();
          expect(tester.getSize(story).width, lessThan(740));
          expect(tester.getSize(story).height, lessThan(550));
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.byType(ReportStory), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }
  testWidgets('usage overview opens an AI-only report without work data', (
    tester,
  ) async {
    final db = AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(db.close);
    final now = DateTime.now();
    final year = now.month == 1 ? now.year - 1 : now.year;
    final t = DateTime(year, 1, 1).millisecondsSinceEpoch ~/ 1000;
    await db.customStatement(
      "INSERT INTO ai_usages (id,provider_id,model,source,input_tokens,output_tokens,created_at) VALUES ('one','p','Private model','plugin',10,4,?)",
      [t],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appSettingsDatabaseProvider.overrideWithValue(db),
        ],
        child: wrap(const UsageView(showHeader: false), TargetPlatform.macOS),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Your $year writing year'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 5'), findsOneWidget);
    await tester.tap(find.text('Open my year'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(ReportStory),
        matching: find.text('Private model'),
      ),
      findsWidgets,
    );
    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(ReportStory),
        matching: find.text('Plugins'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.bySemanticsLabel('Epilogue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create a keepsake'));
    await tester.pumpAndSettle();
    final card = find.byType(AnnualCard);
    expect(
      find.descendant(of: card, matching: find.text('AI requests')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('Private model')),
      findsNothing,
    );
    expect(
      find.descendant(of: card, matching: find.byType(RevericCheckbox)),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
