// 职责: 验证远程设备改名在桌面保持弹窗、移动端进入底部弹层，并在保存后提交新名称。
// 关联文件:
//   lib/shared/widgets/remote/remote_labels.dart
//   lib/shared/providers/remote_access_providers.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/en/common.json
// 遵循的 Rules:
//   .agents/rules/testing.md
//   .agents/rules/i18n.md
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/mobile/widgets/sheet.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:reveric/shared/providers/remote_access_providers.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/remote/remote_labels.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/test_asset_loader.dart';

class _FakeRemote extends RemoteAccess {
  String? renamed;

  @override
  RemoteState build() => const RemoteState(name: 'Workstation');

  @override
  Future<void> rename(String name) async {
    renamed = name;
    state = RemoteState(name: name);
  }
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() => rootBundle.clear());

  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets('$platform device rename uses adaptive surface and submits', (
      tester,
    ) async {
      final size = platform == TargetPlatform.android
          ? const Size(390, 844)
          : const Size(1000, 800);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final container = ProviderContainer(
        overrides: [remoteAccessProvider.overrideWith(_FakeRemote.new)],
      );
      addTearDown(container.dispose);
      late BuildContext hostContext;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: EasyLocalization(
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
                  body: Consumer(
                    builder: (innerContext, ref, _) {
                      hostContext = innerContext;
                      return TextButton(
                        onPressed: () => renameRemoteDevice(innerContext, ref),
                        child: const Text('Rename device'),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename device'));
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
        find.text(hostContext.t(LocaleKeys.settingsRemoteDeviceName)),
        findsOneWidget,
      );
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Workstation',
      );
      await tester.enterText(find.byType(TextField), 'Studio');
      await tester.tap(find.text(hostContext.t(LocaleKeys.commonSave)));
      await tester.pumpAndSettle();
      expect(
        (container.read(remoteAccessProvider.notifier) as _FakeRemote).renamed,
        'Studio',
      );
      expect(find.byType(TextField), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }
}
