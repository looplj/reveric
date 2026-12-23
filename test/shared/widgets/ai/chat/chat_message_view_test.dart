// 职责: 测试共享聊天消息渲染对特殊消息类型的展示分流。
// 关联文件:
//   lib/shared/widgets/ai/chat/chat_message_view.dart
//   lib/shared/widgets/ai/chat/ui_message.dart
//   lib/shared/models/ai_chat_models.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/ai_chat_models.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/providers/ai_providers.dart';
import 'package:reveric/shared/widgets/a2ui/surface_view.dart';
import 'package:reveric/shared/widgets/a2ui/chat_surface.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/widgets/ai/tool_activity_group.dart';
import 'package:reveric/shared/widgets/ai/chat/message_surface.dart';
import 'package:reveric/shared/widgets/ai/chat/chat_message_parts.dart';
import 'package:reveric/shared/widgets/ai/chat/chat_message_view.dart';
import 'package:reveric/shared/widgets/ai/chat/typing_indicator.dart';
import 'package:reveric/shared/widgets/ai/chat/ui_message.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';

void main() {
  setUp(() => rootBundle.clear());
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  test('recognizes only standalone tags outside Markdown code', () {
    const sample = '<a2ui>\nroot = Text("demo")\n</a2ui>';
    for (final code in [
      '```text\n$sample\n```',
      '~~~~\n$sample\n~~~~',
      '`$sample`',
      '``code\n$sample\nhere``',
      '    <a2ui>\n    root = Text("demo")\n    </a2ui>',
      'a literal <a2ui> in a sentence',
      'Example <a2ui>root = Text("demo")</a2ui>',
      '<a2ui>root = Text("demo")</a2ui> is an example.',
      '~~~\n<a2ui>root = Text("demo")</a2ui>\n~~~',
      '`<a2ui>root = Text("demo")</a2ui>`',
    ]) {
      expect(splitChatSurfaces(code, streaming: false), isNull);
    }
    const compact = '<a2ui>root = Text("demo")</a2ui>';
    for (var i = 1; i < compact.length; i++) {
      expect(
        splitChatSurfaces(compact.substring(0, i), streaming: true),
        isEmpty,
      );
    }
    expect(splitChatSurfaces(compact, streaming: true), [
      (text: 'root = Text("demo")', express: true),
    ]);
    expect(splitChatSurfaces('before\n<a2', streaming: true), [
      (text: 'before\n', express: false),
    ]);
    expect(
      splitChatSurfaces(
        'before\n$sample\nmiddle\n$sample\nafter',
        streaming: false,
      ),
      [
        (text: 'before\n', express: false),
        (text: 'root = Text("demo")\n', express: true),
        (text: 'middle\n', express: false),
        (text: 'root = Text("demo")\n', express: true),
        (text: 'after', express: false),
      ],
    );
  });

  // 注：本文件保持单个 testWidgets。appSettingsProvider 等 keepAlive provider
  // 经 AppDatabase() 静态缓存跨测试复用，第二个 testWidgets 会拿到脏状态
  // （见 .agents/rules/testing.md），因此新断言并入本用例而非另开测试。
  testWidgets(
    'renders compact summaries, inline references and slash chips without leaking content',
    (tester) async {
      final extra = ValueNotifier<Widget>(const SizedBox.shrink());
      addTearDown(extra.dispose);
      await tester.pumpWidget(
        _wrap(
          ProviderScope(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  ValueListenableBuilder<Widget>(
                    valueListenable: extra,
                    builder: (_, child, _) => child,
                  ),
                  ChatMessageView(
                    message: const UIMessage(
                      id: 'historical_question',
                      role: AiMessageRole.assistant,
                      type: AiMessageType.text,
                      content: '',
                      blocks: [
                        AiAskUserBlock(
                          id: 'historical_block',
                          callId: 'historical_call',
                          questions: [],
                        ),
                      ],
                      isStreaming: false,
                      isStreamingTail: false,
                      sourceIds: ['historical_question'],
                    ),
                    activeSessionId: 'historical_session',
                  ),
                  ChatMessageView(
                    message: const UIMessage(
                      id: 'summary_1',
                      role: AiMessageRole.user,
                      type: AiMessageType.compact_summary,
                      content:
                          'The retained context begins at the current task.',
                      blocks: [],
                      isStreaming: false,
                      isStreamingTail: false,
                      sourceIds: ['summary_1'],
                    ),
                    activeSessionId: 'session_1',
                  ),
                  ChatMessageView(
                    message: const UIMessage(
                      id: 'user_file_1',
                      role: AiMessageRole.user,
                      type: AiMessageType.text,
                      content:
                          "<user-remind type='file' label='notes.md'>"
                          '<file-content>private source text</file-content>'
                          '</user-remind>\nSummarize it',
                      blocks: [],
                      isStreaming: false,
                      isStreamingTail: false,
                      sourceIds: ['user_file_1'],
                    ),
                    activeSessionId: 'session_1',
                  ),
                  ChatMessageView(
                    message: const UIMessage(
                      id: 'user_selection_1',
                      role: AiMessageRole.user,
                      type: AiMessageType.text,
                      content:
                          "<user-remind type='selection' label='Chapter 1'>"
                          '<selection-content>private excerpt</selection-content>'
                          '</user-remind>\nAnalyze it',
                      blocks: [],
                      isStreaming: false,
                      isStreamingTail: false,
                      sourceIds: ['user_selection_1'],
                    ),
                    activeSessionId: 'session_1',
                  ),
                  ChatMessageView(
                    message: const UIMessage(
                      id: 'user_skill_1',
                      role: AiMessageRole.user,
                      type: AiMessageType.text,
                      content: '可以开始写第5章了',
                      blocks: [],
                      isStreaming: false,
                      isStreamingTail: false,
                      sourceIds: ['user_skill_1'],
                      metadata: {
                        'skill_names': ['正文写手'],
                        'subagent_names': ['剧情顾问'],
                      },
                    ),
                    activeSessionId: 'session_1',
                  ),
                  ChatMessageView(
                    message: const UIMessage(
                      id: 'user_plain_1',
                      role: AiMessageRole.user,
                      type: AiMessageType.text,
                      content: '普通消息',
                      blocks: [],
                      isStreaming: false,
                      isStreamingTail: false,
                      sourceIds: ['user_plain_1'],
                    ),
                    activeSessionId: 'session_1',
                  ),
                  ChatMessageView(
                    message: const UIMessage(
                      id: 'assistant_waiting_1',
                      role: AiMessageRole.assistant,
                      type: AiMessageType.text,
                      content: '',
                      blocks: [],
                      isStreaming: true,
                      isStreamingTail: true,
                      sourceIds: ['assistant_waiting_1'],
                    ),
                    activeSessionId: 'session_1',
                    isWaitingForResponse: true,
                    retryProgress: '1/4',
                  ),
                  ChatMessageView(
                    message: const UIMessage(
                      id: 'assistant_waiting_after_todo_1',
                      role: AiMessageRole.assistant,
                      type: AiMessageType.text,
                      content: '',
                      blocks: [
                        AiToolCallBlock(
                          id: 'todo_1',
                          callId: 'call_todo_1',
                          toolName: 'TodoWrite',
                          arguments: {},
                          status: AiToolCallStatus.success,
                        ),
                      ],
                      isStreaming: true,
                      isStreamingTail: true,
                      sourceIds: ['assistant_waiting_after_todo_1'],
                    ),
                    activeSessionId: 'session_1',
                    isWaitingForResponse: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ChatMessageView), findsNWidgets(8));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ChatMessageView).first),
      );
      expect(
        container.read(aiChatRuntimeProvider('historical_session').exists),
        isFalse,
      );
      expect(find.text('Interrupted'), findsOneWidget);
      expect(find.text('Confirm'), findsNothing);
      expect(find.text('Context organized'), findsOneWidget);
      expect(
        find.text('The retained context begins at the current task.'),
        findsNothing,
      );
      expect(find.text('File · notes.md'), findsOneWidget);
      expect(find.text('Summarize it'), findsOneWidget);
      expect(find.text('Excerpt · Chapter 1'), findsOneWidget);
      expect(find.text('Analyze it'), findsOneWidget);
      expect(find.textContaining('private source text'), findsNothing);
      expect(find.textContaining('private excerpt'), findsNothing);
      // 带 skill_names / subagent_names metadata 的用户消息：正文与两类 chip 都可见；
      // 无 metadata 的普通消息不渲染 chip。
      expect(find.text('可以开始写第5章了'), findsOneWidget);
      expect(find.text('正文写手'), findsOneWidget);
      expect(find.text('剧情顾问'), findsOneWidget);
      expect(find.byType(SkillUsedChip), findsOneWidget);
      expect(find.byType(SubagentUsedChip), findsOneWidget);
      expect(find.text('普通消息'), findsOneWidget);
      expect(find.text('Thinking...'), findsOneWidget);
      expect(
        find.text('Response interrupted, retrying (1/4)…'),
        findsOneWidget,
      );
      await _checkChatSurfaces(tester, extra);
      await tester.binding.setSurfaceSize(const Size(320, 800));
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.binding.setSurfaceSize(null);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}

Future<void> _checkChatSurfaces(
  WidgetTester tester,
  ValueNotifier<Widget> extra,
) async {
  const first = '<a2ui>\nroot = Text("first card")\n</a2ui>';
  const tool = AiToolCallBlock(
    id: 'render',
    callId: 'run-render',
    toolName: 'Run',
    status: AiToolCallStatus.success,
    arguments: {
      'command': 'ui',
      'subcommand': 'render',
      'options': {
        'components': [
          {'component': 'Text', 'text': 'tool card', 'id': 'root'},
        ],
      },
    },
    result: {'ok': true, 'command': 'ui render'},
  );

  Future<void> render({
    String content = '',
    List<AiMessageBlock> blocks = const [],
    bool streaming = false,
    bool readOnly = false,
    SessionRef? target,
    AiMessageRole role = AiMessageRole.assistant,
  }) async {
    extra.value = ChatMessageView(
      novelId: 'book',
      activeSessionId: 'session_1',
      target: target,
      onOpenResource: target != null
          ? null
          : (_) => fail('Rendering must not open resources.'),
      readOnly: readOnly,
      message: UIMessage(
        id: 'surface',
        role: role,
        type: AiMessageType.text,
        content: content,
        blocks: blocks,
        isStreaming: streaming,
        isStreamingTail: streaming,
        sourceIds: const ['surface'],
      ),
    );
    await tester.pumpAndSettle();
  }

  const remote = (
    work: (source: (sourceId: 'pc'), workId: 'book'),
    sessionId: 'session_1',
  );
  await render(content: first, target: remote);
  final card = tester.widget<ChatA2uiSurface>(find.byType(ChatA2uiSurface));
  expect(card.work, remote.work);
  expect(card.onOpenResource, isNull);
  expect(find.text('first card'), findsOneWidget);

  await render(content: first, readOnly: true);
  expect(find.byType(A2uiSurfaceView), findsNothing);
  await render(content: first, role: AiMessageRole.user);
  expect(find.byType(A2uiSurfaceView), findsNothing);
  final indicator = find.descendant(
    of: find.byType(ChatMessageView).first,
    matching: find.byType(AiTypingIndicator),
  );
  await render(content: '<a2ui>root = Text("compact")</a2ui>', streaming: true);
  expect(find.text('compact'), findsOneWidget);
  expect(indicator, findsOneWidget);
  await render(blocks: [tool], streaming: true);
  expect(indicator, findsOneWidget);
  expect(
    tester.getTopLeft(indicator).dy,
    greaterThan(tester.getBottomLeft(find.text('tool card')).dy),
  );
  await render(content: first);
  expect(indicator, findsNothing);
  expect(find.text('first card'), findsOneWidget);

  const prefix = 'Before\n$first\nMiddle\n<a2ui>\nroot = Text("second card")';
  await render(
    blocks: [const AiTextBlock(id: 'stream', text: prefix)],
    streaming: true,
  );
  expect(find.byType(A2uiSurfaceView), findsOneWidget);
  expect(find.textContaining('root =', findRichText: true), findsNothing);
  final session = tester
      .widget<A2uiSurfaceView>(find.byType(A2uiSurfaceView))
      .session;
  await render(
    blocks: [
      const AiTextBlock(id: 'stream', text: '$prefix\n</a2ui>\nAfter'),
      AiMessageBlock.fromJson(tool.toJson()),
    ],
  );
  expect(
    tester.widget<A2uiSurfaceView>(find.byType(A2uiSurfaceView).first).session,
    same(session),
  );
  expect(find.text('first card'), findsOneWidget);
  expect(find.text('second card'), findsOneWidget);
  expect(find.text('tool card'), findsOneWidget);
  expect(find.byType(AiToolActivityGroup), findsNothing);
  expect(
    tester.getTopLeft(find.text('second card')).dy,
    lessThan(tester.getTopLeft(find.text('tool card')).dy),
  );
  await render(
    blocks: [
      tool.copyWith(status: AiToolCallStatus.error, result: {'ok': false}),
    ],
  );
  expect(find.byType(AiToolActivityGroup), findsOneWidget);
  expect(find.byType(A2uiSurfaceView), findsNothing);
  expect(session.isDisposed, isTrue);

  await render(
    blocks: [
      const AiTextBlock(
        id: 'broken',
        text: '<a2ui>\nroot = Button()\n</a2ui>\n$first\n<a2ui>\nroot =',
      ),
      tool.copyWith(arguments: {'options': 'corrupt'}),
    ],
  );
  expect(find.text("This view can't be shown"), findsNWidgets(3));
  expect(find.text('first card'), findsOneWidget);
}

Widget _wrap(Widget child) {
  return EasyLocalization(
    key: UniqueKey(),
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
          home: RevericTheme(
            data: RevericThemeData.reveric,
            child: Scaffold(body: TickerMode(enabled: false, child: child)),
          ),
        );
      },
    ),
  );
}
