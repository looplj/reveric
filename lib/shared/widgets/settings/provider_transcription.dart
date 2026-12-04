// 职责: 编辑供应商的语音识别模型列表。
// 关联文件:
//   lib/shared/widgets/settings/provider_config_panel.dart
//   lib/shared/models/transcription/catalog.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/provider.json
//   assets/translations/zh-CN/provider.json

import 'package:material_ui/material_ui.dart';

import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/ai_provider.dart';
import 'provider_models_editor.dart';

class ProviderTranscriptionSettings extends StatelessWidget {
  const ProviderTranscriptionSettings({
    super.key,
    required this.provider,
    required this.onModelsChanged,
    required this.fetchButton,
  });

  final AiProvider provider;
  final ValueChanged<List<String>> onModelsChanged;
  final Widget fetchButton;

  @override
  Widget build(BuildContext context) => ProviderModelsEditor(
    label: context.t(LocaleKeys.providerTranscription),
    hint: context.t(LocaleKeys.providerModelIdHint),
    models: provider.availableAsrModels,
    onChanged: onModelsChanged,
    fetchButton: fetchButton,
  );
}
