// 职责: 验证供应商搜索、跨平台详情导航、渠道链接、配置编辑布局与新建草稿流程。
// 关联文件:
//   lib/shared/widgets/settings/ai_providers_section.dart
//   lib/shared/widgets/settings/provider_config_panel.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
import 'dart:async';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:reveric/shared/form/form.dart';
import 'package:reveric/shared/widgets/production/audio_model_picker.dart';
import 'package:reveric/shared/widgets/screenplay/storyboard_edit_form.dart'
    show ShotField;

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/components/reveric_search_field.dart';
import 'package:reveric/shared/components/reveric_segmented_control.dart';
import 'package:reveric/shared/components/reveric_select.dart';
import 'package:reveric/shared/components/reveric_text_field.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import '../../../helpers/test_asset_loader.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/audio/channels.dart';
import 'package:reveric/shared/models/provider_brand.dart';
import 'package:reveric/shared/providers/anonymous_reporting_providers.dart';
import 'package:reveric/shared/providers/device_id_providers.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/services/anonymous_outbox_service.dart';
import 'package:reveric/shared/services/device_id_service.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/guide/trigger.dart';
import 'package:reveric/shared/widgets/settings/ai_providers_section.dart';
import 'package:reveric/shared/widgets/settings/provider_config_panel.dart';
import 'package:reveric/shared/widgets/settings/provider_draft.dart';
import 'package:reveric/shared/widgets/settings/provider_logo.dart';
import 'package:reveric/shared/widgets/settings/provider_overview.dart';
import 'package:reveric/shared/widgets/settings/provider_type_picker.dart';
import 'package:reveric/shared/widgets/settings/mobile_provider_list.dart';
import 'package:reveric/shared/components/reveric_button.dart';
import 'package:reveric/shared/components/reveric_dialog.dart';
import 'package:reveric/mobile/widgets/sheet.dart';
import 'package:reveric/shared/components/reveric_filter_chip.dart';
import 'package:reveric/shared/localization/app_localization.dart';

final _metaso = aiProviderBuiltinById('metaso')!;
final _configs = [_metaso, aiProviderBuiltinById('deepseek')!];

class _Settings extends AppSettingsNotifier {
  final saved = <AiProvider>[];
  final added = <AiProvider>[];
  @override
  Future<AppSettings> build() async => AppSettings(
    theme: AppTheme.reveric,
    themeMode: AppThemeMode.light,
    language: 'en',
    aiSettings: AiSettings(providers: _configs),
  );
  @override
  Future<void> setAiProviderConfig(AiProvider config) async {
    saved.add(config);
  }

  @override
  Future<String> addCustomProvider(AiProvider config) async {
    added.add(config);
    return config.id;
  }
}

class _EnabledReportingConsent extends AnonymousReportingConsent {
  @override
  Future<bool> build() async => true;
}

class _ClickOutbox extends Fake implements AnonymousOutboxService {
  final events = <(String, String?, String)>[];

  @override
  bool get canEnqueue => true;

  @override
  Future<void> enqueue(AnonymousOutboxEventInput input) async {
    events.add((
      input.payload['event_type'] as String,
      input.payload['provider_type'] as String?,
      input.deviceId,
    ));
  }
}

class _TestDeviceIdService extends DeviceIdService {
  static const id = 'anonymous-test-device';

