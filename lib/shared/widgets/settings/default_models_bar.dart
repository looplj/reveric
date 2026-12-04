// 职责: 模型配置页顶部默认模型卡片区 — 提供桌面高亮双列卡片与移动高亮双行卡片，配置全局默认聊天（含推理强度）与图像模型。
// 关联文件:
//   lib/shared/widgets/settings/ai_providers_section.dart
//   lib/shared/widgets/settings/mobile_provider_list.dart
//   lib/shared/providers/settings_providers.dart
//   lib/desktop/widgets/ai/model/model_selector.dart
//   lib/mobile/widgets/model_effort_sheet.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/agent_studio.json
//   assets/translations/zh-CN/agent_studio.json
//   assets/translations/en/subagent.json
//   assets/translations/zh-CN/subagent.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
//   .agents/rules/state-management.md
//   .agents/rules/i18n.md
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../desktop/widgets/ai/model/model_selector.dart';
import '../../../mobile/widgets/agent_edit_scaffold.dart';
import '../../../mobile/widgets/detail_scaffold.dart';
import '../../../mobile/widgets/model_effort_sheet.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/ai_provider.dart';
import '../../providers/settings_providers.dart';
import '../../theme/theme.dart';

final _log = AppLogger.forModule('DefaultModelsBar');

Future<void> _updateDefaultModel(
  BuildContext context,
  WidgetRef ref,
  AiModelKind kind,
  String? optionId,
) async {
  try {
    await ref
        .read(appSettingsProvider.notifier)
        .setDefaultAiModelForKind(kind, optionId);
  } catch (error, stackTrace) {
    _log.error(
      'update default $kind model failed',
      error: error,
      stackTrace: stackTrace,
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.t(LocaleKeys.commonSaveFailed))),
      );
    }
  }
}

Future<void> _updateChatEffort(
  BuildContext context,
  WidgetRef ref,
  AiModelOption option,
  String effort,
) async {
  try {
    await ref
        .read(appSettingsProvider.notifier)
        .setDefaultChatModelWithEffort(option, effort);
  } catch (error, stackTrace) {
    _log.error(
      'update default chat reasoning effort failed',
      error: error,
      stackTrace: stackTrace,
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.t(LocaleKeys.commonSaveFailed))),
      );
    }
  }
}

/// 桌面端模型配置页顶部默认模型卡片（默认聊天 + 默认图像）。
class DesktopDefaultModelsBar extends ConsumerWidget {
  const DesktopDefaultModelsBar({
    super.key,
    required this.aiSettings,
    this.guideKey,
  });

  final AiSettings aiSettings;
  final GlobalKey? guideKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final chatOptions = aiSettings.availableModelOptionsForKind(
      AiModelKind.chat,
    );
    final selectedChat = chatOptions
        .where((option) => option.id == aiSettings.defaultChatModelId)
        .firstOrNull;
    final imageOptions = aiSettings.availableModelOptionsForKind(
      AiModelKind.image,
    );

    final chatSlot = _DesktopDefaultModelSlot(
      icon: RevericIcons.chat_bubble_outline,
      label: context.t(LocaleKeys.agentStudioChat),
      tooltip: context.t(LocaleKeys.agentStudioChatDescription),
      selector: ModelSelector.field(
        key: const ValueKey('default_model_selector_chat'),
        availableModels: chatOptions,
        selectedId: aiSettings.defaultChatModelId,
        onChanged: (optionId) =>
            _updateDefaultModel(context, ref, AiModelKind.chat, optionId),
        selectedEffort: reasoningEffortForOption(
          selectedChat,
          aiSettings.defaultChatReasoningEffort,
        ),
        onSelectWithEffort: (option, effort) =>
            _updateChatEffort(context, ref, option, effort),
        unsetLabel: context.t(LocaleKeys.subagentModelNotSelected),
        placeholder: context.t(LocaleKeys.subagentModelNotSelected),
        emptyMessage: context.t(LocaleKeys.subagentNoModelsAvailable),
        dense: true,
      ),
    );

