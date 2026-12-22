// 职责: 起名助手按钮 — 嵌入 name/title 输入框的 suffixIcon，支持随机和 AI 起名（直接选用聊天模型）
// 关联文件:
//   lib/shared/components/reveric_dialog.dart
//   lib/shared/components/reveric_button.dart
//   lib/shared/hooks/use_ai_mode_model_selection.dart
//   lib/desktop/widgets/ai/model/model_selector.dart
//   lib/shared/services/name_generator_service.dart
//   lib/shared/services/ai/chat.dart
//   lib/shared/providers/ai_providers.dart
//   lib/shared/providers/settings_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/name_assistant.json
//   assets/translations/zh-CN/name_assistant.json
//   assets/translations/en/subagent.json
//   assets/translations/zh-CN/subagent.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../desktop/widgets/ai/model/model_selector.dart';
import '../components/reveric_button.dart';
import '../components/reveric_dialog.dart';
import '../database/app_database.dart';
import '../hooks/use_ai_mode_model_selection.dart';
import '../localization/app_localization.dart';
import '../localization/locale_keys.dart';
import '../models/ai_provider.dart';
import '../models/work_ref.dart';
import '../providers/ai_providers.dart' show aiHttpClientRegistryProvider;
import '../providers/settings_providers.dart';
import '../services/ai/ai_service_config.dart';
import '../services/ai/chat.dart';
import '../services/name_generator_service.dart';
import '../theme/theme.dart';

typedef NameAssistantAiGenerator =
    Future<List<String>> Function({
      required NameType type,
      required AiModelOption model,
      required String? reasoningEffort,
      required int count,
      String? context,
      Novel? novel,
      String? entityDescription,
    });

class NameAssistantButton extends StatelessWidget {
  const NameAssistantButton({
    super.key,
    required this.nameType,
    required this.onNameGenerated,
    this.novelContext,
    this.novel,
    this.entityDescription,
    @visibleForTesting this.generateAiNames,
  });

  final NameType nameType;
  final ValueChanged<String> onNameGenerated;
  final String? novelContext;
  final Novel? novel;
  final String? entityDescription;
  final NameAssistantAiGenerator? generateAiNames;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return IconButton(
      icon: RevericIcon(
        RevericIcons.auto_awesome_outlined,
        size: 16,
        color: colors.textSubtle,
      ),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      tooltip: context.t(LocaleKeys.commonNameAssistant),
      onPressed: () => _showPickerDialog(context),
    );
  }

  void _showPickerDialog(BuildContext context) {
    showRevericDialog<void>(
      context: context,
      builder: (ctx) => _NamePickerDialog(
        nameType: nameType,
        novelContext: novelContext,
        novel: novel,
        entityDescription: entityDescription,
        onNameGenerated: onNameGenerated,
        generateAiNames: generateAiNames,
      ),
    );
  }
}

class _NamePickerDialog extends HookConsumerWidget {
  const _NamePickerDialog({
    required this.nameType,
    required this.onNameGenerated,
    this.novelContext,
    this.novel,
    this.entityDescription,
    this.generateAiNames,
  });

  final NameType nameType;
  final ValueChanged<String> onNameGenerated;
  final String? novelContext;
  final Novel? novel;
  final String? entityDescription;
  final NameAssistantAiGenerator? generateAiNames;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    final isGenerating = useState(false);
    final error = useState<String?>(null);
    final selectedName = useState<String?>(null);
    final generatedNames = useState<List<String>>(const []);

    final models = useAiModeModelSelection(ref);
    final directory = ref.watch(
      aiModelDirectoryProvider(localSource, AiModelKind.chat),
    );
    final displayed = models.displayed;
    final effectiveEffort = directory.reasoningEffortFor(
      displayed,
      persistedEffort: models.selectedEffort,
    );

    final typeLabel = switch (nameType) {
      NameType.character => context.t(LocaleKeys.entityTypeCharacter),
      NameType.skill => context.t(LocaleKeys.entityTypeSkill),
      NameType.item => context.t(LocaleKeys.entityTypeItem),
      NameType.creature => context.t(LocaleKeys.entityTypeCreature),
      NameType.location => context.t(LocaleKeys.entityTypeLocation),
    };

    void handleRandom() {
      error.value = null;
      final names = NameGeneratorService.randomNames(
        nameType,
        count: NameGeneratorService.aiNameBatchSize,
      );
      generatedNames.value = names;
      selectedName.value = names.first;
    }

    Future<void> handleAI() async {
      final option = models.runnable();
      if (option == null) {
        return;
      }
      final effort = directory.reasoningEffortFor(
        option,
        persistedEffort: models.selectedEffort,
      );

      isGenerating.value = true;
      error.value = null;
      selectedName.value = null;
      generatedNames.value = const [];

      try {
        final List<String> names;
        if (generateAiNames case final generator?) {
          names = await generator(
            type: nameType,
            model: option,
            reasoningEffort: effort,
            count: NameGeneratorService.aiNameBatchSize,
            context: novelContext,
            novel: novel,
            entityDescription: entityDescription,
          );
        } else {
          final config = ref.read(
            currentAiConfigProvider(
              providerId: option.providerId,
              model: option.model,
            ),
          );
          if (config == null || !config.isValid) {
            throw StateError('AI chat model is unavailable.');
          }
          final lease = ref.read(aiHttpClientRegistryProvider).acquire(config);
          final client = AiClient.fromConfig(
            AiServiceConfig(
              provider: config,
              chatModel: option.model,
              reasoningEffort: effort,
            ),
            httpClient: lease.client,
          );
          try {
            await client.initialize();
            names = await NameGeneratorService.generateAINames(
              type: nameType,
              aiClient: client,
              count: NameGeneratorService.aiNameBatchSize,
              context: novelContext,
              novel: novel,
              entityDescription: entityDescription,
            );
          } finally {
            client.dispose();
            lease.release();
          }
        }
        if (!context.mounted) return;
        isGenerating.value = false;
        generatedNames.value = names;
        selectedName.value = names.isNotEmpty ? names.first : null;
      } catch (_) {
        if (!context.mounted) return;
        isGenerating.value = false;
        error.value = context.t(LocaleKeys.nameAssistantAIError);
        generatedNames.value = const [];
        selectedName.value = null;
      }
    }