  @override
  Future<String> getOrCreate() async => id;
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({
      'anonymous_reporting_consent': false,
    });
    await EasyLocalization.ensureInitialized();
  });
  setUp(() => rootBundle.clear());
  testWidgets(
    'music selection restores the music tab and isolates speech candidates',
    (tester) async {
      final provider = aiProviderBuiltinById('openai')!.copyWith(
        type: 'minimax',
        enabled: true,
        audioModels: ['speech-2.8-hd'],
        musicModels: ['music-3.0'],
      );
      await tester.pumpWidget(
        _wrap(
          SizedBox(
            width: 222,
            child: HookBuilder(
              builder: (context) {
                final form = useForm<ShotField>(
                  listen: false,
                  initialValues: {
                    ShotField.model: (provider.id, 'music-3.0'),
                    ShotField.musicLyrics: 'lyrics',
                    ShotField.audioVoice: '',
                    ShotField.audioInstructions: '',
                  },
                );
                return HookedForm(
                  form: form,
                  child: ProductionAudioModelPicker(providers: [provider]),
                );
              },
            ),
          ),
          false,
        ),
      );
      await tester.pumpAndSettle();
      RevericSelect<(String, String)> picker() =>
          tester.widget(find.byType(RevericSelect<(String, String)>));
      expect(picker().items.single.label, 'music-3.0');
      await tester.tap(find.text('Audio'));
      await tester.pumpAndSettle();
      expect(picker().items.single.label, 'speech-2.8-hd');
      picker().onChanged((provider.id, 'speech-2.8-hd'));
      await tester.pumpAndSettle();
      expect(picker().value, (provider.id, 'speech-2.8-hd'));
      await tester.tap(find.text('Music'));
      await tester.pumpAndSettle();
      expect(picker().items.single.label, 'music-3.0');
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.android,
    }),
  );

  test('Bach has a bundled logo and follows 91Token', () async {
    final asset = providerLogoAsset('bach');
    expect(asset, isNotNull);
    expect((await rootBundle.load(asset!)).lengthInBytes, greaterThan(0));
    expect(providerChannelUrls['bach'], 'https://www.bach.art/api/keys');
    final types = providerTypePickerTypes();
    expect(types.indexOf('bach'), types.indexOf('token91') + 1);
    final ordered = AiSettings.mergeWithRequiredProviders([
      aiProviderBuiltinById('bach')!,
      aiProviderBuiltinById('token91')!,
      aiProviderBuiltinById('metaso')!,
    ]);
    expect(ordered.map((provider) => provider.id), [
      'metaso',
      'token91',
      'bach',
    ]);
    expect(providerTypePickerKinds('bach'), [AiModelKind.video]);
  });
  test('Sand AI appears between AtlasCloud and Agnes in the picker', () {
    final types = providerTypePickerTypes();
    expect(types.skipWhile((type) => type != 'atlascloud').take(6), [
      'atlascloud',
      'sand_ai',
      'agnes',
      'openrouter',
      'aiapi_network',
      'openai_compatible',
    ]);
  });
  test('the picker offers Doubao Audio under audio and transcription', () {
    expect(providerTypePickerTypes(), contains('doubao_audio'));
    expect(providerTypePickerKinds('doubao_audio'), [
      AiModelKind.audio,
      AiModelKind.asr,
    ]);
    expect(providerTypePickerKinds('volcengine'), [
      AiModelKind.chat,
      AiModelKind.image,
      AiModelKind.video,
    ]);
  });
  testWidgets(
    'Chinese picker shows local names for TokenDance and MiMo and keeps MiMo presets',
    (tester) async {
      expect(providerTypePickerKinds('mimo'), [
        AiModelKind.chat,
        AiModelKind.audio,
      ]);
      await tester.pumpWidget(
        _wrap(
          ProviderTypePicker(showHeader: true, onPick: (_) {}),
          true,
          locale: const Locale('zh', 'CN'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('词元跳动'), findsOneWidget);
      expect(find.text('小米'), findsOneWidget);
      final draft = newProviderDraft(tester.element(find.text('小米')), 'mimo');
      expect(draft.name, '小米');
      expect(draft.effectiveBaseUrl, 'https://api.xiaomimimo.com/v1');
      expect(draft.availableModels, mimoPresetChatModels);
      expect(draft.availableAudioModels, audioModelsForProvider('mimo'));
      expect(
        draft.copyWith(apiKey: 'test-key').enableValidationMessage,
        isNull,
      );
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.android,
    }),
  );
  testWidgets(
    'MiMo saves the selected cluster using the provider Base URL',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final original = aiProviderBuiltinById('openai')!.copyWith(
        type: 'mimo',
        builtin: false,
        baseUrl: mimoDefaultBaseUrl,
        apiKey: 'tp-test-key',
        models: mimoPresetChatModels,
        audioModels: audioModelsForProvider('mimo'),
      );
      var config = original;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appSettingsProvider.overrideWith(_Settings.new)],
          child: _wrap(
            StatefulBuilder(
              builder: (context, setState) => ProviderConfigForm(
                config: config,
                onChanged: (next) async => setState(() => config = next),
                badge: const SizedBox.shrink(),
                headerActions: const [],
              ),
            ),
            false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final selector = find.byType(RevericSelect<String>);
      expect(
        tester
            .widget<RevericSelect<String>>(selector)
            .items
            .map((item) => item.value),
        [mimoDefaultBaseUrl, ...mimoTokenPlanBaseUrls],
      );
      await tester.ensureVisible(selector);
      for (final url in [...mimoTokenPlanBaseUrls, mimoDefaultBaseUrl]) {
        await tester.tap(selector);
        await tester.pumpAndSettle();
        await tester.tap(find.text(Uri.parse(url).host).last);
        await tester.pumpAndSettle();
        expect(config, original.copyWith(baseUrl: url));
        expect(config.effectiveBaseUrl, url);
        expect(tester.widget<RevericSelect<String>>(selector).value, url);
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.android,
    }),
    timeout: const Timeout(Duration(minutes: 1)),
  );
  for (final (type, originalUrl, otherUrl) in [
    ('api88', api88LegacyBaseUrl, api88DefaultBaseUrl),
    ('agnes', agnesDefaultBaseUrl, agnesChinaBaseUrl),
  ]) {
    testWidgets(
      '$type switches between its domains using the existing provider config',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final original =
            aiProviderBuiltinById(type == 'api88' ? type : 'openai')!.copyWith(
              type: type,
              builtin: type == 'api88',
              baseUrl: originalUrl,
              apiKey: 'existing-key',
              models: ['existing-model'],
            );
        var config = original;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appSettingsProvider.overrideWith(_Settings.new)],
            child: _wrap(
              StatefulBuilder(
                builder: (context, setState) => ProviderConfigForm(
                  config: config,
                  onChanged: (next) async => setState(() => config = next),
                  badge: const SizedBox.shrink(),
                  headerActions: const [],
                ),
              ),
              false,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final control = find.byType(RevericSegmentedControl<String>);
        expect(
          tester.widget<RevericSegmentedControl<String>>(control).selected,
          originalUrl,
        );
        final otherSite = find.text(Uri.parse(otherUrl).host);
        await tester.ensureVisible(otherSite);
        await tester.tap(otherSite);
        await tester.pumpAndSettle();
        expect(config, original.copyWith(baseUrl: otherUrl));
        expect(config.effectiveBaseUrl, otherUrl);
        expect(
          tester.widget<RevericSegmentedControl<String>>(control).selected,
          otherUrl,
        );
        await tester.tap(find.text(Uri.parse(originalUrl).host));
        await tester.pumpAndSettle();
        expect(config, original);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.android,
      }),
      timeout: const Timeout(Duration(minutes: 1)),
    );
  }
  testWidgets(
    '88API domain tab updates immediately before save completes and rolls back on failure',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final original = aiProviderBuiltinById(
        'api88',
      )!.copyWith(baseUrl: api88LegacyBaseUrl, apiKey: 'existing-key');
      final pendingSave = Completer<void>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appSettingsProvider.overrideWith(_Settings.new)],
          child: _wrap(
            ProviderConfigForm(
              config: original,
              onChanged: (_) => pendingSave.future,
              badge: const SizedBox.shrink(),
              headerActions: const [],
            ),
            false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final controlFinder = find.byType(RevericSegmentedControl<String>);
      expect(
        tester.widget<RevericSegmentedControl<String>>(controlFinder).selected,
        api88LegacyBaseUrl,
      );

      final net = find.text('api.88api.net');
      await tester.ensureVisible(net);
      await tester.tap(net);
      await tester.pump();

      expect(
        tester.widget<RevericSegmentedControl<String>>(controlFinder).selected,
        api88DefaultBaseUrl,
      );

      pendingSave.completeError(StateError('save failed'));
      await tester.pumpAndSettle();

      expect(
        tester.widget<RevericSegmentedControl<String>>(controlFinder).selected,
        api88LegacyBaseUrl,
      );
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets(
      'plugin provider type uses string identity on $platform',
      (tester) async {
        const type = 'plugin:test.media';
        aiProviderTypeConfigs[type] = const AiProviderTypeConfig(
          displayName: 'Workflow media',
          modelIdSource: ModelIdSource.registered,
          providerModelKinds: {AiModelKind.image, AiModelKind.video},
        );
        addTearDown(() => aiProviderTypeConfigs.remove(type));
        String? picked;
        late BuildContext pickerContext;
        await tester.pumpWidget(
          _wrap(
            Builder(
              builder: (context) {
                pickerContext = context;
                return SizedBox(
                  width: 360,
                  child: ProviderTypePicker(
                    showHeader: true,
                    onPick: (value) => picked = value,
                  ),
                );
              },
            ),
            false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('API formats'));
        await tester.pumpAndSettle();
        expect(find.text('Workflow media'), findsNothing);
        await tester.tap(find.text('Plugins'));
        await tester.pumpAndSettle();
        expect(find.text('OpenAI Compatible'), findsNothing);
        await tester.tap(find.widgetWithText(RevericFilterChip, 'Video'));
        await tester.pumpAndSettle();
        await tester.pumpAndSettle();
        expect(find.text('Workflow media').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Workflow media'));
        expect(picked, type);
        final draft = newProviderDraft(pickerContext, picked!);
        expect(draft.type, type);
        expect(draft.name, 'Workflow media');
        expect(draft.apiKey, isEmpty);
        expect(draft.baseUrl, isEmpty);
        expect(draft.supportedModelKinds, {
          AiModelKind.image,
          AiModelKind.video,
        });
        expect(draft.enabled, false);
        // Reopening a selected plugin starts in its own group.
        await tester.pumpWidget(
          _wrap(
            SizedBox(
              width: 320,
              child: ProviderTypePicker(
                key: const ValueKey('selected-plugin'),
                selected: type,
                showHeader: true,
                onPick: (_) {},
              ),
            ),
            false,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Workflow media'), findsOneWidget);
        expect(tester.takeException(), isNull);
        aiProviderTypeConfigs.remove(type);
        await tester.pumpWidget(
          _wrap(
            SizedBox(
              width: 320,
              child: ProviderTypePicker(
                key: const ValueKey('no-plugins'),
                showHeader: true,
                onPick: (_) {},
              ),
            ),
            false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Plugins'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Enable a provider plugin in Settings → Plugins to add it here.',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(platform),
      timeout: const Timeout(Duration(minutes: 1)),
    );
  }
  testWidgets(
    'mobile model selection leaves the API key unfocused until tapped again',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      var config = aiProviderBuiltinById(
        'openai',
      )!.copyWith(type: 'minimax', apiKey: '', models: const []);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appSettingsDatabaseProvider.overrideWithValue(db)],
          child: _wrap(
            StatefulBuilder(
              builder: (context, setState) => ProviderConfigForm(
                config: config,
                onChanged: (next) async => setState(() => config = next),
                badge: const SizedBox.shrink(),
                headerActions: const [],
              ),
            ),
            false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final keyField = find.descendant(
        of: find.widgetWithText(RevericTextField, 'API Key'),
        matching: find.byType(EditableText),
      );
      bool keyHasFocus() =>
          tester.widget<EditableText>(keyField).focusNode.hasFocus;
      expect(keyHasFocus(), isFalse);
      await tester.enterText(keyField, 'test-key');
      await tester.pumpAndSettle();
      expect(keyHasFocus(), isTrue);

      await tester.tap(find.text('Fetch models').first);
      await tester.pumpAndSettle();
      final model = minimaxPresetChatModels.first;
      await tester.tap(find.text(model));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(RevericButton, 'Confirm'));
      await tester.pumpAndSettle();
      expect(config.models, [model]);
      expect(config.apiKey, 'test-key');
      expect(keyHasFocus(), isFalse);
      expect(tester.testTextInput.isVisible, isFalse);

      await tester.tap(keyField);
      await tester.pumpAndSettle();
      expect(keyHasFocus(), isTrue);
      await tester.tap(find.text('Fetch models').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(RevericSearchField), 'MiniMax');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(RevericButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(keyHasFocus(), isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(config.apiKey, 'test-key');
      expect(config.models, [model]);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    timeout: const Timeout(Duration(minutes: 1)),
  );
  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets(
      'model discovery selection preserves unavailable IDs on $platform',
      (tester) async {
        await tester.binding.setSurfaceSize(
          Size(platform == TargetPlatform.android ? 360 : 900, 700),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));
        Set<String>? selected;
        await tester.pumpWidget(
          _wrap(
            Builder(
              builder: (context) => Center(
                child: RevericButton.primary(
                  label: 'Fetch',
                  onPressed: () async {
                    Widget builder(BuildContext context) =>
                        ProviderModelsDialogContent(
                          config: aiProviderBuiltinById('openai')!,
                          kind: AiModelKind.image,
                          existingModels: {'gone'},
                          loadModels: () async => ['known', 'gone'],
                          labelForModel: (id) => id == 'known'
                              ? 'Custom workflow'
                              : 'gone · unavailable',
                        );
                    selected = platform == TargetPlatform.android
                        ? await showMobileSheet<Set<String>>(
                            context: context,
                            builder: builder,
                          )
                        : await showRevericDialog<Set<String>>(
                            context: context,
                            builder: builder,
                          );
                  },
                ),
              ),
            ),
            false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Fetch'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<CheckboxListTile>(
                find.widgetWithText(CheckboxListTile, 'gone · unavailable'),
              )
              .value,
          true,
        );
        await tester.tap(find.text('Custom workflow'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(RevericButton, 'Confirm'));
        await tester.pumpAndSettle();
        expect(selected, {'known', 'gone'});
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(platform),
      timeout: const Timeout(Duration(minutes: 1)),
    );
  }
  for (final (type, baseUrl) in [
    ('apikey', 'https://api.apikey.fan/v1'),
    ('noonoo', 'https://api.noonoo.ai/v1'),
    ('infistar', 'https://infistar.cc/v1'),
    ('apibar', 'https://apibar.net/v1'),
  ]) {
    for (final (platform, locale) in [
      (TargetPlatform.macOS, const Locale('en')),
      (TargetPlatform.android, const Locale('zh', 'CN')),
    ]) {
      testWidgets(
        '$type sponsor overview and links on $platform in $locale',
        (tester) async {
          final mobile = platform == TargetPlatform.android;
          await tester.binding.setSurfaceSize(Size(mobile ? 360 : 900, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final launched = <String>[];
          const channel = MethodChannel('plugins.flutter.io/url_launcher');
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            (call) async {
              if (call.method == 'launch') {
                launched.add((call.arguments as Map)['url'] as String);
              }
              return true;
            },
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(channel, null),
          );
          late AiProvider draft;
          final outbox = _ClickOutbox();
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appSettingsProvider.overrideWith(() => _Settings()),
                anonymousReportingConsentProvider.overrideWith(
                  _EnabledReportingConsent.new,
                ),
                deviceIdServiceProvider.overrideWith(
                  (_) => _TestDeviceIdService(),
                ),
                anonymousOutboxServiceProvider.overrideWithValue(outbox),
              ],
              child: _wrap(
                SingleChildScrollView(
                  child: Builder(
                    builder: (context) {
                      draft = newProviderDraft(context, type);
                      return ProviderOverview(config: draft);
                    },
                  ),
                ),
                locale.languageCode == 'zh',
                locale: locale,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(draft.name, switch (type) {
            'apikey' => 'APIKEY.FAN',
            'apibar' => 'APIBar',
            'noonoo' => 'noonoo.ai',
            _ => locale.languageCode == 'zh' ? '无限星河' : 'Infistar',
          });
          expect(draft.effectiveBaseUrl, baseUrl);
          expect(draft.supportedModelKinds, {
            AiModelKind.chat,
            AiModelKind.image,
            AiModelKind.video,
            if (type != 'apibar') AiModelKind.audio,
          });
          expect(draft.supportedModelKinds, isNot(contains(AiModelKind.asr)));
          final types = providerTypePickerTypes();
          expect(
            types.indexOf(type),
            types.indexOf(switch (type) {
                  'apibar' => 'api88',
                  'apikey' => 'apibar',
                  'noonoo' => 'bach',
                  _ => 'noonoo',
                }) +
                1,
          );
          if (type == 'infistar') {
            expect(types.indexOf('token91'), types.indexOf('apikey') + 1);
            expect(types.indexOf('bach'), types.indexOf('token91') + 1);
            expect(types.indexOf('noonoo'), types.indexOf('bach') + 1);
            expect(types.indexOf('ooki'), types.indexOf('infistar') + 1);
          }
          if (type == 'apibar') {
            final zh = locale.languageCode == 'zh';
            expect(
              find.text(zh ? '一把密钥，调用多款模型' : 'One key, many models'),
              findsOneWidget,
            );
            for (final price in [
              '¥0.40',
              '¥1.00',
              '¥0.04',
              '¥6.50',
              '¥45.30',
            ]) {
              expect(find.text(price), findsOneWidget);
            }
            expect(find.text(zh ? '约 1.4 折' : '≈86% off'), findsOneWidget);
            expect(
              find.text(locale.languageCode == 'zh' ? '推广' : 'Sponsored'),
              findsOneWidget,
            );
            expect(
              providerChannelUrls[type],
              'https://apibar.net/console/#/keys',
            );
            expect(
              (await rootBundle.load(providerLogoAsset(type)!)).lengthInBytes,
              greaterThan(0),
            );
          } else {
            expect(find.text('Claude · GPT · Gemini'), findsOneWidget);
          }
          final buttons = find.byType(RevericButton);
          expect(buttons, findsNWidgets(2));
          for (var i = 0; i < 2; i++) {
            await tester.ensureVisible(buttons.at(i));
            await tester.tap(buttons.at(i));
            await tester.pumpAndSettle();
          }
          expect(launched, [
            providerChannelUrls[type],
            switch (type) {
              'apibar' => 'https://apibar.net/models/',
              'apikey' => 'https://apikey.fun/pricing?aff=axonhub',
              'noonoo' => 'https://noonoo.ai/?aff=Y3u6#pricing',
              _ => 'https://infistar.cc/pricing?aff=FQHYXMMS&ref_source=link',
            },
          ]);
          expect(
            outbox.events,
            List.filled(2, (
              'provider_link_click',
              type,
              _TestDeviceIdService.id,
            )),
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        },
        variant: TargetPlatformVariant.only(platform),
        timeout: const Timeout(Duration(minutes: 1)),
      );
    }
  }
  for (final (platform, locale) in [
    (TargetPlatform.macOS, const Locale('en')),
    (TargetPlatform.android, const Locale('zh', 'CN')),
  ]) {
    testWidgets(
      'token91 sponsor overview and link on $platform in $locale',
      (tester) async {
        final mobile = platform == TargetPlatform.android;
        await tester.binding.setSurfaceSize(Size(mobile ? 360 : 900, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final launched = <String>[];
        const channel = MethodChannel('plugins.flutter.io/url_launcher');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            if (call.method == 'launch') {
              launched.add((call.arguments as Map)['url'] as String);
            }
            return true;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        final token91 = aiProviderBuiltinById('token91')!;
        final outbox = _ClickOutbox();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appSettingsProvider.overrideWith(() => _Settings()),
              anonymousOutboxServiceProvider.overrideWithValue(outbox),
            ],
            child: _wrap(
              SingleChildScrollView(child: ProviderOverview(config: token91)),
              locale.languageCode == 'zh',
              locale: locale,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(token91.name, '91Token');
        expect(token91.effectiveBaseUrl, 'https://api.91token.com/v1');
        expect(token91.supportedModelKinds, {
          AiModelKind.chat,
          AiModelKind.image,
          AiModelKind.video,
          AiModelKind.audio,
        });
        expect(token91.supportedModelKinds, isNot(contains(AiModelKind.asr)));
        expect(
          find.text(locale.languageCode == 'zh' ? '推广' : 'Sponsored'),
          findsOneWidget,
        );
        expect(find.text('GPT · Claude · Gemini · DeepSeek'), findsOneWidget);
        final button = find.byType(RevericButton);
        expect(button, findsOneWidget);
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(launched, [providerChannelUrls['token91']]);
        expect(outbox.events, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(platform),
      timeout: const Timeout(Duration(minutes: 1)),
    );

    testWidgets(
      'modelgo sponsor overview and links on $platform in $locale',
      (tester) async {
        final mobile = platform == TargetPlatform.android;
        await tester.binding.setSurfaceSize(Size(mobile ? 360 : 900, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final launched = <String>[];
        const channel = MethodChannel('plugins.flutter.io/url_launcher');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            if (call.method == 'launch') {
              launched.add((call.arguments as Map)['url'] as String);
            }
            return true;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        final modelgo = aiProviderBuiltinById('modelgo')!;
        final outbox = _ClickOutbox();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appSettingsProvider.overrideWith(() => _Settings()),
              anonymousOutboxServiceProvider.overrideWithValue(outbox),
            ],
            child: _wrap(
              SingleChildScrollView(child: ProviderOverview(config: modelgo)),
              locale.languageCode == 'zh',
              locale: locale,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(modelgo.name, 'ModelGo');
        expect(modelgo.effectiveBaseUrl, 'https://api.modelgo.ai/v1');
        expect(
          find.text(locale.languageCode == 'zh' ? '推广' : 'Sponsored'),
          findsOneWidget,
        );
        expect(find.text('GPT · Claude · Gemini · DeepSeek'), findsOneWidget);
        expect(find.text('\$25'), findsOneWidget);
        expect(
          find.text(
            locale.languageCode == 'zh' ? '首充奖励' : 'First top-up bonus',
          ),
          findsOneWidget,
        );
        final buttons = find.byType(RevericButton);
        expect(buttons, findsNWidgets(2));
        await tester.ensureVisible(buttons.first);
        await tester.tap(buttons.first);
        await tester.pumpAndSettle();
        await tester.ensureVisible(buttons.last);
        await tester.tap(buttons.last);
        await tester.pumpAndSettle();
        expect(launched, [
          providerChannelUrls['modelgo'],
          'https://modelgo.ai/zh/docs/quickstart/overview/?utm_source=reveric&utm_medium=sponsorship&utm_content=readme&campaign_id=reveric&ad_group_id=readme',
        ]);
        expect(outbox.events, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(platform),
      timeout: const Timeout(Duration(minutes: 1)),
    );
  }
  testWidgets(
    'Qwen Token Plan draft and referral link',
    (tester) async {
      expect(providerTypePickerTypes(), contains('qwen_token_plan'));
      final launched = <String>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'launch') {
          launched.add((call.arguments as Map)['url'] as String);
        }
        return true;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      late AiProvider draft;
      await tester.pumpWidget(
        ProviderScope(
          child: _wrap(
            Builder(
              builder: (context) {
                draft = newProviderDraft(context, 'qwen_token_plan');
                return ProviderOverview(config: draft);
              },
            ),
            false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(draft.type, 'qwen_token_plan');
      expect(draft.name, 'Qwen Token Plan');
      expect(
        draft.baseUrl,
        'https://token-plan.maas.qianwenaiapi.com/compatible-mode/v1',
      );
      expect(
        find.text(
          'Access Qwen Token Plan for chat, image, video, and speech generation using your plan API key.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byType(RevericButton));
      await tester.pumpAndSettle();
      expect(launched, [providerChannelUrls['qwen_token_plan']]);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    timeout: const Timeout(Duration(minutes: 1)),
  );
  testWidgets(
    'all bundled provider logos and an unknown channel render offline',
    (tester) async {
      expect(
        providerLogoAsset('openai_compatible'),
        providerLogoAsset('openai'),
      );
      await tester.pumpWidget(
        _wrap(
          Wrap(
            children: [
              for (final type in {
                ...providerLogoAssets.keys,
                'sand_ai',
                'codex',
                'custom',
              })
                ProviderLogo(type: type),
            ],
          ),
          false,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final sandAiLogo = find.byWidgetPredicate(
        (widget) => widget is ProviderLogo && widget.type == 'sand_ai',
      );
      expect(
        find.descendant(of: sandAiLogo, matching: find.byType(Image)),
        findsOneWidget,
      );
      expect(find.text('C'), findsOneWidget);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  for (final (platform, dark) in [
    (TargetPlatform.macOS, false),
    (TargetPlatform.macOS, true),
    (TargetPlatform.android, true),
  ]) {
    testWidgets(
      '$platform dark=$dark searches, opens details and saves the key',
      (tester) async {
        final mobile = platform == TargetPlatform.android;
        await tester.binding.setSurfaceSize(Size(mobile ? 360 : 900, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final settings = _Settings();
        final launched = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/url_launcher'),
          (call) async {
            if (call.method == 'launch') {
              launched.add((call.arguments as Map)['url'] as String);
            }
            return true;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/url_launcher'),
            null,
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              guideTourAutoTriggerProvider.overrideWithValue(false),
              appSettingsProvider.overrideWith(() => settings),
              aiSettingsProvider.overrideWithValue(
                AiSettings(providers: _configs),
              ),
            ],
            child: _wrap(const AiProvidersSection(), dark),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final search = find.descendant(
          of: find.byType(RevericSearchField),
          matching: find.byType(EditableText),
        );
        await tester.enterText(search, 'seedance');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('DeepSeek'), findsNothing);
        await tester.enterText(search, 'no-such-provider');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('No matches'), findsOneWidget);
        await tester.enterText(search, '');
        await tester.pump();
        expect(find.text('DeepSeek'), findsOneWidget);
        expect(
          find.text('MiniMax H3 from ¥0.01/s · HappyWan 42% off'),
          findsOneWidget,
        );
        if (mobile) {
          await tester.tap(find.text('METASO'));
          await tester.pumpAndSettle();
        }
        expect(find.byType(ProviderConfigPanel), findsOneWidget);
        expect(find.text('0.01'), findsOneWidget);
        expect(find.text('0.016'), findsOneWidget);
        expect(find.text('1080P'), findsOneWidget);
        expect(find.text('HappyWan'), findsOneWidget);
        expect(find.text('Limited-time'), findsOneWidget);
        expect(find.text('42%'), findsOneWidget);
        expect(find.text('off'), findsOneWidget);
        expect(find.byType(ProviderLogo), findsWidgets);
        expect(
          find.descendant(
            of: find.byType(ProviderConfigPanel),
            matching: find.text('Chat models'),
          ),
          findsNothing,
        );
        expect(find.text('happywan'), findsOneWidget);
        expect(find.text('seedance-2.0'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.text('Go to METASO · Get API key'));
        await tester.tap(find.text('Go to METASO · Get API key'));
        await tester.pumpAndSettle();
        expect(launched, ['https://metaso.cn/minimax-h3/?s=Reveric']);
        final keyField = find.descendant(
          of: find.widgetWithText(RevericTextField, 'API Key'),
          matching: find.byType(EditableText),
        );
        await tester.ensureVisible(keyField);
        await tester.enterText(keyField, 'test-key');
        await tester.pumpAndSettle();
        expect(settings.saved.last.apiKey, 'test-key');
        expect(settings.saved.last.videoModels, _metaso.videoModels);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(platform),
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

  _draftFlowTests();
}

Future<_Settings> _pumpSection(
  WidgetTester tester, {
  required bool mobile,
}) async {
  await tester.binding.setSurfaceSize(Size(mobile ? 360 : 900, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final settings = _Settings();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        guideTourAutoTriggerProvider.overrideWithValue(false),
        appSettingsProvider.overrideWith(() => settings),
        aiSettingsProvider.overrideWithValue(AiSettings(providers: _configs)),
      ],
      child: _wrap(const AiProvidersSection(), false),
    ),
  );
  await tester.pumpAndSettle();
  return settings;
}

void _draftFlowTests() {
  testWidgets(
    'desktop draft: pick a type, guard leaving, save creates the provider',
    (tester) async {
      final settings = await _pumpSection(tester, mobile: false);
      await tester.tap(find.text('Add Custom'));
      await tester.pumpAndSettle();
      expect(find.byType(ProviderTypePickerPanel), findsOneWidget);
      expect(find.text('TokenDance'), findsOneWidget);
      expect(find.text('Xiaomi MiMo'), findsOneWidget);
      expect(find.text('88API'), findsOneWidget);
      expect(find.text('OpenAI Compatible'), findsNothing);
      await tester.tap(find.text('API formats'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(RevericFilterChip),
          matching: find.text('Video'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('OpenAI Compatible'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('MiniMax'),
        100,
        scrollable: find.descendant(
          of: find.byType(ProviderTypePickerPanel),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(find.text('MiniMax'));
      await tester.pumpAndSettle();

      // 草稿在列表顶部与面板头部都标注未保存，未落库。
      expect(find.text('Unsaved'), findsNWidgets(2));
      expect(find.byType(ProviderConfigForm), findsOneWidget);
      expect(find.byType(ProviderConfigPanel), findsNothing);
      expect(find.text('Chat Models'), findsWidgets);
      expect(settings.added, isEmpty);
      expect(settings.saved, isEmpty);
      await tester.tap(
        find
            .descendant(
              of: find.byType(ProviderConfigForm),
              matching: find.text('MiniMax'),
            )
            .last,
      );
      await tester.pumpAndSettle();
      expect(find.byType(ProviderTypePicker), findsNothing);

      await tester.tap(find.text('DeepSeek'));
      await tester.pumpAndSettle();
      expect(find.text('Unsaved changes'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Unsaved'), findsNWidgets(2));

      await tester.tap(find.widgetWithText(RevericButton, 'Save'));
      await tester.pumpAndSettle();
      expect(settings.added, hasLength(1));
      expect(settings.added.single.type, 'minimax');
      expect(settings.added.single.name, 'MiniMax');
      expect(settings.added.single.builtin, isFalse);
      // 未填密钥和模型，不满足启用条件。
      expect(settings.added.single.enabled, isFalse);
      expect(find.text('Unsaved'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'desktop draft: discard returns to the previous provider',
    (tester) async {
      final settings = await _pumpSection(tester, mobile: false);
      await tester.tap(find.text('DeepSeek'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Custom'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('API formats'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OpenAI Compatible'));
      await tester.pumpAndSettle();
      expect(find.text('Unsaved'), findsNWidgets(2));

      await tester.tap(find.widgetWithText(RevericButton, 'Discard'));
      await tester.pumpAndSettle();
      expect(find.text('Unsaved'), findsNothing);
      final panel = tester.widget<ProviderConfigPanel>(
        find.byType(ProviderConfigPanel),
      );
      expect(panel.providerId, 'deepseek');
      expect(settings.added, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'mobile draft: sheet picks the type, back asks before discarding',
    (tester) async {
      final settings = await _pumpSection(tester, mobile: true);
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      expect(find.text('Add provider'), findsOneWidget);
      expect(find.text('88API'), findsOneWidget);
      expect(find.text('OpenAI Compatible'), findsNothing);
      await tester.tap(find.text('API formats'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(RevericFilterChip),
          matching: find.text('Video'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Doubao'));
      await tester.pumpAndSettle();
      expect(find.text('New provider'), findsOneWidget);
      expect(find.text('Unsaved'), findsOneWidget);
      await tester.tap(
        find
            .descendant(
              of: find.byType(ProviderConfigForm),
              matching: find.text('Doubao'),
            )
            .last,
      );
      await tester.pumpAndSettle();
      expect(find.byType(ProviderTypePicker), findsNothing);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Unsaved changes'), findsOneWidget);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('New provider'), findsNothing);
      expect(find.byType(MobileProviderList), findsOneWidget);
      expect(settings.added, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    timeout: const Timeout(Duration(minutes: 2)),
  );

  for (final (platform, locale) in [
    (TargetPlatform.macOS, const Locale('en')),
    (TargetPlatform.android, const Locale('zh', 'CN')),
  ]) {
    testWidgets(
      'PureFox promo copy and web links on $platform in $locale',
      (tester) async {
        final mobile = platform == TargetPlatform.android;
        await tester.binding.setSurfaceSize(Size(mobile ? 360 : 900, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final launched = <String>[];
        const channel = MethodChannel('plugins.flutter.io/url_launcher');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            if (call.method == 'launch') {
              launched.add((call.arguments as Map)['url'] as String);
            }
            return true;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        final purefox = aiProviderBuiltinById('purefox')!;
        final media = aiProviderBuiltinById('purefox_media')!;
        expect(purefox.effectiveBaseUrl, 'https://vip.purefox.org/v1');
        expect(media.effectiveBaseUrl, 'https://img.purefox.org/v1');
        final zh = locale.languageCode == 'zh';
        final outbox = _ClickOutbox();
        final overrides = [
          appSettingsProvider.overrideWith(() => _Settings()),
          anonymousReportingConsentProvider.overrideWith(
            _EnabledReportingConsent.new,
          ),
          deviceIdServiceProvider.overrideWith((_) => _TestDeviceIdService()),
          anonymousOutboxServiceProvider.overrideWithValue(outbox),
        ];
        await tester.pumpWidget(
          ProviderScope(
            overrides: overrides,
            child: _wrap(
              SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final config in [purefox, media])
                      ProviderOverview(config: config),
                  ],
                ),
              ),
              false,
              locale: locale,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(
            zh
                ? 'PureFox 中转站：一个 Key 畅用 GPT、Claude、Gemini 等主流模型，接入稳定省心。'
                : 'PureFox relay: use GPT, Claude, and Gemini with one key and a hassle-free setup.',
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            zh
                ? 'PureFox 生图站：Nano Banana、GPT Image、Seedream 一站直连，灵感即出图。'
                : 'PureFox image studio: Nano Banana, GPT Image, and Seedream direct for faster visuals.',
          ),
          findsOneWidget,
        );
        final buttons = find.byType(RevericButton);
        expect(buttons, findsNWidgets(2));
        for (var i = 0; i < 2; i++) {
          await tester.ensureVisible(buttons.at(i));
          await tester.tap(buttons.at(i));
          await tester.pumpAndSettle();
        }
        expect(launched, [
          providerChannelUrls['purefox'],
          providerChannelUrls['purefox_media'],
        ]);
        expect(launched.first, 'https://purefox.org/keys');
        expect(outbox.events, [
          ('provider_link_click', 'purefox', _TestDeviceIdService.id),
          ('provider_link_click', 'purefox_media', _TestDeviceIdService.id),
        ]);
        await tester.pumpWidget(
          ProviderScope(
            overrides: overrides,
            child: _wrap(
              SizedBox(
                width: mobile ? 360 : 320,
                child: Column(
                  children: [
                    for (final config in [purefox, media])
                      ProviderListItem(
                        config: config,
                        isSelected: false,
                        onTap: () {},
                      ),
                  ],
                ),
              ),
              false,
              locale: locale,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(
            zh
                ? '多模型一号通吃 · 接入省心'
                : 'One key, leading models · hassle-free setup',
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            zh ? '直连主流生图模型 · 专注出图' : 'Direct image models · made for creating',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(platform),
      timeout: const Timeout(Duration(minutes: 1)),
    );
  }
  for (final (platform, locale) in [
    (TargetPlatform.macOS, const Locale('en')),
    (TargetPlatform.android, const Locale('zh', 'CN')),
  ]) {
    testWidgets(
      'CompShare showcase card and list tagline on $platform in $locale',
      (tester) async {
        final mobile = platform == TargetPlatform.android;
        await tester.binding.setSurfaceSize(Size(mobile ? 360 : 900, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final launched = <String>[];
        const channel = MethodChannel('plugins.flutter.io/url_launcher');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            if (call.method == 'launch') {
              launched.add((call.arguments as Map)['url'] as String);
            }
            return true;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        final compshare = aiProviderBuiltinById('compshare')!;
        final zh = locale.languageCode == 'zh';
        final outbox = _ClickOutbox();
        final overrides = [
          appSettingsProvider.overrideWith(() => _Settings()),
          anonymousReportingConsentProvider.overrideWith(
            _EnabledReportingConsent.new,
          ),
          deviceIdServiceProvider.overrideWith((_) => _TestDeviceIdService()),
          anonymousOutboxServiceProvider.overrideWithValue(outbox),
        ];
        await tester.pumpWidget(
          ProviderScope(
            overrides: overrides,
            child: _wrap(
              SizedBox(
                width: mobile ? 360 : 320,
                child: ProviderListItem(
                  config: compshare,
                  isSelected: false,
                  onTap: () {},
                ),
              ),
              false,
              locale: locale,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(
            zh ? 'MiniMax H3 4K · 生图 · 配音' : 'MiniMax H3 4K · Image · Speech',
          ),
          findsOneWidget,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: overrides,
            child: _wrap(
              SingleChildScrollView(child: ProviderOverview(config: compshare)),
              false,
              locale: locale,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final mediaTitle = find.text(
          zh ? '图像与语音同密钥' : 'Images & speech included',
        );
        final upscale = find.text('4K');
        final price = find.text('0.08');
        expect(mediaTitle, findsOneWidget);
        expect(upscale, findsOneWidget);
        expect(price, findsOneWidget);
        // 亮点（同密钥多模态与 4K 规格）排在价格之前。
        expect(
          tester.getTopLeft(mediaTitle).dy,
          lessThan(tester.getTopLeft(upscale).dy),
        );
        expect(
          tester.getTopLeft(upscale).dy,
          lessThan(tester.getTopLeft(price).dy),
        );
        final cta = find.text(
          zh ? '前往优云智算 · 获取密钥' : 'Go to CompShare · Get API key',
        );
        expect(cta, findsOneWidget);
        await tester.ensureVisible(cta);
        await tester.tap(cta);
        await tester.pumpAndSettle();
        expect(launched, [providerChannelUrls['compshare']]);
        expect(outbox.events, [
          ('provider_link_click', 'compshare', _TestDeviceIdService.id),
        ]);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(platform),
      timeout: const Timeout(Duration(minutes: 1)),
    );

    testWidgets(
      'METASO showcase card and list tagline on $platform in $locale',
      (tester) async {
        final mobile = platform == TargetPlatform.android;
        final zh = locale.languageCode == 'zh';
        await tester.binding.setSurfaceSize(Size(mobile ? 360 : 900, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              guideTourAutoTriggerProvider.overrideWithValue(false),
              appSettingsProvider.overrideWith(() => _Settings()),
              aiSettingsProvider.overrideWithValue(
                AiSettings(providers: [_metaso]),
              ),
            ],
            child: _wrap(const AiProvidersSection(), false, locale: locale),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(
            zh
                ? 'MiniMax H3 ¥0.01/秒起 · HappyWan 5.8 折'
                : 'MiniMax H3 from ¥0.01/s · HappyWan 42% off',
          ),
          findsOneWidget,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              guideTourAutoTriggerProvider.overrideWithValue(false),
              appSettingsProvider.overrideWith(() => _Settings()),
              aiSettingsProvider.overrideWithValue(
                AiSettings(providers: [_metaso]),
              ),
            ],
            child: _wrap(
              SingleChildScrollView(child: ProviderOverview(config: _metaso)),
              false,
              locale: locale,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final h3Price = find.text('0.01');
        final happyWan = find.text('HappyWan');
        final badge = find.text(zh ? '限时折扣' : 'Limited-time');
        final discount = find.text(zh ? '5.8' : '42%');
        final unit = find.text(zh ? '折' : 'off');
        expect(h3Price, findsOneWidget);
        expect(happyWan, findsOneWidget);
        expect(badge, findsOneWidget);
        expect(discount, findsOneWidget);
        expect(unit, findsOneWidget);
        expect(
          tester.getTopLeft(h3Price).dy,
          lessThan(tester.getTopLeft(happyWan).dy),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(platform),
      timeout: const Timeout(Duration(minutes: 1)),
    );
  }
}

Widget _wrap(Widget child, bool dark, {Locale locale = const Locale('en')}) {
  final theme = dark ? RevericThemeData.revericDark : RevericThemeData.reveric;
  return EasyLocalization(
    supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
    path: 'assets/translations',
    assetLoader: const TestMergingAssetLoader(),
    startLocale: locale,
    fallbackLocale: const Locale('en'),
    child: Builder(
      builder: (context) => MaterialApp(
        localizationsDelegates: context.revericLocalizationDelegates,
        supportedLocales: context.supportedLocales,
        locale: context.locale,
        theme: theme.toThemeData(),
        builder: (_, child) => RevericTheme(data: theme, child: child!),
        home: Scaffold(body: child),
      ),
    ),
  );
}
