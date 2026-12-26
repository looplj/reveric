// 职责: 验证 Diff 详情在桌面保持弹窗、移动端进入底部弹层，长内容可滚动并能关闭。
// 关联文件:
//   lib/shared/widgets/ai/diff/diff_detail_dialog.dart
//   lib/shared/widgets/ai/diff/diff_view.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
// 遵循的 Rules:
//   .agents/rules/testing.md
//   .agents/rules/i18n.md
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/mobile/widgets/sheet.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/ai/diff/diff_detail_dialog.dart';
import 'package:reveric/shared/widgets/ai/diff/diff_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../helpers/test_asset_loader.dart';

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
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() => rootBundle.clear());

  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets('$platform diff detail uses adaptive surface and scrolls', (
      tester,
    ) async {
      final size = platform == TargetPlatform.android
          ? const Size(390, 844)
          : const Size(1280, 900);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final oldText = [
        'old header',
        for (var i = 0; i < 80; i++) 'old line $i',
      ].join('\n');
      final newText = [
        'new header',
        for (var i = 0; i < 80; i++) 'new line $i',
      ].join('\n');

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => DiffDetailDialog.show(
                context,
                oldText: oldText,
                newText: newText,
                title: 'lib/main.dart',
                label: 'Edit',
              ),
              child: const Text('Open diff'),
            ),
          ),
          platform: platform,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open diff'));
      await tester.pumpAndSettle();

      if (platform == TargetPlatform.android) {
        expect(find.byType(MobileSheetScaffold), findsOneWidget);
        expect(find.byType(BottomSheet), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        expect(
          tester.getSize(find.byType(MobileSheetScaffold)).height,
          lessThanOrEqualTo(844 * .78 + 1),
        );
      } else {
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.byType(MobileSheetScaffold), findsNothing);
      }
      expect(find.text('lib/main.dart'), findsOneWidget);
      expect(find.text('Edit'), findsOneWidget);
      expect(find.byType(AiDiffView), findsOneWidget);

      final scrollable = find
          .descendant(
            of: find.byType(DiffDetailDialog),
            matching: find.byType(Scrollable),
          )
          .first;
      expect(tester.state<ScrollableState>(scrollable).position.pixels, 0);
      await tester.drag(scrollable, const Offset(0, -320));
      await tester.pumpAndSettle();
      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        greaterThan(0),
      );

      if (platform == TargetPlatform.android) {
        await tester.tap(find.byTooltip('Close'));
      } else {
        await tester.tap(find.text('Close'));
      }
      await tester.pumpAndSettle();
      expect(find.byType(DiffDetailDialog), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }
}
