// 职责: 验证音频和语音转写模型列表在桌面和移动端的添加、删除及配置保留。
// 关联文件:
//   lib/shared/widgets/settings/provider_audio_models.dart
//   lib/shared/widgets/settings/provider_transcription.dart
//   lib/shared/models/ai_provider.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../helpers/test_asset_loader.dart';
import 'package:reveric/shared/components/reveric_checkbox.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/settings/provider_audio_models.dart';
import 'package:reveric/shared/widgets/settings/provider_transcription.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/localization/app_localization.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() => rootBundle.clear());
  for (final (platform, type, model) in [
    (TargetPlatform.macOS, 'minimax', 'speech-2.8-hd'),
    (TargetPlatform.android, 'doubao_audio', 'seed-audio-1.0'),
  ]) {
    testWidgets('$type audio models can be added and removed on $platform', (
      tester,
    ) async {
      var provider = aiProviderBuiltinById(
        'openai',
      )!.copyWith(type: type, audioModels: ['existing-audio-model']);
      await tester.pumpWidget(
        EasyLocalization(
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
              theme: RevericThemeData.reveric.toThemeData().copyWith(
                platform: platform,
              ),
              home: RevericTheme(
                data: RevericThemeData.reveric,
                child: Scaffold(
                  body: SizedBox(
                    width: platform == TargetPlatform.android ? 320 : 400,
                    child: StatefulBuilder(
                      builder: (context, setState) => ProviderAudioModels(
                        config: provider,
                        onChanged: (models) => setState(
                          () =>
                              provider = provider.copyWith(audioModels: models),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(type == 'minimax' ? 'seed-audio-1.0' : 'music-3.0'),
        findsNothing,
      );
      expect(find.byType(RevericCheckbox), findsNothing);
      expect(find.text('existing-audio-model'), findsOneWidget);
      if (type == 'minimax') {
        await tester.enterText(find.byType(TextField), 'music-3.0');
        await tester.tap(find.text('Add'));
        await tester.pump();
        expect(provider.audioModels, ['existing-audio-model']);
        expect(find.byType(SnackBar), findsOneWidget);
        await tester.pumpAndSettle();
      }
      await tester.enterText(find.byType(TextField), model);
      await tester.tap(find.text('Add'));
      await tester.pump();
      expect(provider.audioModels, ['existing-audio-model', model]);
      await tester.tap(find.byTooltip('Delete').last);
      await tester.pump();
      expect(provider.audioModels, ['existing-audio-model']);
      expect(tester.takeException(), isNull);
    });
  }
  test(
    'audio-capable providers expose audio configuration without presets',
    () {
      for (final type in [
        'minimax',
        'doubao_audio',
        'openrouter',
        'atlascloud',
        'qwen',
        'api88',
      ]) {
        final provider = aiProviderBuiltinById(
          'openai',
        )!.copyWith(type: type, audioModels: const ['existing-audio-model']);
        expect(
          provider.supportsModelKind(AiModelKind.audio),
          isTrue,
          reason: type,
        );
        expect(provider.availableAudioModels, ['existing-audio-model']);
      }
    },
  );
  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets('ASR models can be entered manually on $platform', (
      tester,
    ) async {
      const modelId = 'custom-transcription-model';
      var provider = aiProviderBuiltinById(
        'openai',
      )!.copyWith(type: 'openrouter', asrModels: const []);
      await tester.pumpWidget(
        EasyLocalization(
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
              theme: RevericThemeData.reveric.toThemeData().copyWith(
                platform: platform,
              ),
              home: RevericTheme(
                data: RevericThemeData.reveric,
                child: Scaffold(
                  body: SizedBox(
                    width: 360,
                    child: StatefulBuilder(
                      builder: (context, setState) =>
                          ProviderTranscriptionSettings(
                            provider: provider,
                            fetchButton: const SizedBox.shrink(),
                            onModelsChanged: (models) => setState(
                              () => provider = provider.copyWith(
                                asrModels: models,
                              ),
                            ),
                          ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final input = find.byType(TextField);
      final add = find.text('Add');
      expect(input, findsOneWidget);
      expect(add, findsOneWidget);
      await tester.enterText(input, modelId);
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(provider.asrModels, [modelId]);
      expect(find.text(modelId), findsOneWidget);
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      expect(provider.asrModels, isEmpty);
      expect(input, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