    return RevericDialog.panel(
      title: Text(
        context.t(
          LocaleKeys.nameAssistantTitle,
          namedArgs: {'type': typeLabel},
        ),
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (generatedNames.value.isNotEmpty) ...[
              _NameCandidates(
                names: generatedNames.value,
                selectedName: selectedName.value,
                onSelected: (name) => selectedName.value = name,
              ),
              const SizedBox(height: RevericSpacing.lg),
            ],
            if (isGenerating.value) ...[
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(RevericSpacing.x4l),
                  child: CircularProgressIndicator(),
                ),
              ),
              const SizedBox(height: RevericSpacing.md),
              Text(
                context.t(LocaleKeys.nameAssistantGenerating),
                style: typo.body.copyWith(color: colors.textSecondary),
                textAlign: TextAlign.center,
              ),
            ] else ...[
              _ActionButton(
                icon: RevericIcons.shuffle_outlined,
                label: context.t(LocaleKeys.nameAssistantRandom),
                onTap: handleRandom,
              ),
              const SizedBox(height: RevericSpacing.md),
              ModelSelector.field(
                availableModels: models.availableModels,
                selectedId: displayed?.id,
                onChanged: (optionId) {
                  if (optionId == null) return;
                  final picked = models.availableModels
                      .where((item) => item.id == optionId)
                      .firstOrNull;
                  if (picked != null) {
                    models.select(picked);
                  }
                },
                selectedEffort: effectiveEffort,
                onSelectWithEffort: models.selectWithEffort,
                placeholder: context.t(LocaleKeys.subagentModelNotSelected),
                emptyMessage: context.t(LocaleKeys.subagentNoModelsAvailable),
                dense: true,
                showAddModel: true,
              ),
              const SizedBox(height: RevericSpacing.sm),
              _ActionButton(
                icon: RevericIcons.auto_awesome_outlined,
                label: context.t(LocaleKeys.nameAssistantAI),
                onTap: displayed == null ? null : handleAI,
              ),
            ],
            if (error.value case final message?) ...[
              const SizedBox(height: RevericSpacing.md),
              Text(
                message,
                style: typo.bodySmall.copyWith(color: colors.warningText),
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
      width: 360 + RevericSpacing.x4l * 2,
      actions: [
        RevericButton.secondary(
          label: selectedName.value != null
              ? context.t(LocaleKeys.nameAssistantUseName)
              : context.t(LocaleKeys.commonCancel),
          onPressed: () {
            if (selectedName.value case final picked?) {
              onNameGenerated(picked);
            }
            Navigator.of(context).pop();
          },
        ),
      ],
    );
  }
}

class _NameCandidates extends StatelessWidget {
  const _NameCandidates({
    required this.names,
    required this.selectedName,
    required this.onSelected,
  });

  final List<String> names;
  final String? selectedName;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 260),
      child: SingleChildScrollView(
        child: Wrap(
          spacing: RevericSpacing.sm,
          runSpacing: RevericSpacing.sm,
          children: [
            for (final name in names)
              _NameCandidateChip(
                name: name,
                selected: name == selectedName,
                colors: colors,
                typo: typo,
                onTap: () => onSelected(name),
              ),
          ],
        ),
      ),
    );
  }
}

class _NameCandidateChip extends StatelessWidget {
  const _NameCandidateChip({
    required this.name,
    required this.selected,
    required this.colors,
    required this.typo,
    required this.onTap,
  });

  final String name;
  final bool selected;
  final RevericColors colors;
  final RevericTypography typo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textColor = selected ? colors.accent : colors.textPrimary;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(RevericRadius.large),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minWidth: 96),
          padding: const EdgeInsets.symmetric(
            horizontal: RevericSpacing.lg,
            vertical: RevericSpacing.md,
          ),
          decoration: BoxDecoration(
            color: selected
                ? colors.accent.withValues(alpha: 0.08)
                : colors.surface,
            borderRadius: BorderRadius.circular(RevericRadius.large),
            border: Border.all(
              color: selected ? colors.accent : colors.borderSubtle,
            ),
          ),
          child: Text(
            name,
            style: typo.uiSemibold.copyWith(color: textColor),
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final String icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final enabled = onTap != null;
    final foreground = enabled ? colors.accent : colors.textSubtle;
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: onTap,
        icon: RevericIcon(icon, size: 18, color: foreground),
        label: Text(label),
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.accent,
          disabledForegroundColor: colors.textSubtle,
          side: BorderSide(
            color: enabled
                ? colors.accent.withValues(alpha: 0.4)
                : colors.borderSubtle,
          ),
          padding: const EdgeInsets.symmetric(vertical: RevericSpacing.lg),
          textStyle: typo.ui.copyWith(color: foreground),
        ),
      ),
    );
  }
}
