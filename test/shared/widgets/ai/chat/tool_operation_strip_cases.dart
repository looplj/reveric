// 职责: 验证运行条展示本会话运行、取消运行中的任务，并在结束后短暂保留回执。
// 关联文件:
//   lib/shared/widgets/ai/chat/tool_operation_strip.dart
//   lib/shared/services/ai/tool_operations.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
// 遵循的 Rules:
//   .agents/rules/testing.md
import 'dart:async';

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/shared/agent/agent_tool_dispatcher.dart';
import 'package:reveric/shared/agent/tool_approval.dart';
import 'package:reveric/shared/database/app_database.dart';
import '../../../../helpers/test_asset_loader.dart';
import 'package:reveric/shared/models/tool_permission.dart';
import 'package:reveric/shared/providers/ai_providers.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/session_access.dart';
import 'package:reveric/shared/services/ai/session_queries.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/services/ai/tool_operations.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/ai/chat/tool_operation_strip.dart';
import 'package:reveric/shared/widgets/ai/tool_approval_card.dart';
import 'package:reveric/shared/widgets/app_background.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';

const _target = (
  work: (source: localSource, workId: 'work'),
  sessionId: 'owner',
);

void main() {
  setUp(() => rootBundle.clear());
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    testWidgets(
      '291 approvals build a bounded set of rows and reveal the last host on $platform',
      (tester) async {
        final runs = List.generate(
          291,
          (i) => ToolOperationRecord(
            runId: 'run$i',
            ownerSessionId: 'owner',
            sourceSessionId: 'owner',
            sourceTurnId: 'turn',
            callId: 'nested$i',
            displayCallId: 'host',
            workId: 'work',
            kind: 'video',
            capability: 'generation.video',
            targetPath: '/clip/$i',
            background: true,
            createdAt: DateTime.utc(2026),
            status: ToolOperationStatus.waiting_approval,
          ),
        );
        final container = ProviderContainer(
          overrides: [
            appBackgroundActiveProvider.overrideWithValue(false),
            sessionRuntimeProvider(_target).overrideWith((ref) {
              final broker = ref.watch(aiToolApprovalControllerProvider);
              return Stream.value(
                SessionRuntimeSnapshot(
                  phase: SessionPhase.running,
                  operations: runs.map(describeSessionOperation).toList(),
                  approvals: [
                    for (final request in broker.pending)
                      SessionApproval.fromRequest(_target, request),
                  ],
                ),
              );
            }),
          ],
        );
        addTearDown(container.dispose);
        final broker = container
            .listen(aiToolApprovalControllerProvider, (_, _) {})
            .read();
        for (final run in runs) {
          unawaited(
            broker.request(
              AiToolApprovalRequest(
                ownerSessionId: 'owner',
                approvalId: run.runId,
                callId: run.callId,
                displayCallId: run.displayCallId,
                toolName: 'Run',
                action: 'generation.video',
                permissionContext: const ToolPermissionContext(workId: 'work'),
                targetPath: run.targetPath,
                arguments: const {},
                saveRule: (_, _) async => fail('locating must not approve'),
              ),
            ),
          );
        }
        (String, String)? revealed;
        final locator = container
            .listen(toolApprovalLocatorProvider(_target), (_, _) {})
            .read();
        locator.addRevealer((id, host) async {
          revealed = (id, host);
        });
        await tester.pumpWidget(
          _wrap(
            container,
            const ToolOperationStrip(target: _target),
            platform: platform,
          ),
        );
        await tester.pumpAndSettle();
        final summary = find.textContaining(
          '291 need approval',
          findRichText: true,
        );
        expect(summary, findsOneWidget);
        final rows = find.text('Needs approval', skipOffstage: false);
        expect(rows.evaluate().length, inInclusiveRange(4, 12));
        final last = find.byKey(const ValueKey('run290'), skipOffstage: false);
        expect(last, findsNothing);
        await tester.tap(summary);
        await tester.pumpAndSettle();
        expect(rows, findsNothing);
        await tester.tap(summary);
        await tester.pumpAndSettle();
        final position = tester
            .state<ScrollableState>(find.byType(Scrollable))
            .position;
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(rows.evaluate().length, inInclusiveRange(4, 12));
        await tester.tap(last);
        await tester.pump();
        expect(revealed, ('run290', 'host'));
        expect(broker.pending.length, 291);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );
  }

  testWidgets(
    'lists live runs, cancels one and keeps a short receipt',
    (tester) async {
      final db = AppDatabase.forTest(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appBackgroundActiveProvider.overrideWithValue(false),
        ],
      );
      // 运行条只关心已开始的运行；全局放行，避免停在审批上。
      await db
          .into(db.novels)
          .insert(
            NovelsCompanion.insert(id: 'work', title: 'Work', description: ''),
          );
      await db.aiChatSessionDao.upsert(
        id: 'owner',
        novelId: 'work',
        title: 'owner',
      );
      for (final action in ['generation.video', 'files.read']) {
        await db.toolPermissionDao.setRule(
          action,
          const ToolPermissionScope.global(),
          ToolPermissionDecision.allow,
        );
      }
      final operations = container
          .read(aiChatRuntimeProvider('owner').notifier)
          .operations;
      final finishes = <Completer<Map<String, dynamic>>>[];
      for (final (index, label) in [(1, 'Hall'), (2, 'notes.txt')]) {
        final finish = Completer<Map<String, dynamic>>();
        finishes.add(finish);
        unawaited(
          operations.start(
            context: ToolExecutionContext(
              sessionId: 'owner',
              sourceTurnId: 'turn',
            ),
            callId: 'call$index',
            workId: 'work',
            kind: 'kind$index',
            targetPath: '/target$index',
            toolName: 'Run',
            background: true,
            permission: ToolActionRequest(
              action: index == 1 ? 'generation.video' : 'files.read',
              context: const ToolPermissionContext(workId: 'work'),
              targetPath: '/target$index',
              targetLabel: label,
              summary: const {},
            ),
            verifyTarget: () async {},
            execute: (operation) {
              operation.cancellation.onCancel(
                () => finish.complete({'ok': false, 'cancelled': true}),
              );
              return finish.future;
            },
          ),
        );
      }
      await tester.pumpWidget(
        _wrap(container, const ToolOperationStrip(target: _target)),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 tasks'), findsOneWidget);
      expect(find.text('Generate video · Hall'), findsOneWidget);
      expect(find.text('Read files · notes.txt'), findsOneWidget);
      expect(find.text('Running'), findsNWidgets(2));

      await tester.tap(find.byTooltip('Cancel').first);
      await tester.pumpAndSettle();
      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.text('1 tasks'), findsOneWidget);
      expect(finishes[1].isCompleted, isFalse);

      // 回执停留结束后只剩仍在运行的那条，不再出汇总行。
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      expect(find.text('Cancelled'), findsNothing);
      expect(find.text('Read files · notes.txt'), findsOneWidget);
      expect(find.text('1 tasks'), findsNothing);

      finishes[1].complete({'ok': true});
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 7));
      container.dispose();
      await tester.pumpAndSettle();
      await db.close();
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}

Widget _wrap(
  ProviderContainer container,
  Widget child, {
  TargetPlatform platform = TargetPlatform.macOS,
}) {
  final theme = RevericThemeData.reveric;
  return UncontrolledProviderScope(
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
          theme: theme.toThemeData().copyWith(platform: platform),
          home: RevericTheme(
            data: theme,
            child: Scaffold(body: Column(children: [child])),
          ),
        ),
      ),
    ),
  );
}
