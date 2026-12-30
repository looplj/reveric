// 职责: 首页一句话创作输入框、按模式上传附件区、未配置模型提示条与灵感建议胶囊。
// 关联文件:
//   lib/shared/hooks/use_ai_mode_model_selection.dart
//   lib/shared/services/home_quick_create.dart
//   lib/shared/services/home_attachment_picker.dart
//   lib/shared/services/novel_import.dart
//   lib/shared/widgets/home/home_activity.dart
//   lib/shared/components/reveric_button.dart
//   lib/shared/components/reveric_send_button.dart
//   lib/shared/components/reveric_surfaces.dart
//   lib/shared/models/ai_provider.dart
//   lib/shared/providers/settings_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/text-input-ime.md
//   .agents/rules/file-access.md
//   .agents/rules/icons.md
//   .agents/rules/i18n.md

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_button.dart';
import '../../components/reveric_send_button.dart';
import '../../components/reveric_surfaces.dart';
import '../../hooks/use_ai_mode_model_selection.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/ai_provider.dart';
import '../../providers/settings_providers.dart';
import '../../services/home_attachment_picker.dart';
import '../../services/home_quick_create.dart';
import '../../services/novel_import.dart' show novelDistillationKickoffPrompt;
import '../../theme/theme.dart';
import '../../utils/text_input_composing.dart';
import 'home_activity.dart';

typedef HomeStartSubmitCallback =
    Future<bool> Function(
      HomeCreationMode mode,
      String idea,
      List<HomeStartAttachment> attachments, {
      AiModelOption? model,
      String? reasoningEffort,
    });

typedef HomeModelSelectorBuilder =
    Widget Function(AiModeModelSelection models, double maxWidth);

typedef HomeAttachmentPickerCallback =
    Future<HomeAttachmentPickResult> Function({
      required HomeCreationMode mode,
      required List<HomeStartAttachment> existing,
      required String pickerLabel,
    });

/// 首页创作输入框、上传入口与灵感建议区，桌面端与移动端共用。
class HomeStartComposer extends HookConsumerWidget {
  const HomeStartComposer({
    super.key,
    required this.mode,
    required this.onSubmit,
    required this.onOpenModelSettings,
    this.modelSelectorBuilder,
    this.desktop = true,
    this.pickAttachments,
  });

  final HomeCreationMode mode;
  final HomeStartSubmitCallback onSubmit;
  final VoidCallback onOpenModelSettings;
  final HomeModelSelectorBuilder? modelSelectorBuilder;
  final bool desktop;
  final HomeAttachmentPickerCallback? pickAttachments;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final controller = useTextEditingController();
    final isSubmitting = useState(false);
    final isPicking = useState(false);
    final isFocused = useState(false);
    final attachments = useState<List<HomeStartAttachment>>(const []);
    final attachmentsRef = useRef<List<HomeStartAttachment>>(const []);
    attachmentsRef.value = attachments.value;
    final models = useAiModeModelSelection(ref);

    final missingModelKinds = [
      for (final kind in mode.requiredModelKinds)
        if (ref.watch(
          availableAiModelOptionsByKindProvider(
            kind,
          ).select((options) => options.isEmpty),
        ))
          kind,
    ];

    // 切换模式时自动过滤掉新模式不支持的附件，并清理对应临时副本。
    useEffect(() {
      final current = attachments.value;
      if (current.isEmpty) {
        return null;
      }
      final allowed = mode.allowedUploadKinds;
      final kept = <HomeStartAttachment>[];
      final dropped = <HomeStartAttachment>[];
      for (final item in current) {
        if (allowed.contains(item.kind)) {
          kept.add(item);
        } else {
          dropped.add(item);
        }
      }
      if (dropped.isNotEmpty) {
        attachments.value = kept;
        unawaited(disposeHomeAttachments(dropped));
      }
      return null;
    }, [mode]);

    // 离开首页时清理尚未提交的 Android 选择器缓存副本。
    useEffect(() {
      return () {
        final remaining = attachmentsRef.value;
        if (remaining.isNotEmpty) {
          unawaited(disposeHomeAttachments(remaining));
        }
      };
    }, const []);

