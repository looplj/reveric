// 职责: 验证专家团内置 tab 在渲染内置讨论专家时不发生无界高度布局错误。
// 关联文件:
//   lib/desktop/widgets/agent_management/expert_team_page.dart
//   lib/shared/providers/subagent_providers.dart
//   lib/shared/providers/settings_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/agent_studio.json
//   assets/translations/zh-CN/agent_studio.json
//   assets/translations/en/subagent.json
//   assets/translations/zh-CN/subagent.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/state-management.md
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/desktop/widgets/agent_management/expert_team_page.dart';
import 'package:reveric/shared/components/reveric_switch.dart';
import 'package:reveric/shared/database/app_database.dart'
    show notDeletedSentinel;
import '../../../helpers/test_asset_loader.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/subagent.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/providers/subagent_providers.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';

const List<SubAgent> _officialExperts = [
  SubAgent(
    id: 'expert-1',
    slug: 'plot_architect',
    name: 'Plot Architect',
    description: 'Plans story structure.',
    prompt: '',
    mode: 'council',
    scope: SubAgentScope.global,
    sortOrder: 0,
  ),
  SubAgent(
    id: 'expert-2',
    slug: 'character_analyst',
    name: 'Character Analyst',
    description: 'Reviews character arcs.',
    prompt: '',
    mode: 'council',
    scope: SubAgentScope.global,
    sortOrder: 1,
  ),
  SubAgent(
    id: 'expert-3',
    slug: 'world_builder',
    name: 'World Builder',
    description: 'Maintains world consistency.',
    prompt: '',
    mode: 'council',
    scope: SubAgentScope.global,
    sortOrder: 2,
  ),
  SubAgent(
    id: 'expert-4',
    slug: 'pacing_expert',
    name: 'Pacing Expert',
    description: 'Evaluates story pacing.',
    prompt: '',
    mode: 'council',
    scope: SubAgentScope.global,
    sortOrder: 3,
  ),
  SubAgent(
    id: 'expert-5',
    slug: 'conflict_designer',
    name: 'Conflict Designer',
    description: 'Designs dramatic conflict.',
    prompt: '',
    mode: 'council',
    scope: SubAgentScope.global,
    sortOrder: 4,
  ),
  SubAgent(
    id: 'expert-6',
    slug: 'theme_guardian',
    name: 'Theme Guardian',
    description: 'Checks thematic consistency.',
    prompt: '',
    mode: 'council',
    scope: SubAgentScope.global,
    sortOrder: 5,
  ),
];

const _writerExpert = SubAgent(
  id: 'writer-1',
  slug: 'writer',
  name: '正文写手',
  description: 'Writes delegated chapter batches.',
  prompt: '',
  mode: 'chat',
  scope: SubAgentScope.global,
  sortOrder: 6,
  providerId: 'test-provider',
  model: 'deepseek-v4-flash',
  reasoningEffort: 'high',
);

const _general = SubAgent(
  id: 'general-1',
  slug: 'general',
  name: '通用助手',
  description: 'General tasks',
  prompt: '',
  scope: SubAgentScope.global,
  sortOrder: 8,
);

const _chroniclerExpert = SubAgent(
  id: 'chronicler-1',
  slug: 'chronicler',
  name: '编年史者',
  description: 'Maintains fact ledger.',
  prompt: '',
  mode: 'chat',
  scope: SubAgentScope.global,
  sortOrder: 7,
);

final _testProvider = AiProvider(
  musicModels: const [],
  asrModels: const [],
  audioModels: const [],
  videoModels: const [],
  id: 'test-provider',
  name: 'Test Provider',
  builtin: false,
  type: 'anthropic',
  enabled: true,
  apiKey: 'test-key',
  baseUrl: 'https://example.invalid',
  models: const ['deepseek-v4-flash'],
  imageModels: const [],
  embeddingModels: const [],
  temperature: 0.7,
  maxTurns: 8,
  proxyUrl: '',
  proxyUsername: '',
  proxyPassword: '',
  updatedAt: DateTime(2026),
  deletedAt: notDeletedSentinel,
);

