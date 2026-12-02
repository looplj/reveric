// 职责: 验证 Material 控件和业务文案共享当前语言。
// 关联文件:
//   lib/shared/localization/app_localization.dart
//   lib/shared/localization/merging_asset_loader.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/i18n.md

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  setUp(() => rootBundle.clear());

  testWidgets('Chinese Material and application delegates work together', (
    tester,
  ) async {
    const chinese = Locale('zh', 'CN');
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [chinese, Locale('en')],
        path: 'assets/translations',
        assetLoader: const MergingAssetLoader(),
        startLocale: chinese,
        fallbackLocale: chinese,
        child: Builder(
          builder: (context) => MaterialApp(
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.revericLocalizationDelegates,
            home: Builder(
              builder: (context) => Text(
                '${MaterialLocalizations.of(context).cancelButtonLabel} / '
                '${context.t(LocaleKeys.commonCancel)}',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('取消 / 取消'), findsOneWidget);
  });
}
