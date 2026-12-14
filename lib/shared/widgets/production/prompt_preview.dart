// 职责: 在画布提示词工具栏打开只读提示词面板并支持复制全文。
// 关联文件:
//   lib/shared/services/production/prompt_preview.dart
//   lib/shared/widgets/production/panel.dart
//   lib/shared/widgets/production/popover.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_button.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/audio/exception.dart';
import '../../services/storyboard/service.dart';
import '../../theme/theme.dart';
import 'panel.dart';
import 'platform_adapter.dart';
import 'popover.dart';

final _log = AppLogger.forModule('ProductionPrompt');

class ProductionViewPromptButton extends StatelessWidget {
  const ProductionViewPromptButton({super.key, required this.load});

  final Future<String> Function() load;

  Future<({String? text, String? error})> _read() async {
    try {
      return (text: await load(), error: null);
    } catch (error, stack) {
      _log.error('Prompt preview failed', error: error, stackTrace: stack);
      return (text: null, error: _errorKey(error));
    }
  }

  @override
  Widget build(BuildContext context) => ProductionToolChip(
    icon: RevericIcons.visibility,
    label: context.t(LocaleKeys.productionViewPrompt),
    onTap: () {
      final prompt = _read();
      showProductionPanel<void>(
        context: context,
        wide: true,
        builder: (_) => _PromptPanel(prompt),
      );
    },
  );
}

class _PromptPanel extends HookWidget {
  const _PromptPanel(this.prompt);
  final Future<({String? text, String? error})> prompt;

  @override
  Widget build(BuildContext context) {
    final result = useFuture(prompt);
    final feedback = useState(LocaleKeys.commonCopy);
    final text = result.data?.text;
    final error = result.data?.error;
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final touch = ProductionPlatformAdapter.maybeOf(context)?.touch == true;

    Future<void> copy() async {
      try {
        await Clipboard.setData(ClipboardData(text: text!));
        if (context.mounted) {
          feedback.value = LocaleKeys.commonCopied;
        }
      } catch (error, stack) {
        _log.error('Copy failed', error: error, stackTrace: stack);
        if (context.mounted) {
          feedback.value = LocaleKeys.commonCopyFailed;
        }
      }
    }

    return ProductionPanel(
      width: RevericSizes.productionVideoComposerWidth,
      title: Text(context.t(LocaleKeys.productionViewPrompt)),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: touch
              ? double.infinity
              : RevericSizes.productionResultsMaxHeight,
        ),
        child: SingleChildScrollView(
          padding: touch
              ? const EdgeInsets.all(RevericSpacing.md)
              : EdgeInsets.zero,
          child: text != null && text.isNotEmpty
              ? SelectableText(
                  text,
                  style: typo.bodySmall.copyWith(color: colors.textPrimary),
                )
              : Text(
                  context.t(
                    error ??
                        (text == null
                            ? LocaleKeys.productionGenerateChecking
                            : LocaleKeys.productionNoPrompt),
                  ),
                  style: typo.ui.copyWith(
                    color: error != null ? colors.error : colors.textMuted,
                  ),
                ),
        ),
      ),
      actions: [
        RevericButton.text(
          label: context.t(LocaleKeys.commonClose),
          onPressed: () => Navigator.of(context).pop(),
        ),
        if (text != null && text.isNotEmpty)
          RevericButton.primary(
            label: context.t(feedback.value),
            icon: RevericIcons.copy,
            onPressed: copy,
          ),
      ],
    );
  }
}

String _errorKey(Object error) => switch (error) {
  StoryboardException(field: 'model') =>
    LocaleKeys.productionGenerateModelRequired,
  StoryboardException(field: 'voice_mode') => LocaleKeys.productionVoiceMode,
  StoryboardException(field: 'image_required') =>
    LocaleKeys.productionViewImageRequired,
  StoryboardException(code: 'style_missing') =>
    LocaleKeys.productionStyleMissing,
  StoryboardException(code: 'invalid_reference' || 'source_missing') ||
  AudioException(
    code: 'invalid_reference',
  ) => LocaleKeys.productionGenerateReferenceMissing,
  FormatException() => LocaleKeys.productionDraftSavePrompt,
  _ => LocaleKeys.productionFailed,
};
