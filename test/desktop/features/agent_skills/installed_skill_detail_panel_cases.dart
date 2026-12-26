// 职责: 验证桌面技能详情的文件树、Markdown 附件跳转和标题去重。
// 关联文件:
//   lib/desktop/features/agent_skills/installed_skill_detail_panel.dart
//   lib/shared/models/novel_agent_skill.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/agent_skill.json
//   assets/translations/zh-CN/agent_skill.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/desktop/features/agent_skills/agent_skill_reference_file_tree.dart';
import 'package:reveric/desktop/features/agent_skills/installed_skill_detail_panel.dart';
import 'package:reveric/desktop/features/agent_skills/skill_detail_body.dart';
import 'package:reveric/desktop/features/agent_skills/source_card.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import '../../../helpers/test_asset_loader.dart';
import 'package:reveric/shared/models/novel_agent_skill.dart';
import 'package:reveric/shared/models/official_agent_skill.dart';
import 'package:reveric/shared/services/bundled_official_skills.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _skillName = 'AI Glossary Maintenance';

void main() {
  setUp(() => rootBundle.clear());
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets(
    'removes redundant name chips and prompt heading',
    (tester) async {
      const skill = NovelAgentSkillModel(
        id: 'skill-1',
        sourceKind: AgentSkillSourceKind.marketplace,
        name: _skillName,
        description: 'Maintains the novel AI glossary.',
        prompt: '# $_skillName\n\n## Goal\n\nKeep terms consistent.',
      );

      await tester.pumpWidget(
        _wrap(
          InstalledSkillDetailPanel(skill: skill, onBack: () {}, onEdit: () {}),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AgentSkillSourceTag), findsNothing);
      // 编辑入口：官方/市场技能可编辑，改写即脱离来源。
      expect(find.text('Edit'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Text && widget.data == _skillName,
        ),
        findsNWidgets(2),
        reason: 'the name belongs in navigation and the detail hero only',
      );
      expect(find.byType(AgentSkillReferenceFileTree), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  testWidgets(
    'installed details navigate table links and nested references',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const references = [
        AgentSkillReferenceFile(
          path: 'references/笔记 1.txt',
          content: '**literal**',
        ),
        AgentSkillReferenceFile(
          path: 'references/guide/first.md',
          content: '[Next](../next.md#notes)',
        ),
        AgentSkillReferenceFile(
          path: 'references/next.md',
          content: '[Second attachment](%E7%AC%94%E8%AE%B0%201.txt)',
        ),
      ];
      const prompt =
          '# Guide\n\n| Task | Read |\n|---|---|\n| Outline | [First](references/guide/first.md) |';
      var edits = 0;
      await tester.pumpWidget(
        _wrap(
          InstalledSkillDetailPanel(
            skill: const NovelAgentSkillModel(
              id: 'installed',
              sourceKind: AgentSkillSourceKind.official,
              name: 'Guide',
              description: 'Writing guide',
              prompt: prompt,
              references: references,
            ),
            onBack: () {},
            onEdit: () => edits++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Table), findsOneWidget);
      expect(find.text('first.md'), findsOneWidget);
      await tester.tap(find.text('First', findRichText: true));
      await tester.pumpAndSettle();
      expect(find.text('guide/first.md'), findsOneWidget);
      await tester.tap(find.text('Next', findRichText: true));
      await tester.pumpAndSettle();
      expect(
        find.text('Second attachment', findRichText: true),
        findsOneWidget,
      );
      await tester.tap(find.text('Second attachment', findRichText: true));
      await tester.pumpAndSettle();
      expect(find.text('**literal**'), findsOneWidget);
      await tester.tap(find.text('SKILL.md'));
      await tester.pumpAndSettle();
      expect(find.byType(Table), findsOneWidget);
      await tester.tap(find.text('Edit'));
      expect(edits, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
    }),
    timeout: const Timeout(Duration(seconds: 30)),
  );

  testWidgets(
    'bundled writing skill links open its packaged documents',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final skill = await const BundledOfficialSkillsLoader().get(
        rootBundle,
        '小说写作',
      );
      await tester.pumpWidget(_wrap(SkillDetailBody.official(skill)));
      await tester.pumpAndSettle();
      expect(tester.widget<Table>(find.byType(Table)).children, hasLength(7));
      final link = find.descendant(
        of: find.byType(Table),
        matching: find.text('章节规划', findRichText: true),
      );
      await tester.ensureVisible(link);
      await tester.pumpAndSettle();
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(find.textContaining('小周期推进', findRichText: true), findsOneWidget);
      await tester.tap(find.text('dialogue.md'));
      await tester.pumpAndSettle();
      expect(find.textContaining('区分声音', findRichText: true), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}

Widget _wrap(Widget child) => EasyLocalization(
  supportedLocales: const [Locale('en')],
  path: 'assets/translations',
  assetLoader: const TestMergingAssetLoader(),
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
          child: Scaffold(body: child),
        ),
      );
    },
  ),
);
