// 职责: 验证 AgentSkill 导出选择在桌面用对话框、移动端用底部弹层，并返回勾选结果。
// 关联文件:
//   lib/shared/widgets/agent_skill_export_dialog.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/agent_skill.json
//   assets/translations/zh-CN/agent_skill.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/testing.md
//   .agents/rules/i18n.md

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/mobile/widgets/sheet.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/novel_agent_skill.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/agent_skill_export_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() => rootBundle.clear());

  const skills = [
    NovelAgentSkillModel(
      id: 'skill_a',
      sourceKind: AgentSkillSourceKind.novelLocal,
      name: 'Skill A',
      description: 'First',
      prompt: 'Prompt A',
      category: 'writing',
    ),
    NovelAgentSkillModel(
      id: 'skill_b',
      sourceKind: AgentSkillSourceKind.novelLocal,
      name: 'Skill B',
      description: 'Second',
      prompt: 'Prompt B',
    ),
  ];

  testWidgets(
    'desktop export stays in a dialog',
    timeout: const Timeout(Duration(seconds: 30)),
    (tester) async {
      AgentSkillExportRequest? request;
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                request = await showAgentSkillExportDialog(
                  context,
                  entries: skills,
                );
              },
              child: const Text('Open export'),
            ),
          ),
          platform: TargetPlatform.macOS,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open export'));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(MobileSheetScaffold), findsNothing);
      expect(find.text(tr(LocaleKeys.agentSkillExport)), findsOneWidget);

      await tester.tap(find.text('Skill B'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          tr(LocaleKeys.agentSkillExportConfirm, namedArgs: {'count': '1'}),
        ),
      );
      await tester.pumpAndSettle();

      expect(request, isNotNull);
      expect(request!.mode, AgentSkillExportMode.zip);
      expect(request!.entries.map((entry) => entry.id), ['skill_a']);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  for (final size in [const Size(320, 640), const Size(844, 390)]) {
    testWidgets(
      'mobile export uses a sheet at $size',
      timeout: const Timeout(Duration(seconds: 30)),
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        AgentSkillExportRequest? request;
        await tester.pumpWidget(
          _wrap(
            Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  request = await showAgentSkillExportDialog(
                    context,
                    entries: skills,
                  );
                },
                child: const Text('Open export'),
              ),
            ),
            platform: TargetPlatform.iOS,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open export'));
        await tester.pumpAndSettle();

        expect(find.byType(MobileSheetScaffold), findsOneWidget);
        expect(find.byType(Dialog), findsNothing);
        if (size.height >= size.width) {
          expect(find.byType(BottomSheet), findsOneWidget);
          expect(
            tester.getSize(find.byType(MobileSheetScaffold)).height,
            lessThanOrEqualTo(size.height * .78 + 1),
          );
        }
        expect(find.text(tr(LocaleKeys.agentSkillExport)), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(
          find.text(tr(LocaleKeys.agentSkillExportFolder)),
        );
        await tester.tap(find.text(tr(LocaleKeys.agentSkillExportFolder)));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.text(tr(LocaleKeys.agentSkillExportDeselectAll)),
        );
        await tester.tap(find.text(tr(LocaleKeys.agentSkillExportDeselectAll)));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<FilledButton>(
                find.descendant(
                  of: find.byType(MobileSheetScaffold),
                  matching: find.byType(FilledButton),
                ),
              )
              .onPressed,
          isNull,
        );

        await tester.ensureVisible(find.text('Skill A'));
        await tester.tap(find.text('Skill A'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.text(
            tr(LocaleKeys.agentSkillExportConfirm, namedArgs: {'count': '1'}),
          ),
        );
        await tester.pumpAndSettle();

        expect(request, isNotNull);
        expect(request!.mode, AgentSkillExportMode.folder);
        expect(request!.entries.map((entry) => entry.id), ['skill_a']);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }
}

Widget _wrap(Widget child, {required TargetPlatform platform}) {
  return EasyLocalization(
    supportedLocales: const [Locale('en')],
    path: 'assets/translations',
    assetLoader: const MergingAssetLoader(),
    fallbackLocale: const Locale('en'),
    startLocale: const Locale('en'),
    child: Builder(
      builder: (context) {
        return RevericTheme(
          data: RevericThemeData.reveric,
          child: MaterialApp(
            localizationsDelegates: context.revericLocalizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            theme: RevericThemeData.reveric.toThemeData().copyWith(
              platform: platform,
            ),
            home: Scaffold(body: child),
          ),
        );
      },
    ),
  );
}