    final uploadLabel = switch (mode) {
      HomeCreationMode.novel ||
      HomeCreationMode.short_drama => context.t(LocaleKeys.homeUploadText),
      HomeCreationMode.image => context.t(LocaleKeys.homeUploadImage),
      HomeCreationMode.video => context.t(LocaleKeys.homeUploadMedia),
    };
    final uploadTooltip = switch (mode) {
      HomeCreationMode.novel || HomeCreationMode.short_drama => context.t(
        LocaleKeys.homeUploadTooltipText,
      ),
      HomeCreationMode.image => context.t(LocaleKeys.homeUploadTooltipImage),
      HomeCreationMode.video => context.t(LocaleKeys.homeUploadTooltipVideo),
    };

    Future<void> handlePickAttachments() async {
      if (isSubmitting.value || isPicking.value) {
        return;
      }
      isPicking.value = true;
      final messenger = ScaffoldMessenger.maybeOf(context);
      try {
        final picker = pickAttachments ?? pickHomeAttachments;
        final result = await picker(
          mode: mode,
          existing: attachments.value,
          pickerLabel: uploadLabel,
        );
        if (!context.mounted) {
          unawaited(disposeHomeAttachments(result.accepted));
          return;
        }
        if (result.accepted.isNotEmpty) {
          attachments.value = [...attachments.value, ...result.accepted];
        }
        final warningKey = result.warningMessageKey;
        if (warningKey != null) {
          messenger?.showSnackBar(
            SnackBar(content: Text(context.t(warningKey))),
          );
        }
      } finally {
        if (context.mounted) {
          isPicking.value = false;
        }
      }
    }

    void removeAttachment(HomeStartAttachment target) {
      if (isSubmitting.value) {
        return;
      }
      attachments.value = [
        for (final item in attachments.value)
          if (!identical(item, target)) item,
      ];
      unawaited(disposeHomeAttachments([target]));
    }

    Future<void> handleSubmit() async {
      final idea = controller.text.trim();
      final pendingFiles = List<HomeStartAttachment>.of(attachments.value);
      if ((idea.isEmpty && pendingFiles.isEmpty) || isSubmitting.value) {
        return;
      }
      queueHomeStartSubmit(context, mode);
      isSubmitting.value = true;
      try {
        final selectedModel = models.runnable();
        final selectedEffort = reasoningEffortForOption(
          selectedModel,
          models.selectedEffort,
        );
        final succeeded = await onSubmit(
          mode,
          idea,
          pendingFiles,
          model: selectedModel,
          reasoningEffort: selectedEffort,
        );
        if (succeeded && context.mounted) {
          controller.clear();
          attachments.value = const [];
          unawaited(disposeHomeAttachments(pendingFiles));
        }
      } finally {
        if (context.mounted) {
          isSubmitting.value = false;
        }
      }
    }

    final handleSubmitRef = useRef(handleSubmit);
    handleSubmitRef.value = handleSubmit;

    final focusNode = useFocusNode(
      onKeyEvent: desktop
          ? (_, event) {
              if (event is! KeyDownEvent) {
                return KeyEventResult.ignored;
              }
              if (event.logicalKey != LogicalKeyboardKey.enter &&
                  event.logicalKey != LogicalKeyboardKey.numpadEnter) {
                return KeyEventResult.ignored;
              }
              if (HardwareKeyboard.instance.isShiftPressed ||
                  isTextInputComposing(controller)) {
                return KeyEventResult.ignored;
              }
              handleSubmitRef.value();
              return KeyEventResult.handled;
            }
          : null,
    );

    useEffect(() {
      void onFocusChanged() {
        isFocused.value = focusNode.hasFocus;
      }

      focusNode.addListener(onFocusChanged);
      return () => focusNode.removeListener(onFocusChanged);
    }, [focusNode]);

    void applyStarter(String idea) {
      controller.value = TextEditingValue(
        text: idea,
        selection: TextSelection.collapsed(offset: idea.length),
      );
      focusNode.requestFocus();
    }

