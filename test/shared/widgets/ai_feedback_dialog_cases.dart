// 职责: 验证三平台诊断弹窗（桌面弹窗 / 移动底部弹层）仅含取消和上传，失败保留输入，成功关闭并提示。
// 关联文件:
//   lib/shared/widgets/ai/chat/feedback_dialog.dart
//   lib/shared/providers/upload_providers.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
import 'dart:async';
import 'dart:convert';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/components/reveric_button.dart';
import '../../helpers/test_asset_loader.dart';
import 'package:reveric/mobile/widgets/sheet.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/ai_providers.dart';
import 'package:reveric/shared/providers/session_tools.dart';
import 'package:reveric/shared/providers/upload_providers.dart';
import 'package:reveric/shared/services/ai/session_tools.dart';
import 'package:reveric/shared/services/anonymous_file_service.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/ai/chat/feedback_dialog.dart';
import 'package:reveric/shared/localization/app_localization.dart';

class _RemoteFeedback extends Fake implements SessionTools {
  @override
  Future<Map<String, dynamic>> feedback(String sessionId) async => {
    'session_id': sessionId,
    'title': 'remote session',
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() => rootBundle.clear());
  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.android,
  ]) {
    testWidgets('feedback has only cancel/upload on $platform', (tester) async {
      tester.view.physicalSize = Size(
        platform == TargetPlatform.android ? 390 : 1000,
        900,
      );
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const WorkRef work = (source: (sourceId: 'computer'), workId: 'book');
      final mobile = platform == TargetPlatform.android;
      late BuildContext messageContext;
      final launcher = Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () async {
            messageContext = context;
            await showAiChatFeedbackDialog(
              context: context,
              ref: ref,
              sessionState: AiChatSessionState(
                sessionId: mobile ? 'chat-1' : null,
                title: 'test session',
              ),
              work: mobile ? work : null,
            );
          },
          child: const Text('open'),
        ),
      );
      Map<String, dynamic>? sent;
      var attempts = 0;
      final upload = Completer<void>();
      final service = AnonymousFileService(
        baseUrl: 'https://diagnostics.example',
        createClient: () => MockClient((request) async {
          sent = jsonDecode(request.body) as Map<String, dynamic>;
          attempts++;
          if (attempts == 1) {
            await upload.future;
            return http.Response('{"error":"rate_limited"}', 429);
          }
          return http.Response('{"upload_id":"test"}', 201);
        }),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            anonymousUploadServiceProvider.overrideWithValue(service),
            if (mobile)
              sessionToolsProvider(work).overrideWithValue(_RemoteFeedback()),
          ],
          child: EasyLocalization(
            supportedLocales: const [Locale('zh', 'CN')],
            path: 'assets/translations',
            assetLoader: const TestMergingAssetLoader(),
            startLocale: const Locale('zh', 'CN'),
            child: Builder(
              builder: (context) => MaterialApp(
                localizationsDelegates: context.revericLocalizationDelegates,
                supportedLocales: context.supportedLocales,
                locale: context.locale,
                theme: RevericThemeData.reveric.toThemeData().copyWith(
                  platform: platform,
                ),
                home: RevericTheme(
                  data: RevericThemeData.reveric,
                  child: Scaffold(
                    body: mobile
                        ? ListView.builder(
                            itemCount: 20,
                            itemExtent: 100,
                            itemBuilder: (_, index) =>
                                index == 8 ? launcher : const SizedBox.shrink(),
                          )
                        : launcher,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      if (platform == TargetPlatform.android) {
        expect(find.byType(MobileSheetScaffold), findsOneWidget);
        expect(find.byType(BottomSheet), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        expect(
          tester.getSize(find.byType(MobileSheetScaffold)).height,
          lessThanOrEqualTo(900 * .78 + 1),
        );
      } else {
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.byType(MobileSheetScaffold), findsNothing);
      }
      expect(find.text('上报诊断信息'), findsOneWidget);
      expect(find.byType(RevericButton), findsNWidgets(2));
      expect(find.text('诊断文件'), findsNothing);
      expect(find.text('在 GitHub 提交'), findsNothing);
      expect(find.text('导出诊断文件'), findsNothing);
      expect(find.text('通过邮件发送'), findsNothing);
      expect(find.text('取消'), findsOneWidget);
      expect(find.text('上传'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '回复中断');
      if (mobile) {
        // 键盘压缩聊天列表，触发反馈的消息移出缓存范围。
        tester.view.viewInsets = const FakeViewPadding(bottom: 400);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpAndSettle();
        expect(messageContext.mounted, isFalse);
      }
      await tester.tap(find.text('上传'));
      await tester.pump();
      expect(attempts, 1);
      await tester.binding.handlePopRoute();
      await tester.tapAt(const Offset(8, 8));
      if (platform == TargetPlatform.android) {
        await tester.drag(find.text('上报诊断信息'), const Offset(0, 350));
      }
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('上报诊断信息'), findsOneWidget);
      upload.complete();
      await tester.pumpAndSettle();
      expect(sent?['description'], '回复中断');
      expect(sent?['title'], mobile ? 'remote session' : 'test session');
      if (mobile) {
        expect(sent?['session_id'], 'chat-1');
      }
      expect(tester.takeException(), isNull);
      expect(find.text('上报诊断信息'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '回复中断',
      );
      expect(
        find.descendant(
          of: find.byType(
            platform == TargetPlatform.android
                ? MobileSheetScaffold
                : AlertDialog,
          ),
          matching: find.text('上传失败，请重试。'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('上传'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.text('上报诊断信息'), findsNothing);
      expect(find.text('诊断信息已上传，感谢反馈！'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }
}
