// 职责: 验证起名助手直接选用聊天模型、支持弹窗内切换模型，且未配置聊天模型时禁用 AI 起名。
// 关联文件:
//   lib/shared/widgets/name_assistant_button.dart
//   lib/shared/hooks/use_ai_mode_model_selection.dart
//   lib/desktop/widgets/ai/model/model_selector.dart
// 遵循的 Rules:
//   .agents/rules/testing.md
//   .agents/rules/i18n.md
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import '../../helpers/test_asset_loader.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/services/name_generator_service.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/name_assistant_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    for (final name in ['Roboto', 'Georgia', 'Menlo', 'Ahem']) {
      await (FontLoader(name)
            ..addFont(rootBundle.load('assets/fonts/LXGWWenKai-Regular.ttf')))
          .load();
    }
  });

  setUp(() => rootBundle.clear());

  Widget wrap({required AiSettings settings, required Widget child}) {
    return ProviderScope(
      overrides: [aiSettingsProvider.overrideWithValue(settings)],
      child: EasyLocalization(
        supportedLocales: const [Locale('en')],
        path: 'assets/translations',
        assetLoader: const TestMergingAssetLoader(),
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
                theme: RevericThemeData.reveric.toThemeData(
                  fontFamily: 'Roboto',
                ),
                home: Scaffold(body: Center(child: child)),
              ),
            );
          },
        ),
      ),
    );
  }

  testWidgets(
    'disables AI naming when no chat model is configured and keeps random naming',
    (tester) async {
      String? applied;
      await tester.pumpWidget(
        wrap(
          settings: const AiSettings(providers: []),
          child: NameAssistantButton(
            nameType: NameType.character,
            onNameGenerated: (name) => applied = name,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(IconButton));
      await tester.pumpAndSettle();

      final aiButton = tester.widget<OutlinedButton>(
        find.ancestor(
          of: find.text('AI Generate'),
          matching: find.byType(OutlinedButton),
        ),
      );
      expect(aiButton.onPressed, isNull);

      await tester.tap(find.text('Random'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use This Name'));
      await tester.pumpAndSettle();
      expect(applied, isNotNull);
      expect(applied, isNotEmpty);
    },
  );

  testWidgets(
    'uses the default chat model and lets the user switch models in the dialog',
    (tester) async {
      final provider = aiProviderBuiltinById('openai')!.copyWith(
        id: 'p1',
        name: 'Studio',
        apiKey: 'key',
        baseUrl: 'https://example.invalid/v1',
        enabled: true,
        models: ['gpt-5', 'gpt-4.1'],
      );
      final settings = AiSettings(
        providers: [provider],
        defaultChatModelId: 'p1::gpt-5',
        defaultChatReasoningEffort: 'high',
      );
      final calls = <({String id, String? effort})>[];
      String? applied;

      await tester.pumpWidget(
        wrap(
          settings: settings,
          child: NameAssistantButton(
            nameType: NameType.character,
            onNameGenerated: (name) => applied = name,
            generateAiNames:
                ({
                  required type,
                  required model,
                  required reasoningEffort,
                  required count,
                  context,
                  novel,
                  entityDescription,
                }) async {
                  calls.add((id: model.id, effort: reasoningEffort));
                  return ['Lin Mo', 'Su Qing'];
                },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(IconButton));
      await tester.pumpAndSettle();

      await tester.tap(find.text('AI Generate'));
      await tester.pumpAndSettle();
      expect(calls, [(id: 'p1::gpt-5', effort: 'high')]);

      // Switch to the second model directly in the dialog.
      await tester.tap(find.text('gpt-5'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('gpt-4.1').last);
      await tester.pumpAndSettle();
      // Dismiss the model+effort popover before tapping AI Generate.
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();

      await tester.tap(find.text('AI Generate'));
      await tester.pumpAndSettle();
      expect(calls, [
        (id: 'p1::gpt-5', effort: 'high'),
        (id: 'p1::gpt-4.1', effort: 'none'),
      ]);

      await tester.tap(find.text('Use This Name'));
      await tester.pumpAndSettle();
      expect(applied, 'Lin Mo');
    },
  );
}
