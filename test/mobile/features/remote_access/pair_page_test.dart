// 职责: 验证手机手动配对、退出等待页时取消配对和撤销授权后的提示。
// 关联文件:
//   lib/mobile/features/remote_access/pair_page.dart
//   lib/mobile/features/remote_access/link_states.dart
//   lib/shared/services/remote_access/pairing.dart
//   lib/shared/providers/remote_access_providers.dart
//   assets/translations/en/settings.json

import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/mobile/features/remote_access/link_states.dart';
import 'package:reveric/mobile/features/remote_access/pair_page.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/providers/remote_access_providers.dart';
import 'package:reveric/shared/services/remote_access/client.dart';
import 'package:reveric/shared/services/remote_access/pairing.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Access extends RemoteAccess {
  final invited = <PairingInvitation>[];
  Completer<PairedDevice>? pending;

  @override
  void cancelPairing() => pending!.completeError(PairingCancelled());

  @override
  RemoteState build() => const RemoteState(name: 'Pixel');

  void setLink(RemoteLink link) => state = RemoteState(links: {'desk': link});

  @override
  Future<PairedDevice> pair(PairingInvitation invitation) async {
    invited.add(invitation);
    if (pending != null) {
      return pending!.future;
    }
    return const PairedDevice('desk', 'Studio Mac', 'token', platform: 'macos');
  }
}

Widget _wrap(Widget child) {
  return EasyLocalization(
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
          builder: (_, page) =>
              RevericTheme(data: RevericThemeData.reveric, child: page!),
          home: child,
        );
      },
    ),
  );
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  setUp(() => rootBundle.clear());

  testWidgets('only a temporary disconnect offers retry in chat', (
    tester,
  ) async {
    final access = _Access();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [remoteAccessProvider.overrideWith(() => access)],
        child: _wrap(
          const Scaffold(body: MobileRemoteChatBanner(sourceId: 'desk')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    access.setLink(RemoteLink.disconnected);
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsOneWidget);
    access.setLink(RemoteLink.denied);
    await tester.pumpAndSettle();
    expect(find.text('Access revoked'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  Future<_Access> openManual(WidgetTester tester) async {
    final access = _Access();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [remoteAccessProvider.overrideWith(() => access)],
        child: _wrap(const SizedBox.shrink()),
      ),
    );
    // 扫码区在测试里没有相机，加载动画不会停，只推进固定帧。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    unawaited(showMobileRemotePairPage(tester.element(find.byType(Overlay))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Enter IP instead'));
    await tester.pumpAndSettle();
    return access;
  }

  testWidgets('manual entry validates, then pairs on the fixed port', (
    tester,
  ) async {
    final access = await openManual(tester);

    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(find.text('Enter an IP address, like 192.168.1.8'), findsOneWidget);
    expect(find.text('Enter the 6-digit pairing code'), findsOneWidget);
    expect(access.invited, isEmpty);

    final fields = find.byType(EditableText);
    await tester.enterText(fields.at(0), '192.168.1.8');
    await tester.enterText(fields.at(1), '12a3456789');
    await tester.pump();
    expect(tester.widget<EditableText>(fields.at(1)).controller.text, '123456');
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();

    final invite = access.invited.single;
    expect(invite.addresses, [
      Uri.parse('ws://192.168.1.8:$remotePort/remote'),
    ]);
    expect(invite.code, '123456');
    expect(invite.id, isNull);
    expect(find.textContaining('Studio Mac'), findsOneWidget);
  });

  for (final back in [true, false]) {
    testWidgets(
      'leaving via ${back ? "back" : "cancel"} aborts pending pairing',
      (tester) async {
        final access = await openManual(tester);
        final pending = access.pending = Completer<PairedDevice>();
        final fields = find.byType(EditableText);
        await tester.enterText(fields.at(0), '192.168.1.8');
        await tester.enterText(fields.at(1), '123456');
        await tester.tap(find.text('Connect'));
        await tester.pump();
        expect(find.text('Waiting for confirmation'), findsOneWidget);
        if (back) {
          await tester.binding.handlePopRoute();
        } else {
          await tester.tap(find.text('Cancel'));
        }
        await tester.pumpAndSettle();
        expect(find.byType(MobileRemotePairPage), findsNothing);
        expect(pending.isCompleted, isTrue);
      },
    );
  }
}