SubAgent? _updatedAgent;

class _TestGlobalSubAgents extends GlobalSubAgents {
  @override
  Future<List<SubAgent>> build() async => [
    ..._officialExperts,
    _updatedAgent ?? _writerExpert,
    _chroniclerExpert,
    _general,
  ];

  @override
  Future<void> updateSubAgent(SubAgent agent) async {
    _updatedAgent = agent;
    state = AsyncData([
      ..._officialExperts,
      if (agent.id == _writerExpert.id) agent else _writerExpert,
      if (agent.id == _chroniclerExpert.id) agent else _chroniclerExpert,
      if (agent.id == _general.id) agent else _general,
    ]);
  }
}

class _TestAppSettingsNotifier extends AppSettingsNotifier {
  @override
  Future<AppSettings> build() async {
    return AppSettings(
      theme: AppTheme.reveric,
      themeMode: AppThemeMode.light,
      language: 'zh-CN',
      aiSettings: AiSettings(providers: [_testProvider]),
    );
  }
}

void main() {
  setUp(() => rootBundle.clear());
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets(
    'built-in execution and council experts render with prompt edit and effort controls',
    (tester) async {
      _updatedAgent = null;
      SubAgent? promptEdited;
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          path: 'assets/translations',
          assetLoader: const TestMergingAssetLoader(),
          fallbackLocale: const Locale('zh', 'CN'),
          startLocale: const Locale('zh', 'CN'),
          child: Builder(
            builder: (context) => ProviderScope(
              overrides: [
                appSettingsProvider.overrideWith(_TestAppSettingsNotifier.new),
                globalSubAgentsProvider.overrideWith(_TestGlobalSubAgents.new),
              ],
              child: MaterialApp(
                localizationsDelegates: context.revericLocalizationDelegates,
                supportedLocales: context.supportedLocales,
                locale: context.locale,
                theme: RevericThemeData.reveric.toThemeData(),
                builder: (context, child) =>
                    RevericTheme(data: RevericThemeData.reveric, child: child!),
                home: Scaffold(
                  body: AgentExpertTeamPage(
                    headerGestureExclusionKey: GlobalKey(),
                    onOpen: (_) {},
                    onEditPrompt: (agent) => promptEdited = agent,
                    onCreate: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 无需切 Tab，直接按执行型与讨论型分区展示所有内置子智能体。
      expect(find.text('正文写作'), findsOneWidget);
      expect(find.text('事实梳理'), findsOneWidget);
      expect(find.text('通用助手'), findsOneWidget);
      expect(find.text('内置'), findsWidgets);
      for (final expert in _officialExperts) {
        expect(find.text(expert.name), findsOneWidget);
      }
      expect(
        find.byType(RevericSwitch),
        findsNWidgets(_officialExperts.length + 3),
      );

      // 内置执行型子智能体支持关闭/开启。
      await tester.tap(find.byType(RevericSwitch).first);
      await tester.pumpAndSettle();
      expect(_updatedAgent?.id, 'writer-1');
      expect(_updatedAgent?.enabled, isFalse);

      // 点击内置执行型卡片触发提示词编辑回调。
      await tester.tap(find.text('正文写作'));
      await tester.pumpAndSettle();
      expect(promptEdited?.slug, 'writer');

      // 行内支持修改内置执行型子智能体的推理强度。
      await tester.tap(
        find.byKey(const ValueKey('agent_model_selector_writer-1')),
      );
      await tester.pumpAndSettle();

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(find.text('高').last));
      await tester.pumpAndSettle();
      await tester.tap(find.text('低').last);
      await tester.pumpAndSettle();

      expect(_updatedAgent?.id, 'writer-1');
      expect(_updatedAgent?.reasoningEffort, 'low');

      // 菜单包含编辑提示词与重置为默认，无删除。
      await tester.tap(find.byTooltip('更多操作').first);
      await tester.pumpAndSettle();

      expect(find.text('编辑提示词'), findsOneWidget);
      expect(find.text('重置为默认'), findsOneWidget);
      expect(find.text('删除'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