    final placeholder = switch (mode) {
      HomeCreationMode.novel => context.t(LocaleKeys.homeStartPlaceholderNovel),
      HomeCreationMode.short_drama => context.t(
        LocaleKeys.homeStartPlaceholderShortDrama,
      ),
      HomeCreationMode.image => context.t(LocaleKeys.homeStartPlaceholderImage),
      HomeCreationMode.video => context.t(LocaleKeys.homeStartPlaceholderVideo),
    };
    final starters = _startersForMode(context, mode);

    final inputField = TextField(
      key: const ValueKey('home_start_input'),
      controller: controller,
      focusNode: focusNode,
      enabled: !isSubmitting.value,
      minLines: 3,
      maxLines: desktop ? 7 : 5,
      textInputAction: TextInputAction.newline,
      cursorColor: colors.accent,
      style: typo.body.copyWith(color: colors.textPrimary),
      decoration: InputDecoration(
        hintText: placeholder,
        hintStyle: typo.body.copyWith(
          color: desktop ? colors.textSubtle : colors.textMuted,
        ),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
        contentPadding: desktop ? EdgeInsets.zero : null,
        isDense: true,
      ),
    );

    final attachmentWrap = Wrap(
      spacing: RevericSpacing.sm,
      runSpacing: RevericSpacing.sm,
      children: [
        for (final item in attachments.value)
          _AttachmentChip(
            attachment: item,
            enabled: !isSubmitting.value,
            onRemove: () => removeAttachment(item),
          ),
      ],
    );

