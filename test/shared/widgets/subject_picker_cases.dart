// 职责: 验证主体选择器在移动端底部/侧边弹层与桌面弹窗间切换，并保留筛选、搜索和选中返回。
// 关联文件:
//   lib/shared/widgets/subject_picker.dart
//   lib/shared/services/subjects.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/entity.json
//   assets/translations/en/workspace.json
//   assets/translations/en/common.json
// 遵循的 Rules:
//   .agents/rules/testing.md
//   .agents/rules/i18n.md
import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/mobile/widgets/sheet.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/models/subject.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/subject_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_asset_loader.dart';

Widget _wrap(Widget child, {required TargetPlatform platform}) {
  return EasyLocalization(
    supportedLocales: const [Locale('en')],
    path: 'assets/translations',
    assetLoader: const TestMergingAssetLoader(),
    fallbackLocale: const Locale('en'),
    startLocale: const Locale('en'),
    child: Builder(
      builder: (context) => MaterialApp(
        localizationsDelegates: context.revericLocalizationDelegates,
        supportedLocales: context.supportedLocales,
        locale: context.locale,
        theme: RevericThemeData.reveric.toThemeData(platform: platform),
        builder: (_, routeChild) =>
            RevericTheme(data: RevericThemeData.reveric, child: routeChild!),
        home: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  late NovelContentDatabase db;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() async {
    rootBundle.clear();
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    for (final (id, type, title) in [
      ('guild', entityTypeFaction, 'Guild'),
      ('wolf', entityTypeCreature, 'Wolf'),
      ('blade', entityTypeItem, 'Blade'),
      ('spark', entityTypeSkill, 'Spark'),
    ]) {
      await db
          .into(db.items)
          .insert(ItemsCompanion.insert(id: id, type: type, title: title));
    }
  });
  tearDown(() => db.close());

  testWidgets(
    'android portrait subject picker uses a bottom sheet and filters',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      String? selected = 'pending';
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                selected = await showSubjectPicker(
                  context,
                  db: db,
                  kind: SubjectKind.compendium,
                );
              },
              child: const Text('Open picker'),
            ),
          ),
          platform: TargetPlatform.android,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();

      expect(find.byType(MobileSheetScaffold), findsOneWidget);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        tester.getSize(find.byType(MobileSheetScaffold)).height,
        lessThanOrEqualTo(844 * .78 + 1),
      );
      expect(find.text('Compendium'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Factions 1'), findsOneWidget);

      await tester.tap(find.text('Factions 1'));
      await tester.pumpAndSettle();
      expect(find.text('Guild'), findsOneWidget);
      expect(find.text('Wolf'), findsNothing);
      await tester.tap(find.text('Guild'));
      await tester.pumpAndSettle();
      expect(selected, 'guild');
      expect(find.byType(MobileSheetScaffold), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('android landscape subject picker uses a side sheet and fits', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      _wrap(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showSubjectPicker(
              context,
              db: db,
              kind: SubjectKind.compendium,
            ),
            child: const Text('Open picker'),
          ),
        ),
        platform: TargetPlatform.android,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open picker'));
    await tester.pumpAndSettle();

    expect(find.byType(MobileSheetScaffold), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      tester.getSize(find.byType(MobileSheetScaffold)).width,
      lessThanOrEqualTo(RevericSizes.mobileWideSideSheetWidth + 1),
    );
    expect(find.text('Compendium'), findsOneWidget);
    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).autofocus, isFalse);
    await tester.enterText(field, 'wolf');
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 210);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -280));
    await tester.pumpAndSettle();
    expect(find.text('Guild'), findsNothing);
    expect(find.text('Wolf').hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(find.text('Wolf')).dy, lessThanOrEqualTo(180));
    await tester.tap(find.text('Wolf'));
    await tester.pumpAndSettle();
    expect(find.byType(MobileSheetScaffold), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('desktop subject picker stays in a dialog', (tester) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? selected = 'pending';
    await tester.pumpWidget(
      _wrap(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selected = await showSubjectPicker(
                context,
                db: db,
                kind: SubjectKind.compendium,
              );
            },
            child: const Text('Open picker'),
          ),
        ),
        platform: TargetPlatform.macOS,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open picker'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(MobileSheetScaffold), findsNothing);
    await tester.tap(find.text('Factions 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guild'));
    await tester.pumpAndSettle();
    expect(selected, 'guild');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
