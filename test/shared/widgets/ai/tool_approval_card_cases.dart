// 职责: 审批卡片详情弹窗回归 — 弹窗内批准后只关闭弹窗，不连带弹出下层页面。
// 关联文件:
//   lib/shared/widgets/ai/tool_approval_card.dart
//   lib/shared/agent/tool_approval.dart
//   lib/shared/providers/ai_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json

import 'package:drift/native.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/services/ai/session_queries.dart';
import '../../../helpers/novel_fixture.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/agent/tool_approval.dart';
import '../../../helpers/test_asset_loader.dart';
import 'package:reveric/shared/models/tool_permission.dart';
import 'package:reveric/shared/providers/ai_providers.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/ai/tool_approval_card.dart';
import 'package:reveric/shared/widgets/ai/tool_permission_controls.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';

const _target = (work: (source: localSource, workId: 'w'), sessionId: 's');

Future<AppDatabase> _database() async {
  final db = AppDatabase.forTest(NativeDatabase.memory());
  addTearDown(db.close);
  await db.into(db.novels).insert(buildTestNovel(id: 'w'));
  await db.aiChatSessionDao.upsert(id: 's', novelId: 'w', title: 'chat');
  return db;
}

void main() {
  setUp(() => rootBundle.clear());
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets('allowing once from details keeps the host page', (tester) async {
    final db = await _database();
    final controller = AiToolApprovalController();
    final request = AiToolApprovalRequest(
      ownerSessionId: 's',
      approvalId: 'a',
      callId: 'c',
      toolName: 'generate_image',
      action: 'generation.image',
      permissionContext: const ToolPermissionContext(
        workId: 'w',
        sessionId: 's',
      ),
      targetPath: 'scene/1',
      targetLabel: '监测大厅',
      arguments: {'model': 'gpt-image-2', 'ratio': '16:9'},
      saveRule: (_, _) async {},
    );
    final outcome = controller.request(request);
    const theme = RevericThemeData.reveric;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          aiToolApprovalControllerProvider.overrideWithValue(controller),
        ],
        child: EasyLocalization(
          supportedLocales: const [Locale('zh', 'CN')],
          path: 'assets/translations',
          assetLoader: const TestMergingAssetLoader(),
          fallbackLocale: const Locale('zh', 'CN'),
          startLocale: const Locale('zh', 'CN'),
          child: Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.revericLocalizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              theme: theme.toThemeData(),
              builder: (_, child) => RevericTheme(data: theme, child: child!),
              home: Builder(
                builder: (context) => TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        body: Column(
                          children: [
                            const Text('host page'),
                            ToolApprovalCard(
                              request: SessionApproval.fromRequest(
                                _target,
                                request,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  child: const Text('open'),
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
    await tester.tap(find.text('详情'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('允许').last);
    await tester.pumpAndSettle();

    expect(await outcome, ToolApprovalOutcome.allowed);
    expect(find.text('host page'), findsOneWidget);
  });

  testWidgets(
    'scope selector stays grouped next to approve and deny on wide card',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = await _database();
      final controller = AiToolApprovalController();
      addTearDown(controller.dispose);
      final request = AiToolApprovalRequest(
        ownerSessionId: 's',
        approvalId: 'a-wide',
        callId: 'c',
        toolName: 'run_shell',
        action: 'shell.execute',
        permissionContext: const ToolPermissionContext(
          workId: 'w',
          sessionId: 's',
        ),
        targetPath: '/workspace',
        arguments: {'command': 'echo hi'},
        saveRule: (_, _) async {},
      );
      controller.request(request);

      const theme = RevericThemeData.reveric;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            aiToolApprovalControllerProvider.overrideWithValue(controller),
          ],
          child: EasyLocalization(
            supportedLocales: const [Locale('zh', 'CN')],
            path: 'assets/translations',
            assetLoader: const TestMergingAssetLoader(),
            fallbackLocale: const Locale('zh', 'CN'),
            startLocale: const Locale('zh', 'CN'),
            child: Builder(
              builder: (context) => MaterialApp(
                localizationsDelegates: context.revericLocalizationDelegates,
                supportedLocales: context.supportedLocales,
                locale: context.locale,
                theme: theme.toThemeData().copyWith(
                  platform: TargetPlatform.macOS,
                ),
                builder: (_, child) => RevericTheme(data: theme, child: child!),
                home: Scaffold(
                  body: Padding(
                    padding: const EdgeInsets.all(20),
                    child: ToolApprovalCard(
                      request: SessionApproval.fromRequest(_target, request),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final selectorRect = tester.getRect(
        find.byType(ToolPermissionSelector<int>),
      );
      final denyRect = tester.getRect(find.text('拒绝'));
      final allowRect = tester.getRect(find.text('允许'));

      // 范围选择器贴近拒绝/允许按钮，而不是孤零零留在宽卡片最左侧。
      expect(selectorRect.right, lessThan(denyRect.left));
      expect(denyRect.left - selectorRect.right, lessThan(48));
      expect(selectorRect.left, greaterThan(600));

      // 展开菜单右对齐触发器，不遮挡右侧允许按钮且不超出视口。
      await tester.tap(find.byType(ToolPermissionSelector<int>));
      await tester.pumpAndSettle();
      final sessionOption = find.text('本次对话不再询问').hitTestable();
      expect(sessionOption, findsOneWidget);
      final optionRect = tester.getRect(sessionOption);
      expect(optionRect.right, lessThanOrEqualTo(allowRect.left));
      expect(optionRect.right, lessThanOrEqualTo(1200));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
