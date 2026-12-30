// 职责: 在音频节点中按音频、音乐分类选择已启用的供应商型号。
// 关联文件:
//   lib/shared/widgets/production/audio_composer.dart
//   lib/shared/components/reveric_segmented_control.dart
//   lib/shared/widgets/screenplay/storyboard_edit_form.dart
//   lib/shared/models/ai_provider.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/provider.json
//   assets/translations/zh-CN/provider.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/form.md
//   .agents/rules/design-system.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import '../../components/reveric_segmented_control.dart';
import '../../components/reveric_select.dart';
import '../../form/form.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/ai_provider.dart';
import '../../models/audio/request.dart';
import '../../theme/theme.dart';
import '../screenplay/storyboard_edit_form.dart' show ShotField;
import 'platform_adapter.dart';

class ProductionAudioModelPicker extends HookWidget {
  const ProductionAudioModelPicker({super.key, required this.providers});
  final List<AiProvider> providers;

  @override
  Widget build(BuildContext context) {
    final form = useFormContext<ShotField>(context);
    final typo = RevericTheme.typographyOf(context);
    final tab = useState<AiModelKind?>(null);
    return HookedFormField<ShotField, (String, String)>(
      fieldHook: ShotField.model,
      notifyOnChange: true,
      builder: (value, changed, error) {
        final selected = providers.where((p) => p.id == value?.$1).firstOrNull;
        final kind = value != null && value.$2.isNotEmpty
            ? (selected?.typeConfig.musicProtocol?.lookup(value.$2) != null
                  ? AiModelKind.music
                  : AiModelKind.audio)
            : tab.value ?? AiModelKind.audio;
        return Wrap(
          spacing: RevericSpacing.sm,
          runSpacing: RevericSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: RevericSizes.buttonHeight * 4,
              child: RevericSegmentedControl<AiModelKind>(
                segments: [
                  RevericSegment(
                    value: AiModelKind.audio,
                    label: context.t(LocaleKeys.providerKindAudio),
                  ),
                  RevericSegment(
                    value: AiModelKind.music,
                    label: context.t(LocaleKeys.providerKindMusic),
                  ),
                ],
                selected: kind,
                onChanged: (next) {
                  if (kind == next) {
                    return;
                  }
                  tab.value = next;
                  form.updateValue(ShotField.audioVoice, '');
                  form.updateValue(ShotField.audioInstructions, '');
                  changed?.call(('', ''));
                },
              ),
            ),
            SizedBox(
              width: 180,
              child: RevericSelect<(String, String)>(
                value: value,
                compact: true,
                dropUp: true,
                searchable: true,
                height: 30,
                menuWidth: 240,
                leadingIcon: kind == AiModelKind.music
                    ? RevericIcons.music_notes
                    : RevericIcons.auto_awesome,
                onEmptyTap: () =>
                    productionPlatform(context).openProviderSettings(context),
                footerAction: (
                  label: context.t(LocaleKeys.aiAddModel),
                  onTap: () =>
                      productionPlatform(context).openProviderSettings(context),
                ),
                textStyle: typo.uiSmall,
                placeholder: context.t(LocaleKeys.storyboardModel),
                items: [
                  for (final p in providers)
                    if (p.enabled && p.supportsModelKind(kind))
                      for (final m in p.modelsForKind(kind))
                        RevericSelectItem(
                          value: (p.id, m),
                          label: m,
                          subtitle: p.name,
                        ),
                ],
                onChanged: (value) {
                  final picked = providers.firstWhere((p) => p.id == value.$1);
                  final next = AudioCapabilities.forProvider(
                    value.$2,
                    picked,
                  ).model;
                  form.updateValue(
                    ShotField.audioVoice,
                    next.voices.firstOrNull ?? '',
                  );
                  form.updateValue(ShotField.audioInstructions, '');
                  if (picked.typeConfig.musicProtocol
                          ?.lookup(value.$2)
                          ?.acceptsLyrics !=
                      true) {
                    form.updateValue(ShotField.musicLyrics, '');
                  }
                  changed?.call(value);
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