    final imageSlot = _DesktopDefaultModelSlot(
      icon: RevericIcons.image_outlined,
      label: context.t(LocaleKeys.agentStudioImage),
      tooltip: context.t(LocaleKeys.agentStudioImageDescription),
      selector: ModelSelector.field(
        key: const ValueKey('default_model_selector_image'),
        availableModels: imageOptions,
        selectedId: aiSettings.defaultImageModelId,
        onChanged: (optionId) =>
            _updateDefaultModel(context, ref, AiModelKind.image, optionId),
        unsetLabel: context.t(LocaleKeys.subagentModelNotSelected),
        placeholder: context.t(LocaleKeys.subagentModelNotSelected),
        emptyMessage: context.t(LocaleKeys.subagentNoModelsAvailable),
        dense: true,
      ),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.canvas,
        border: Border(
          bottom: BorderSide(
            color: colors.border,
            width: RevericSizes.dividerThickness,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: RevericSpacing.x3l,
          vertical: RevericSpacing.lg,
        ),
        child: Container(
          key: guideKey,
          padding: const EdgeInsets.symmetric(
            horizontal: RevericSpacing.x2l,
            vertical: RevericSpacing.lg,
          ),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(RevericRadius.xl),
            border: Border.all(color: colors.accent.withValues(alpha: 0.28)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  RevericIcon(
                    RevericIcons.tune,
                    size: 15,
                    color: colors.accent,
                  ),
                  const SizedBox(width: RevericSpacing.xs),
                  Text(
                    context.t(LocaleKeys.agentStudioDefaultModels),
                    style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                  ),
                  const SizedBox(width: RevericSpacing.md),
                  Expanded(
                    child: Text(
                      context.t(LocaleKeys.agentStudioDefaultModelsDescription),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: typo.uiSmall.copyWith(color: colors.textMuted),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: RevericSpacing.md),
              LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth < 620) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        chatSlot,
                        const SizedBox(height: RevericSpacing.sm),
                        imageSlot,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: chatSlot),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: RevericSpacing.x2l,
                        ),
                        child: Container(
                          width: RevericSizes.dividerThickness,
                          height: RevericSizes.fieldHeightSm,
                          color: colors.borderSubtle,
                        ),
                      ),
                      Expanded(child: imageSlot),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopDefaultModelSlot extends StatelessWidget {
  const _DesktopDefaultModelSlot({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.selector,
  });

  final String icon;
  final String label;
  final String tooltip;
  final Widget selector;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    return Row(
      children: [
        Tooltip(
          message: tooltip,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(RevericRadius.medium),
                ),
                child: RevericIcon(icon, size: 15, color: colors.accent),
              ),
              const SizedBox(width: RevericSpacing.sm),
              Text(
                label,
                style: typo.uiSemibold.copyWith(color: colors.textPrimary),
              ),
            ],
          ),
        ),
        const SizedBox(width: RevericSpacing.lg),
        Expanded(child: selector),
      ],
    );
  }
}

/// 移动端模型配置页顶部默认模型卡片（默认聊天 + 默认图像）。
class MobileDefaultModelsCard extends ConsumerWidget {
  const MobileDefaultModelsCard({
    super.key,
    required this.aiSettings,
    this.guideKey,
  });

  final AiSettings aiSettings;
  final GlobalKey? guideKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final chatOptions = aiSettings.availableModelOptionsForKind(
      AiModelKind.chat,
    );
    final selectedChat = chatOptions
        .where((option) => option.id == aiSettings.defaultChatModelId)
        .firstOrNull;
    final imageOptions = aiSettings.availableModelOptionsForKind(
      AiModelKind.image,
    );
    final selectedImage = imageOptions
        .where((option) => option.id == aiSettings.defaultImageModelId)
        .firstOrNull;

