// 职责: 验证按来源读取供应商和可选模型，以及应用语言对应的字体选择。
// 关联文件:
//   lib/shared/providers/settings_providers.dart
//   lib/shared/providers/workspace_capabilities.dart
//   lib/shared/models/ai_provider.dart
// 遵循的 Rules:
//   .agents/rules/code-style.md
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/transcription.dart';
import 'package:reveric/shared/providers/workspace_capabilities.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/providers/settings_providers.dart';

void main() {
  group('model directory', () {
    const computer = (sourceId: 'computer');
    final unavailable = throwsA(
      predicate((e) => e.toString().contains('workspace.source_unavailable')),
    );
    final instance = aiProviderBuiltinById('openai')!.copyWith(
      id: 'one',
      name: 'Studio',
      type: 'atlascloud',
      apiKey: 'private-key',
      baseUrl: 'https://private.invalid',
      proxyPassword: 'private-password',
      enabled: true,
      models: ['gpt-5'],
      imageModels: ['picture'],
      videoModels: ['clip'],
      audioModels: ['speech'],
      musicModels: ['minimax/music-3.0'],
      asrModels: ['transcript'],
    );
    final settings = AiSettings(
      providers: [
        instance,
        instance.copyWith(id: 'two', enabled: false),
      ],
    );

    test('summaries expose display fields and selectors share each kind', () {
      final container = ProviderContainer.test(
        overrides: [aiSettingsProvider.overrideWithValue(settings)],
      );
      for (final kind in AiModelKind.values) {
        final directory = container.read(
          aiModelDirectoryProvider(localSource, kind),
        );
        expect(directory.providers, [
          (
            id: 'one',
            displayName: 'Studio',
            type: 'atlascloud',
            enabled: true,
            configured: true,
          ),
          (
            id: 'two',
            displayName: 'Studio',
            type: 'atlascloud',
            enabled: false,
            configured: true,
          ),
        ]);
        final options = container.read(
          availableAiModelOptionsByKindProvider(kind),
        );
        expect(options, same(directory.options));
        expect(options.single.providerId, 'one');
        expect(options.single.kind, kind);
      }
      final chat = container.read(availableAiModelsProvider);
      final byKind = availableAiModelOptionsByKindProvider(AiModelKind.chat);
      expect(chat, same(container.read(byKind)));
      expect(chat.single.reasoningEfforts, contains('high'));
      expect(chat.clear, throwsUnsupportedError);
    });

    test('chat and image defaults and effort follow the selected source', () {
      var desktop = AiSettings(
        providers: [
          instance,
          instance.copyWith(id: 'two'),
        ],
        defaultChatModelId: 'two::gpt-5',
        defaultChatReasoningEffort: 'high',
        defaultImageModelId: 'two::picture',
      );
      final container = ProviderContainer.test(
        overrides: [
          aiSettingsProvider.overrideWithValue(settings),
          for (final kind in [AiModelKind.chat, AiModelKind.image])
            aiModelDirectoryProvider(computer, kind).overrideWith(
              (ref) => AiModelDirectory.fromSettings(desktop, kind),
            ),
        ],
      );
      final chatDirectory = aiModelDirectoryProvider(
        computer,
        AiModelKind.chat,
      );
      final chat = container.listen(
        resolvedAiModelOptionForKindProvider(
          kind: AiModelKind.chat,
          source: computer,
        ),
        (_, _) {},
      );
      final configured = container.listen(
        defaultAiModelOptionIdProvider(AiModelKind.chat, source: computer),
        (_, _) {},
      );
      final image = container.read(
        resolvedAiModelOptionForKindProvider(
          kind: AiModelKind.image,
          source: computer,
        ),
      );
      expect(image?.id, 'two::picture');
      expect(
        container.read(defaultAiModelOptionIdProvider(AiModelKind.image)),
        isNull,
      );
      expect(
        container
            .read(resolvedAiModelOptionForKindProvider(kind: AiModelKind.image))
            ?.id,
        'one::picture',
      );

      final directory = container.read(chatDirectory);
      expect(configured.read(), 'two::gpt-5');
      expect(chat.read()?.id, 'two::gpt-5');
      expect(directory.reasoningEffortFor(chat.read()), 'high');
      expect(
        directory.reasoningEffortFor(chat.read(), persistedEffort: 'low'),
        'low',
      );
      desktop = desktop.setDefaultOptionId(AiModelKind.chat, null);
      container.invalidate(chatDirectory);
      expect(configured.read(), isNull);
      expect(chat.read()?.id, 'one::gpt-5');
      expect(chat.read()?.isDefault, isFalse);
      expect(container.read(chatDirectory).defaultChatReasoningEffort, isNull);
    });

    test('video, audio and transcription keep explicit model selection', () {
      final container = ProviderContainer.test(
        overrides: [aiSettingsProvider.overrideWithValue(settings)],
      );
      for (final kind in [
        AiModelKind.video,
        AiModelKind.audio,
        AiModelKind.music,
        AiModelKind.asr,
      ]) {
        expect(
          container.read(availableAiModelOptionsByKindProvider(kind)),
          isNotEmpty,
        );
        expect(
          container.read(resolvedAiModelOptionForKindProvider(kind: kind)),
          isNull,
        );
      }
    });

    test('identical IDs on two sources resolve to their own models', () {
      final other = AiModelDirectory.fromSettings(
        AiSettings(providers: [instance.copyWith(name: 'Computer')]),
        AiModelKind.asr,
      );
      final container = ProviderContainer.test(
        overrides: [
          aiSettingsProvider.overrideWithValue(settings),
          workspaceCapabilitiesProvider(
            computer,
          ).overrideWithValue(const WorkspaceCapabilities(canReadModels: true)),
          aiModelDirectoryProvider(
            computer,
            AiModelKind.asr,
          ).overrideWithValue(other),
        ],
      );
      final local = container
          .read(transcriptionModelsProvider(localSource))
          .single;
      final remote = container
          .read(transcriptionModelsProvider(computer))
          .single;
      expect(local.id, remote.id);
      expect(local.providerDisplayName, 'Studio');
      expect(remote.providerDisplayName, 'Computer');
      expect(
        () => container.read(
          availableAiModelOptionsByKindProvider(
            AiModelKind.chat,
            source: computer,
          ),
        ),
        unavailable,
      );
    });

    test('denied model access does not load the local settings', () {
      final container = ProviderContainer.test(
        overrides: [
          workspaceCapabilitiesProvider(
            localSource,
          ).overrideWithValue(const WorkspaceCapabilities()),
        ],
      );
      expect(
        () => container.read(
          aiModelDirectoryProvider(localSource, AiModelKind.chat),
        ),
        unavailable,
      );
      expect(container.read(aiSettingsProvider.exists), isFalse);
    });
  });

  group('AppSettings.defaultFontFamilyForLanguage', () {
    test('uses the bundled Chinese font for Chinese', () {
      expect(AppSettings.defaultFontFamilyForLanguage('zh_CN'), 'LXGWWenKai');
    });

    test('uses Literata as the default for English', () {
      expect(
        AppSettings.defaultFontFamilyForLanguage('en'),
        AppSettings.defaultEditorFontFamily,
      );
    });

    test('keeps entity recognition enabled and styles disabled by default', () {
      final settings = AppSettings(
        theme: AppTheme.reveric,
        themeMode: AppThemeMode.light,
        language: 'zh_CN',
        aiSettings: AiSettings.defaults(),
      );

      expect(settings.editorEntityRecognitionEnabled, isTrue);
      expect(settings.editorEntityItalic, isFalse);
      expect(settings.editorEntityHighlight, isFalse);
      expect(settings.editorEntityUnderline, isFalse);
      expect(settings.editorEntityBold, isFalse);
      expect(settings.editorEntityTextColorHex, isEmpty);
      expect(
        settings
            .copyWith(editorEntityRecognitionEnabled: false)
            .editorEntityRecognitionEnabled,
        isFalse,
      );
    });
  });
}
