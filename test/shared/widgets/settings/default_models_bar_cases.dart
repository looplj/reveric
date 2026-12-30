// 职责: 验证桌面与移动端模型配置顶部默认模型紧凑区可配置默认聊天（含推理强度）与图像模型。
// 关联文件:
//   lib/shared/widgets/settings/default_models_bar.dart
//   lib/shared/providers/settings_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/agent_studio.json
//   assets/translations/zh-CN/agent_studio.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/state-management.md
//   .agents/rules/testing.md
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/shared/database/app_database.dart'
    show notDeletedSentinel;
import 'package:reveric/shared/localization/app_localization.dart';
import '../../../helpers/test_asset_loader.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/settings/default_models_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

AiSettings? _updatedAiSettings;

final _testProvider = AiProvider(
  musicModels: const [],
  asrModels: const [],
  audioModels: const [],
  videoModels: const [],
  id: 'test-provider',
  name: 'Test Provider',
  builtin: false,
  type: 'openai',
  enabled: true,
  apiKey: 'test-key',
  baseUrl: 'https://example.invalid',
  models: const ['deepseek-v4-flash'],
  imageModels: const ['gpt-image-1'],
  embeddingModels: const [],
  temperature: 0.7,
  maxTurns: 8,
  proxyUrl: '',
  proxyUsername: '',
  proxyPassword: '',
  updatedAt: DateTime(2026),
  deletedAt: notDeletedSentinel,
);

class _TestAppSettingsNotifier extends AppSettingsNotifier {
  @override
  Future<AppSettings> build() async {
    return AppSettings(
      theme: AppTheme.reveric,
      themeMode: AppThemeMode.light,
      language: 'en',
      aiSettings: AiSettings(
        providers: [_testProvider],
        defaultChatModelId: 'test-provider::deepseek-v4-flash',
        defaultChatReasoningEffort: 'high',
      ),
    );
  }

  @override
  Future<void> setDefaultAiModelForKind(
    AiModelKind kind,
    String? optionId,
  ) async {
    final current = state.requireValue;
    final aiSettings = current.aiSettings.setDefaultOptionId(kind, optionId);
    _updatedAiSettings = aiSettings;
    state = AsyncData(current.copyWith(aiSettings: aiSettings));
  }

  @override
  Future<void> setDefaultChatModelWithEffort(
    AiModelOption option,
    String effort,
  ) async {
    final current = state.requireValue;
    final aiSettings = current.aiSettings.copyWith(
      defaultChatModelId: option.id,
      defaultChatReasoningEffort: effort,
    );
    _updatedAiSettings = aiSettings;
    state = AsyncData(current.copyWith(aiSettings: aiSettings));
  }
}

Widget _wrap(Widget child) {
  return EasyLocalization(
    supportedLocales: const [Locale('en')],
    path: 'assets/translations',
    assetLoader: const TestMergingAssetLoader(),
    fallbackLocale: const Locale('en'),
    startLocale: const Locale('en'),
    child: Builder(
      builder: (context) => ProviderScope(
        overrides: [
          appSettingsProvider.overrideWith(_TestAppSettingsNotifier.new),
        ],
        child: MaterialApp(
          localizationsDelegates: context.revericLocalizationDelegates,
          supportedLocales: context.supportedLocales,
          locale: context.locale,
          theme: RevericThemeData.reveric.toThemeData(),
          builder: (context, child) =>
              RevericTheme(data: RevericThemeData.reveric, child: child!),
          home: Scaffold(body: child),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() {
    rootBundle.clear();
    _updatedAiSettings = null;
  });

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets(
    'desktop default models bar updates chat effort and image model',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrap(
          Consumer(
            builder: (context, ref, _) {
              final aiSettings = ref.watch(aiSettingsProvider);
              return DesktopDefaultModelsBar(aiSettings: aiSettings);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Default Models'), findsOneWidget);
      expect(find.text('Chat'), findsOneWidget);
      expect(find.text('Image'), findsOneWidget);
      expect(find.text('Default Transcription Model'), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey('default_model_selector_chat')),
      );
      await tester.pumpAndSettle();

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(find.text('High').last));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Low').last);
      await tester.pumpAndSettle();

      expect(
        _updatedAiSettings?.defaultChatModelId,
        'test-provider::deepseek-v4-flash',
      );
      expect(_updatedAiSettings?.defaultChatReasoningEffort, 'low');

      await tester.tap(
        find.byKey(const ValueKey('default_model_selector_image')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('gpt-image-1').last);
      await tester.pumpAndSettle();

      expect(
        _updatedAiSettings?.defaultImageModelId,
        'test-provider::gpt-image-1',
      );
    },
  );

  testWidgets(
    'mobile default models card updates chat effort and image model',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrap(
          Consumer(
            builder: (context, ref, _) {
              final aiSettings = ref.watch(aiSettingsProvider);
              return MobileDefaultModelsCard(aiSettings: aiSettings);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Default Models'), findsOneWidget);
      expect(find.text('Chat'), findsOneWidget);
      expect(find.text('Image'), findsOneWidget);
      expect(find.text('Default Transcription Model'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('mobile_default_model_chat')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('High').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Low').last);
      await tester.pumpAndSettle();

      expect(_updatedAiSettings?.defaultChatReasoningEffort, 'low');

      await tester.tap(
        find.byKey(const ValueKey('mobile_default_model_image')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('gpt-image-1').last);
      await tester.pumpAndSettle();

      expect(
        _updatedAiSettings?.defaultImageModelId,
        'test-provider::gpt-image-1',
      );
    },
  );

  testWidgets(
    'desktop field selector gives long model names full remaining width before truncating',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const longModel = 'workbuddy/v4-model';
      final longProvider = _testProvider.copyWith(
        name: 'Ark',
        models: const [longModel],
      );
      final aiSettings = AiSettings(
        providers: [longProvider],
        defaultChatModelId: '${longProvider.id}::$longModel',
        defaultChatReasoningEffort: 'high',
      );

      await tester.pumpWidget(
        _wrap(DesktopDefaultModelsBar(aiSettings: aiSettings)),
      );
      await tester.pumpAndSettle();

      final modelText = tester.renderObject<RenderParagraph>(
        find.text(longModel),
      );
      final selectorSize = tester.getSize(
        find.byKey(const ValueKey('default_model_selector_chat')),
      );
      expect(modelText.didExceedMaxLines, isFalse);
      expect(modelText.size.width, greaterThan(selectorSize.width * 0.5));
      expect(find.text('Ark'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