    final unconfiguredBar = missingModelKinds.isNotEmpty
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Divider(
                height: RevericSizes.dividerThickness,
                thickness: RevericSizes.dividerThickness,
                color: colors.borderSubtle,
              ),
              _UnconfiguredModelBar(
                missingKinds: missingModelKinds,
                onOpenModelSettings: onOpenModelSettings,
                desktop: desktop,
              ),
            ],
          )
        : null;

    final composerCard = desktop
        ? RevericElevatedCard(
            fallback: colors.surface,
            borderRadius: BorderRadius.circular(RevericRadius.x2l),
            borderColor: isFocused.value
                ? colors.accent.withValues(alpha: 0.45)
                : colors.border,
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    RevericSpacing.x3l,
                    RevericSpacing.x2l,
                    RevericSpacing.x3l,
                    RevericSpacing.md,
                  ),
                  child: inputField,
                ),
                if (attachments.value.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      RevericSpacing.x3l,
                      0,
                      RevericSpacing.x3l,
                      RevericSpacing.sm,
                    ),
                    child: attachmentWrap,
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    RevericSpacing.xl,
                    RevericSpacing.xs,
                    RevericSpacing.xl,
                    RevericSpacing.xl,
                  ),
                  child: Row(
                    children: [
                      Tooltip(
                        message: uploadTooltip,
                        child: RevericButton.text(
                          key: const ValueKey('home_start_upload'),
                          size: RevericButtonSize.compact,
                          icon: RevericIcons.attachment,
                          label: uploadLabel,
                          loading: isPicking.value,
                          onPressed: isSubmitting.value
                              ? null
                              : handlePickAttachments,
                        ),
                      ),
                      const SizedBox(width: RevericSpacing.sm),
                      if (modelSelectorBuilder != null &&
                          models.availableModels.isNotEmpty)
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, constraints) => Align(
                              alignment: Alignment.centerRight,
                              child: modelSelectorBuilder!(
                                models,
                                constraints.maxWidth,
                              ),
                            ),
                          ),
                        )
                      else
                        const Spacer(),
                      const SizedBox(width: RevericSpacing.sm),
                      _HomeStartSendButton(
                        controller: controller,
                        hasAttachments: attachments.value.isNotEmpty,
                        isSubmitting: isSubmitting.value,
                        size: 36,
                        tooltip: context.t(LocaleKeys.homeStartSendTooltip),
                        onSubmit: handleSubmit,
                      ),
                    ],
                  ),
                ),
                ?unconfiguredBar,
              ],
            ),
          )
        // 移动端对齐 MobileChatComposer：浅灰圆角容器 + 左上角模型药丸 + 中部输入 + 底部左右 40x40 圆角方形按钮。
        : Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: colors.surfaceContainer,
              borderRadius: BorderRadius.circular(RevericRadius.x2l),
              border: Border.all(
                color: isFocused.value
                    ? colors.accent.withValues(alpha: 0.45)
                    : colors.borderSubtle,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: RevericSpacing.md,
                    vertical: RevericSpacing.sm,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (modelSelectorBuilder != null &&
                          models.availableModels.isNotEmpty) ...[
                        LayoutBuilder(
                          builder: (context, constraints) =>
                              modelSelectorBuilder!(
                                models,
                                constraints.maxWidth,
                              ),
                        ),
                        const SizedBox(height: RevericSpacing.xs),
                      ],
                      inputField,
                      if (attachments.value.isNotEmpty) ...[
                        const SizedBox(height: RevericSpacing.xs),
                        attachmentWrap,
                      ],
                      const SizedBox(height: RevericSpacing.xs),
                      Row(
                        children: [
                          _MobileComposerButton(
                            buttonKey: const ValueKey('home_start_upload'),
                            icon: RevericIcons.attachment,
                            background: colors.surface,
                            foreground: colors.textSecondary,
                            border: colors.borderSubtle,
                            loading: isPicking.value,
                            enabled: !isSubmitting.value && !isPicking.value,
                            tooltip: uploadTooltip,
                            onTap: handlePickAttachments,
                          ),
                          const Spacer(),
                          _HomeStartSendButton(
                            controller: controller,
                            hasAttachments: attachments.value.isNotEmpty,
                            isSubmitting: isSubmitting.value,
                            size: 40,
                            tooltip: context.t(LocaleKeys.homeStartSendTooltip),
                            onSubmit: handleSubmit,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                ?unconfiguredBar,
              ],
            ),
          );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        composerCard,
        const SizedBox(height: RevericSpacing.xl),
        Wrap(
          alignment: desktop ? WrapAlignment.center : WrapAlignment.start,
          spacing: RevericSpacing.sm,
          runSpacing: RevericSpacing.sm,
          children: [
            for (final starter in starters)
              _StarterChip(
                label: starter.label,
                onTap: isSubmitting.value
                    ? null
                    : () => applyStarter(starter.idea),
              ),
          ],
        ),
      ],
    );
  }

  List<({String label, String idea})> _startersForMode(
    BuildContext context,
    HomeCreationMode mode,
  ) {
    return switch (mode) {
      HomeCreationMode.novel => [
        (
          label: context.t(LocaleKeys.homeStarterNovel1Label),
          idea: context.t(LocaleKeys.homeStarterNovel1Idea),
        ),
        (
          label: context.t(LocaleKeys.homeStarterNovel2Label),
          idea: context.t(LocaleKeys.homeStarterNovel2Idea),
        ),
        (
          label: context.t(LocaleKeys.homeStarterNovel3Label),
          idea: context.t(LocaleKeys.homeStarterNovel3Idea),
        ),
        (
          label: context.t(LocaleKeys.libraryDistill),
          idea: novelDistillationKickoffPrompt.trim(),
        ),
      ],
      HomeCreationMode.short_drama => [
        (
          label: context.t(LocaleKeys.homeStarterShortDrama1Label),
          idea: context.t(LocaleKeys.homeStarterShortDrama1Idea),
        ),
        (
          label: context.t(LocaleKeys.homeStarterShortDrama2Label),
          idea: context.t(LocaleKeys.homeStarterShortDrama2Idea),
        ),
        (
          label: context.t(LocaleKeys.homeStarterShortDrama3Label),
          idea: context.t(LocaleKeys.homeStarterShortDrama3Idea),
        ),
        (
          label: context.t(LocaleKeys.homeStarterShortDrama4Label),
          idea: context.t(LocaleKeys.homeStarterShortDrama4Idea),
        ),
      ],
      HomeCreationMode.image => [
        (
          label: context.t(LocaleKeys.homeStarterImage1Label),
          idea: context.t(LocaleKeys.homeStarterImage1Idea),
        ),
        (
          label: context.t(LocaleKeys.homeStarterImage2Label),
          idea: context.t(LocaleKeys.homeStarterImage2Idea),
        ),
        (
          label: context.t(LocaleKeys.homeStarterImage3Label),
          idea: context.t(LocaleKeys.homeStarterImage3Idea),
        ),
        (
          label: context.t(LocaleKeys.homeStarterImage4Label),
          idea: context.t(LocaleKeys.homeStarterImage4Idea),
        ),
      ],
      HomeCreationMode.video => [
        (
          label: context.t(LocaleKeys.homeStarterVideo1Label),
          idea: context.t(LocaleKeys.homeStarterVideo1Idea),
        ),
        (
          label: context.t(LocaleKeys.homeStarterVideo2Label),
          idea: context.t(LocaleKeys.homeStarterVideo2Idea),
        ),
        (
          label: context.t(LocaleKeys.homeStarterVideo3Label),
          idea: context.t(LocaleKeys.homeStarterVideo3Idea),
        ),
        (
          label: context.t(LocaleKeys.homeStarterVideo4Label),
          idea: context.t(LocaleKeys.homeStarterVideo4Idea),
        ),
      ],
    };
  }
}