    Future<void> selectChatModel() async {
      await showAiModelEffortSheet(
        context,
        title: context.t(LocaleKeys.subagentModel),
        subtitle: context.t(LocaleKeys.agentStudioChat),
        models: chatOptions,
        selectedId: aiSettings.defaultChatModelId,
        selectedEffort: reasoningEffortForOption(
          selectedChat,
          aiSettings.defaultChatReasoningEffort,
        ),
        disabledModelIds: const <String>{},
        unsetLabel: context.t(LocaleKeys.subagentModelNotSelected),
        onUnset: () => unawaited(
          _updateDefaultModel(context, ref, AiModelKind.chat, null),
        ),
        onSelectModel: (option) => unawaited(
          _updateDefaultModel(context, ref, AiModelKind.chat, option.id),
        ),
        onSelectEffort: (option, effort) =>
            unawaited(_updateChatEffort(context, ref, option, effort)),
      );
    }

    Future<void> selectImageModel() async {
      final picked = await showMobileModelPicker(
        context,
        ref,
        selectedId: aiSettings.defaultImageModelId,
        modelOptions: imageOptions,
        disabledModelIds: const <String>{},
      );
      if (picked == null || !context.mounted) {
        return;
      }
      await _updateDefaultModel(
        context,
        ref,
        AiModelKind.image,
        picked.isEmpty ? null : picked,
      );
    }

    final unsetLabel = context.t(LocaleKeys.subagentModelNotSelected);

    return Column(
      key: guideKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MobileDetailSectionLabel(
          text: context.t(LocaleKeys.agentStudioDefaultModels),
        ),
        Container(
          clipBehavior: Clip.hardEdge,
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(RevericRadius.x2l),
            border: Border.all(color: colors.accent.withValues(alpha: 0.26)),
          ),
          child: Column(
            children: [
              _MobileDefaultModelRow(
                key: const ValueKey('mobile_default_model_chat'),
                icon: RevericIcons.chat_bubble_outline,
                label: context.t(LocaleKeys.agentStudioChat),
                value: selectedChat?.displayModelName,
                unsetLabel: unsetLabel,
                onTap: selectChatModel,
              ),
              Divider(
                height: 1,
                thickness: 1,
                indent: RevericSpacing.x4l + 30 + RevericSpacing.md,
                color: colors.borderSubtle,
              ),
              _MobileDefaultModelRow(
                key: const ValueKey('mobile_default_model_image'),
                icon: RevericIcons.image_outlined,
                label: context.t(LocaleKeys.agentStudioImage),
                value: selectedImage?.displayModelName,
                unsetLabel: unsetLabel,
                onTap: selectImageModel,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MobileDefaultModelRow extends StatelessWidget {
  const _MobileDefaultModelRow({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.unsetLabel,
    required this.onTap,
  });

  final String icon;
  final String label;
  final String? value;
  final String unsetLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final hasValue = value != null && value!.isNotEmpty;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: RevericSpacing.x2l,
          vertical: RevericSpacing.lg,
        ),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colors.accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(RevericRadius.medium),
              ),
              child: RevericIcon(icon, size: 16, color: colors.accent),
            ),
            const SizedBox(width: RevericSpacing.md),
            Text(
              label,
              style: typo.uiSemibold.copyWith(color: colors.textPrimary),
            ),
            const SizedBox(width: RevericSpacing.md),
            Expanded(
              child: Text(
                hasValue ? value! : unsetLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: (hasValue ? typo.uiSmallSemibold : typo.uiSmall)
                    .copyWith(
                      color: hasValue ? colors.textPrimary : colors.textSubtle,
                    ),
              ),
            ),
            const SizedBox(width: RevericSpacing.xs),
            RevericIcon(
              RevericIcons.chevron_right,
              size: 16,
              color: colors.textSubtle,
            ),
          ],
        ),
      ),
    );
  }
}
