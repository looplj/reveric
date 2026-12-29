// 职责: 桌面聊天输入框，在空草稿上展示当前追问和可点击的 Tab 键提示。
// 关联文件:
//   lib/desktop/widgets/ai/chat/composer.dart
//   lib/shared/widgets/ai/chat/attachment_input.dart
//   lib/shared/widgets/ai/chat/prompt_prediction.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
// 遵循的 Rules:
//   .agents/rules/text-input-ime.md
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../shared/localization/app_localization.dart';
import '../../../../shared/localization/locale_keys.dart';
import '../../../../shared/theme/theme.dart';
import '../../../../shared/widgets/ai/chat/attachment_input.dart';
import '../../../../shared/widgets/ai/chat/prompt_prediction.dart';

class ComposerTextField extends StatelessWidget {
  const ComposerTextField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.enabled,
    required this.hint,
    required this.prediction,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final String hint;
  final ComposerPrediction? prediction;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final offered = enabled ? prediction : null;
    const padding = EdgeInsets.symmetric(
      horizontal: RevericSpacing.xl,
      vertical: RevericSpacing.lg,
    );

    return ChatAttachmentInput(
      controller: controller,
      focusNode: focusNode,
      enabled: enabled,
      child: Stack(
        children: [
          TextField(
            contextMenuBuilder: chatAttachmentContextMenu,
            focusNode: focusNode,
            controller: controller,
            enabled: enabled,
            minLines: 1,
            maxLines: 6,
            textInputAction: TextInputAction.newline,
            style: typo.ui.copyWith(color: colors.textPrimary),
            decoration: InputDecoration(
              filled: false,
              border: InputBorder.none,
              hintText: prediction == null ? hint : null,
              hintStyle: typo.ui.copyWith(color: colors.textSubtle),
              contentPadding: padding,
            ),
          ),
          if (offered != null)
            Positioned.fill(
              left: padding.left,
              right: padding.right,
              child: ComposerPredictionOverlay(
                controller: controller,
                child: Row(
                  children: [
                    Flexible(
                      child: IgnorePointer(
                        child: Text(
                          offered.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: typo.ui.copyWith(color: colors.textMuted),
                        ),
                      ),
                    ),
                    const SizedBox(width: RevericSpacing.sm),
                    _tabKey(context, offered),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _tabKey(BuildContext context, ComposerPrediction offered) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return TextFieldTapRegion(
      child: Tooltip(
        message: context.t(LocaleKeys.aiPredictionTab),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Semantics(
            button: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (offered.accept(controller)) {
                  focusNode.requestFocus();
                }
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: RevericSpacing.xs,
                  vertical: RevericSpacing.xxs / 2,
                ),
                decoration: BoxDecoration(
                  border: Border.all(color: colors.borderInput),
                  borderRadius: BorderRadius.circular(RevericRadius.small),
                ),
                child: Text(
                  '⇥ ${LogicalKeyboardKey.tab.keyLabel}',
                  style: typo.uiSmall.copyWith(color: colors.textMuted),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
