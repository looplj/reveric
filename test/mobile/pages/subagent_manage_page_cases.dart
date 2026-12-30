// 职责: 验证移动端内置子智能体列表分组展示执行型与讨论型专家，且内置执行型仅编辑模型、推理强度和提示词。
// 关联文件:
//   lib/mobile/pages/subagent_manage_page.dart
//   lib/shared/providers/settings_providers.dart
//   lib/shared/providers/subagent_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/agent_studio.json
//   assets/translations/zh-CN/agent_studio.json
//   assets/translations/en/subagent.json
//   assets/translations/zh-CN/subagent.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/state-management.md
//   .agents/rules/testing.md
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/mobile/pages/subagent_manage_page.dart';
import 'package:reveric/shared/components/reveric_switch.dart';
import 'package:reveric/shared/database/app_database.dart'
    show notDeletedSentinel;
import 'package:reveric/shared/localization/app_localization.dart';
import '../../helpers/test_asset_loader.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/subagent.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/providers/subagent_providers.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _writer = SubAgent(
  id: 'writer-1',
  slug: 'writer',
  name: '正文写手',
  description: 'Writes delegated chapter batches.',
  prompt: 'Default writer prompt',
  scope: SubAgentScope.global,
  sortOrder: 0,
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

const _chronicler = SubAgent(
  id: 'chronicler-1',
  slug: 'chronicler',
  name: '编年史者',
  description: 'Extracts chapter facts.',
  prompt: '',
  scope: SubAgentScope.global,
  sortOrder: 1,
);

const _council = SubAgent(
  id: 'council-1',
  slug: 'plot_architect',
  name: 'Plot Architect',
  description: 'Plans story structure.',
  prompt: '',
  mode: 'council',
  scope: SubAgentScope.global,
  sortOrder: 2,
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
    _updatedAgent ?? _writer,
    _chronicler,
    _general,
    _council,
  ];

  @override
  Future<void> updateSubAgent(SubAgent agent) async {
    _updatedAgent = agent;
    state = AsyncData([
      if (agent.id == _writer.id) agent else _writer,
      if (agent.id == _chronicler.id) agent else _chronicler,
      if (agent.id == _general.id) agent else _general,
      if (agent.id == _council.id) agent else _council,
    ]);
  }
}

class _TestAppSettingsNotifier extends AppSettingsNotifier {
  @override
  Future<AppSettings> build() async {
    return AppSettings(
      theme: AppTheme.reveric,
      themeMode: AppThemeMode.light,
      language: 'en',
      aiSettings: AiSettings(providers: [_testProvider]),
    );
  }
}

void main() {
  setUp(() {
    rootBundle.clear();
    _updatedAgent = null;
  });

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets(
    'mobile built-in tab shows execution and council groups and edits execution model, effort, and prompt',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('en')],
          path: 'assets/translations',
          assetLoader: const TestMergingAssetLoader(),
          fallbackLocale: const Locale('en'),
          startLocale: const Locale('en'),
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
                home: const MobileExpertTeamPage(),
                builder: (context, child) =>
                    RevericTheme(data: RevericThemeData.reveric, child: child!),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Execution Subagents'), findsOneWidget);
      expect(find.text('Council Subagents'), findsOneWidget);
      expect(find.text('Built-in'), findsWidgets);
      expect(find.text('Long-form Writing'), findsOneWidget);
      expect(find.text('Fact Ledger'), findsOneWidget);
      expect(find.text('General'), findsOneWidget);
      expect(find.text('Plot Architect'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('mobile_expert_card_writer-1')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Name'), findsNothing);
      expect(find.text('Subagent Type'), findsNothing);
      expect(find.text('Enabled'), findsOneWidget);
      expect(find.text('Model'), findsOneWidget);
      expect(find.text('Reasoning effort'), findsOneWidget);
      expect(find.text('Prompt'), findsOneWidget);

      await tester.tap(find.byType(RevericSwitch).first);
      await tester.pumpAndSettle();

      await tester.tap(find.text('High').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Low').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(_updatedAgent?.id, 'writer-1');
      expect(_updatedAgent?.reasoningEffort, 'low');
      expect(_updatedAgent?.name, _writer.name);
      expect(_updatedAgent?.enabled, isFalse);

      // 内置讨论型专家同样不允许改名。
      await tester.tap(
        find.byKey(const ValueKey('mobile_expert_card_council-1')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Name'), findsNothing);
      expect(find.text('Description'), findsOneWidget);
    },
  );
}
