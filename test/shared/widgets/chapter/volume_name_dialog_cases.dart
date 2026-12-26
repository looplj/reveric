// 职责: 验证分卷命名在桌面保持弹窗、移动端进入底部弹层，并正确返回新建或重命名结果。
// 关联文件:
//   lib/shared/widgets/chapter/volume_name_dialog.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/workspace.json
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
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/chapter/volume_name_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/test_asset_loader.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() => rootBundle.clear());

  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets(
      '$platform volume name uses adaptive surface and returns input',
      (tester) async {
        final size = platform == TargetPlatform.android
            ? const Size(390, 844)
            : const Size(1000, 800);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        late BuildContext hostContext;
        String? result = 'pending';
        await tester.pumpWidget(
          EasyLocalization(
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
                builder: (_, child) =>
                    RevericTheme(data: RevericThemeData.reveric, child: child!),
                home: Scaffold(
                  body: Builder(
                    builder: (innerContext) {
                      hostContext = innerContext;
                      return Column(
                        children: [
                          TextButton(
                            onPressed: () async {
                              result = await showVolumeNameDialog(
                                innerContext,
                                initialTitle: 'Harbor',
                              );
                            },
                            child: const Text('Open rename'),
                          ),
                          TextButton(
                            onPressed: () async {
                              result = await showVolumeNameDialog(innerContext);
                            },
                            child: const Text('Open create'),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open rename'));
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
        expect(
          find.text(hostContext.t(LocaleKeys.workspaceRenameVolume)),
          findsOneWidget,
        );
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'Harbor',
        );
        await tester.enterText(find.byType(TextField), '  Departure  ');
        await tester.tap(find.text(hostContext.t(LocaleKeys.commonRename)));
        await tester.pumpAndSettle();
        expect(result, 'Departure');
        expect(find.byType(TextField), findsNothing);

        await tester.tap(find.text('Open create'));
        await tester.pumpAndSettle();
        expect(
          find.text(hostContext.t(LocaleKeys.workspaceNewVolume)),
          findsOneWidget,
        );
        await tester.enterText(find.byType(TextField), 'Arrival');
        await tester.tap(find.text(hostContext.t(LocaleKeys.commonCreate)));
        await tester.pumpAndSettle();
        expect(result, 'Arrival');
        expect(find.byType(TextField), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }
}
