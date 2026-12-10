// 职责: 验证桌面新建表单按入口锁定小说 / 剧本、横幅换成对应入口，改编横幅选原著后按原著预填。
// 关联文件:
//   lib/desktop/widgets/novel_form_dialog.dart
//   lib/shared/providers/dictionary_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
// 遵循的 Rules:
//   .agents/rules/testing.md

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/shared/components/dialog_feedback.dart';
import 'package:reveric/shared/components/reveric_select.dart';
import 'package:reveric/desktop/widgets/novel_form_dialog.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/dictionary_providers.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() => rootBundle.clear());

  testWidgets('work kind is locked to the entry and picks the banner', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // 小说库：快速开书横幅，没有计划集数，也没有类型切换。
    await _pumpDialog(tester, contentKindNovel);
    expect(find.text('New Novel'), findsOneWidget);
    expect(find.text('Quick Start'), findsOneWidget);
    expect(find.text('Planned episodes'), findsNothing);
    expect(find.text('Screenplay'), findsNothing);

    // 剧本库：同一槽位换成从小说改编，作者行并入计划集数。
    await _pumpDialog(tester, contentKindScreenplay);
    expect(find.text('New Screenplay'), findsOneWidget);
    expect(find.text('Quick Start'), findsNothing);
    expect(find.text('Adapt a novel'), findsOneWidget);
    expect(find.text('Planned episodes'), findsOneWidget);
    expect(find.text('Novel'), findsNothing);

    // 书架上没有小说时，横幅里的原著下拉提示空书架。
    expect(find.text('No novels on your shelf yet'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('picking a source in the adapt banner prefills the form', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await _pumpDialog(
      tester,
      contentKindScreenplay,
      novels: [_novel('a', '南渡记'), _novel('b', '北归记')],
    );

    Future<void> pickSource(String title) async {
      await tester.tap(find.byType(RevericSelect<String?>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(title).last);
      await tester.pumpAndSettle();
    }

    await pickSource('南渡记');
    expect(find.text('南渡记 (Screenplay)'), findsOneWidget);
    expect(find.text('南渡记的简介'), findsOneWidget);
    // 原著只在横幅里选，左栏不再重复一个「改编自小说」。
    expect(find.text('Adapted from'), findsNothing);

    // 换原著：上一本带入、用户没动过的字段跟着换。
    await pickSource('北归记');
    expect(find.text('北归记 (Screenplay)'), findsOneWidget);
    expect(find.text('北归记的简介'), findsOneWidget);

    // 用户改过的标题不被覆盖。
    await tester.enterText(find.text('北归记 (Screenplay)'), 'My title');
    await tester.pumpAndSettle();
    await pickSource('南渡记');
    expect(find.text('My title'), findsOneWidget);
    expect(find.text('南渡记的简介'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}

Future<void> _pumpDialog(
  WidgetTester tester,
  String contentKind, {
  List<Novel> novels = const <Novel>[],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        novelCategoriesProvider.overrideWith((ref) async => const <String>[]),
        novelTagsProvider.overrideWith((ref) async => const <String>[]),
        novelsProvider(localSource).overrideWith((ref) => Stream.value(novels)),
      ],
      child: EasyLocalization(
        supportedLocales: const [Locale('en')],
        path: 'assets/translations',
        assetLoader: const MergingAssetLoader(),
        fallbackLocale: const Locale('en'),
        startLocale: const Locale('en'),
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.revericLocalizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            theme: RevericThemeData.reveric.toThemeData(),
            home: RevericTheme(
              data: RevericThemeData.reveric,
              child: DialogFeedback.scope(
                builder: (_) => NovelFormDialog.create(
                  key: ValueKey(contentKind),
                  initialContentKind: contentKind,
                  onQuickStart: () {},
                  onSubmit:
                      ({
                        required title,
                        required authorName,
                        required description,
                        required category,
                        required type,
                        required contentKind,
                        required plannedEpisodeCount,
                        required sourceNovelId,
                        required coverSourcePath,
                        required removeCover,
                        required tags,
                      }) async => true,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Novel _novel(String id, String title) => Novel(
  id: id,
  title: title,
  authorName: '',
  description: '$title的简介',
  draft: false,
  category: '',
  tags: const <String>[],
  status: '',
  type: '',
  contentKind: contentKindNovel,
  wordCount: 0,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  deletedAt: notDeletedSentinel,
);