class _HomeStartSendButton extends StatefulWidget {
  const _HomeStartSendButton({
    required this.controller,
    required this.hasAttachments,
    required this.isSubmitting,
    required this.size,
    required this.tooltip,
    required this.onSubmit,
  });

  final TextEditingController controller;
  final bool hasAttachments;
  final bool isSubmitting;
  final double size;
  final String tooltip;
  final VoidCallback onSubmit;

  @override
  State<_HomeStartSendButton> createState() => _HomeStartSendButtonState();
}

class _HomeStartSendButtonState extends State<_HomeStartSendButton> {
  late bool _hasText = widget.controller.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(_HomeStartSendButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _hasText = widget.controller.text.trim().isNotEmpty;
    }
  }

  void _onControllerChanged() {
    if (isTextInputComposing(widget.controller)) {
      return;
    }
    final nextHasText = widget.controller.text.trim().isNotEmpty;
    if (nextHasText != _hasText) {
      setState(() {
        _hasText = nextHasText;
      });
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canSubmit =
        (_hasText || widget.hasAttachments) && !widget.isSubmitting;
    return RevericSendButton(
      key: const ValueKey('home_start_submit'),
      size: widget.size,
      loading: widget.isSubmitting,
      tooltip: widget.tooltip,
      onPressed: canSubmit ? widget.onSubmit : null,
    );
  }
}

class _AttachmentChip extends StatelessWidget {
  const _AttachmentChip({
    required this.attachment,
    required this.enabled,
    required this.onRemove,
  });

  final HomeStartAttachment attachment;
  final bool enabled;
  final VoidCallback onRemove;

  String get _icon => switch (attachment.kind) {
    HomeUploadKind.text => RevericIcons.description_outlined,
    HomeUploadKind.image => RevericIcons.image_outlined,
    HomeUploadKind.video => RevericIcons.video_camera,
  };

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    return Container(
      constraints: const BoxConstraints(maxWidth: 220),
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.md,
        RevericSpacing.xs,
        RevericSpacing.xs,
        RevericSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RevericIcon(_icon, size: 14, color: colors.textMuted),
          const SizedBox(width: RevericSpacing.xs),
          Flexible(
            child: Text(
              attachment.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typo.uiSmall.copyWith(color: colors.textSecondary),
            ),
          ),
          const SizedBox(width: RevericSpacing.xxs),
          Tooltip(
            message: context.t(LocaleKeys.commonRemove),
            child: InkWell(
              key: ValueKey('home_attachment_remove_${attachment.name}'),
              onTap: enabled ? onRemove : null,
              borderRadius: BorderRadius.circular(RevericRadius.capsule),
              child: Padding(
                padding: const EdgeInsets.all(RevericSpacing.xxs),
                child: RevericIcon(
                  RevericIcons.close,
                  size: 13,
                  color: colors.textMuted,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MobileComposerButton extends StatelessWidget {
  const _MobileComposerButton({
    required this.buttonKey,
    required this.icon,
    required this.background,
    required this.foreground,
    required this.tooltip,
    required this.onTap,
    this.border,
    this.enabled = true,
    this.loading = false,
  });

  final Key buttonKey;
  final String icon;
  final Color background;
  final Color foreground;
  final Color? border;
  final String tooltip;
  final VoidCallback onTap;
  final bool enabled;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final active = enabled || loading;
    final fg = active ? foreground : colors.textSubtle;

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: tooltip,
        child: GestureDetector(
          key: buttonKey,
          onTap: enabled ? onTap : null,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: active ? background : colors.surfaceContainer,
              borderRadius: BorderRadius.circular(RevericRadius.full),
              border: active
                  ? (border == null ? null : Border.all(color: border!))
                  : Border.all(color: colors.borderSubtle),
            ),
            alignment: Alignment.center,
            child: loading
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                  )
                : RevericIcon(icon, size: 20, color: fg),
          ),
        ),
      ),
    );
  }
}

