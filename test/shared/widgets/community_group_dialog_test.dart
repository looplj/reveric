// 职责: 验证交流群弹窗在启动加载、网络失败重试和后端下架时显示正确的群列表。
// 关联文件:
//   lib/shared/widgets/community_group_dialog.dart
//   lib/shared/providers/community_group_providers.dart
//   lib/shared/services/community_group_service.dart

import 'dart:async';
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/mobile/widgets/sheet.dart';
import 'package:reveric/shared/components/reveric_dialog.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/providers/community_group_providers.dart';
import 'package:reveric/shared/services/community_group_service.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/community_group_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => rootBundle.clear());

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  for (final platform in [
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
    TargetPlatform.android,
  ]) {
    testWidgets(
      '${platform.name} switches from the built-in group to the live list and honors an empty list',
      (tester) async {
        final android = platform == TargetPlatform.android;
        await tester.binding.setSurfaceSize(
          android ? const Size(390, 780) : const Size(680, 540),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final firstRequest = Completer<http.Response>();
        var requests = 0;
        final service = CommunityGroupService(
          endpoint: Uri.https('backend.example', '/v1/community/groups'),
          createClient: () async => MockClient((request) async {
            if (request.url.path == '/v1/community/qr/wechat.png' ||
                request.url.path == '/v1/community/qr/qq.png') {
              return http.Response.bytes(
                base64Decode(
                  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4//8/AAX+Av4N70a4AAAAAElFTkSuQmCC',
                ),
                200,
                headers: {'content-type': 'image/png'},
              );
            }
            expect(request.url.path, '/v1/community/groups');
            requests++;
            return switch (requests) {
              1 => firstRequest.future,
              2 => http.Response('''
{
  "groups": [
    {"type":"qq","name":"Live QQ","group_number":"12345","join_url":"https://qm.qq.com/q/test","qr_image_url":"/v1/community/qr/qq.png"},
    {"type":"wechat","name":"Live WeChat","qr_image_url":"/v1/community/qr/wechat.png","expires_at":"2099-01-01T00:00:00+08:00"},
    {"type":"wechat","name":"Expired WeChat","qr_image_url":"/v1/community/qr/expired.png","expires_at":"2000-01-01T00:00:00+08:00"}
  ]
}
''', 200),
              _ => http.Response('{"groups":[]}', 200),
            };
          }),
        );

        await tester.pumpWidget(_app(service, platform));
        await tester.pumpAndSettle();
        expect(requests, 1);

        await tester.tap(find.text('Open group list'));
        await tester.pumpAndSettle();
        expect(
          find.byType(android ? MobileSheetScaffold : RevericDialog),
          findsOneWidget,
        );
        expect(find.text('301656164'), findsOneWidget);

        firstRequest.complete(http.Response('Unavailable', 503));
        await tester.pumpAndSettle();
        expect(find.text('301656164'), findsOneWidget);
        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();

        expect(find.text('Live QQ'), findsOneWidget);
        expect(find.text('Live WeChat'), findsOneWidget);
        expect(find.text('Expired WeChat'), findsNothing);
        expect(find.text('301656164'), findsNothing);
        expect(find.byType(Image), findsNWidgets(2));
        expect(find.text('12345'), findsOneWidget);
        expect(find.text('Open invite link'), findsOneWidget);
        expect(
          find.text('Share QR code'),
          android ? findsNWidgets(2) : findsNothing,
        );
        if (android) {
          expect(
            find.text(
              'Take a screenshot, then select it from your photos in QQ Scan.',
            ),
            findsOneWidget,
          );
          expect(
            find.text(
              'Take a screenshot, then select it from your photos in WeChat Scan.',
            ),
            findsOneWidget,
          );
        } else {
          expect(find.text('Scan with QQ to join the group.'), findsOneWidget);
          expect(
            find.text('Scan with WeChat to join the group.'),
            findsOneWidget,
          );
        }

        await tester.tap(find.text('Refresh'));
        await tester.pumpAndSettle();
        expect(
          find.text('There are no groups to join right now.'),
          findsOneWidget,
        );
        expect(find.text('301656164'), findsNothing);
      },
    );
  }

  testWidgets('filtered entry shows only the requested platform group', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(680, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final service = CommunityGroupService(
      endpoint: Uri.https('backend.example', '/v1/community/groups'),
      createClient: () async => MockClient((request) async {
        if (request.url.path.startsWith('/v1/community/qr/')) {
          return http.Response.bytes(
            base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4//8/AAX+Av4N70a4AAAAAElFTkSuQmCC',
            ),
            200,
            headers: {'content-type': 'image/png'},
          );
        }
        return http.Response('''
{
  "groups": [
    {"type":"qq","name":"Live QQ","group_number":"12345","join_url":"https://qm.qq.com/q/test","qr_image_url":"/v1/community/qr/qq.png"},
    {"type":"wechat","name":"Live WeChat","qr_image_url":"/v1/community/qr/wechat.png","expires_at":"2099-01-01T00:00:00+08:00"}
  ]
}
''', 200);
      }),
    );

    await tester.pumpWidget(
      _app(service, TargetPlatform.macOS, filter: CommunityGroupFilter.wechat),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open group list'));
    await tester.pumpAndSettle();
    expect(find.text('WeChat'), findsOneWidget);
    expect(find.text('Live WeChat'), findsOneWidget);
    expect(find.text('Live QQ'), findsNothing);
    expect(find.byType(Image), findsOneWidget);
  });
}

Widget _app(
  CommunityGroupService service,
  TargetPlatform platform, {
  CommunityGroupFilter? filter,
}) => ProviderScope(
  overrides: [communityGroupServiceProvider.overrideWithValue(service)],
  child: EasyLocalization(
    supportedLocales: const [Locale('en')],
    path: 'assets/translations',
    assetLoader: const MergingAssetLoader(),
    startLocale: const Locale('en'),
    fallbackLocale: const Locale('en'),
    child: Consumer(
      builder: (context, ref, _) {
        ref.watch(communityGroupsProvider);
        return MaterialApp(
          localizationsDelegates: context.revericLocalizationDelegates,
          supportedLocales: context.supportedLocales,
          locale: context.locale,
          theme: RevericThemeData.reveric.toThemeData().copyWith(
            platform: platform,
          ),
          home: RevericTheme(
            data: RevericThemeData.reveric,
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showCommunityGroups(context, filter: filter),
                  child: const Text('Open group list'),
                ),
              ),
            ),
          ),
        );
      },
    ),
  ),
);