class _UnconfiguredModelBar extends StatelessWidget {
  const _UnconfiguredModelBar({
    required this.missingKinds,
    required this.onOpenModelSettings,
    required this.desktop,
  });

  final List<AiModelKind> missingKinds;
  final VoidCallback onOpenModelSettings;
  final bool desktop;

  String _kindLabel(BuildContext context, AiModelKind kind) {
    return switch (kind) {
      AiModelKind.chat => context.t(LocaleKeys.homeModelKindChat),
      AiModelKind.image => context.t(LocaleKeys.homeModelKindImage),
      AiModelKind.video => context.t(LocaleKeys.homeModelKindVideo),
      AiModelKind.audio => context.t(LocaleKeys.providerAudioModelsLabel),
      AiModelKind.music => context.t(LocaleKeys.providerMusicModelsLabel),
      AiModelKind.asr => context.t(LocaleKeys.providerKindAsr),
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final separator = context.t(LocaleKeys.homeModelKindSeparator);
    final missingLabels = missingKinds
        .map((kind) => _kindLabel(context, kind))
        .join(separator);
    final message = context.t(
      LocaleKeys.homeNoModelConfigured,
      namedArgs: {'models': missingLabels},
    );

    return Container(
      width: double.infinity,
      color: colors.surfaceContainer.withValues(alpha: 0.65),
      padding: EdgeInsets.symmetric(
        horizontal: desktop ? RevericSpacing.x3l : RevericSpacing.x2l,
        vertical: RevericSpacing.md,
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: RevericSpacing.sm,
        runSpacing: RevericSpacing.xs,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: colors.warningText,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: RevericSpacing.sm),
              Flexible(
                child: Text(
                  message,
                  key: const ValueKey('home_missing_model_hint'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiSmall.copyWith(color: colors.textMuted),
                ),
              ),
            ],
          ),
          Material(
            color: Colors.transparent,
            child: InkWell(
              key: const ValueKey('home_go_model_config'),
              onTap: onOpenModelSettings,
              borderRadius: BorderRadius.circular(RevericRadius.small),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: RevericSpacing.xs,
                  vertical: RevericSpacing.xxs,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        context.t(LocaleKeys.homeGoModelConfig),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: typo.uiSmallSemibold.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: RevericSpacing.xxs),
                    RevericIcon(
                      RevericIcons.arrow_forward,
                      size: 14,
                      color: colors.textPrimary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StarterChip extends StatelessWidget {
  const _StarterChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    return RevericElevatedInkWell(
      fallback: colors.surface,
      onTap: onTap,
      borderRadius: BorderRadius.circular(RevericRadius.capsule),
      borderColor: colors.borderSubtle,
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.xl,
        vertical: RevericSpacing.sm,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RevericIcon(
            RevericIcons.auto_awesome,
            size: 14,
            color: colors.textMuted,
          ),
          const SizedBox(width: RevericSpacing.xs),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typo.uiSmall.copyWith(color: colors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}
