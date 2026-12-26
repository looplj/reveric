// 职责: 在移动端弹层和桌面端对话框中展示单次 Agent 的推理、工具调用与输出。
// 关联文件:
//   lib/shared/agent/agent_run_state.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/widgets/ai/tool_activity_group.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/state-management.md
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/agent/agent_run_state.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import '../../../mobile/widgets/sheet.dart';
import '../../components/reveric_icon_button.dart';
import '../../components/reveric_dialog.dart';
import '../../utils/platform.dart';
import 'markdown_code_block.dart';
import 'tool_activity_group.dart';

class AgentRoundDetailDialog extends ConsumerStatefulWidget {
  final AgentRunState runState;
  final String? title;
  final WorkRef? work;
  final bool asSheet;

  /// 内容自持滚动时复用对话框的滚动条与控制器。
  final Widget Function(ScrollController controller)? scrollContentBuilder;

  const AgentRoundDetailDialog({
    super.key,
    required this.runState,
    this.title,
    this.work,
    this.asSheet = false,
    this.scrollContentBuilder,
  });

  static Future<void> show(
    BuildContext context, {
    required AgentRunState runState,
    String? title,
    WorkRef? work,
    Widget Function(ScrollController controller)? scrollContentBuilder,
  }) {
    return _present(
      context,
      (asSheet) => AgentRoundDetailDialog(
        runState: runState,
        title: title,
        work: work,
        asSheet: asSheet,
        scrollContentBuilder: scrollContentBuilder,
      ),
    );
  }

  /// 打开时即订阅，避免最后一段输出和清空运行态发生在同一帧。
  static Future<void> showActive(
    BuildContext context, {
    required ProviderListenable<AgentRunState?> activeRun,
    required String title,
    WorkRef? work,
    ProviderListenable<Map<String, AgentRunState>>? history,
  }) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final initial = container.read(activeRun);
    if (initial == null) {
      return;
    }
    final displayed = ValueNotifier(initial);
    final live = container.listen(activeRun, (_, next) {
      final current = displayed.value;
      if (current.isComplete) {
        return;
      }
      displayed.value =
          next == null ||
              next.agentId != initial.agentId ||
              next.round != initial.round
          ? current.copyWith(isComplete: true)
          : next;
    });
    // 四种互动模式在清空运行态前写入整理过的最终正文。只接收本次新增的记录。
    final saved = history == null
        ? null
        : container.listen(history, (before, after) {
            if (displayed.value.isComplete || after.isEmpty) {
              return;
            }
            final entry = after.entries.last;
            if (before?.containsKey(entry.key) != true &&
                entry.value.agentId == initial.agentId) {
              displayed.value = entry.value;
            }
          });
    try {
      await _present(
        context,
        (asSheet) => ValueListenableBuilder<AgentRunState>(
          valueListenable: displayed,
          builder: (_, run, _) => AgentRoundDetailDialog(
            runState: run,
            title: title,
            work: work,
            asSheet: asSheet,
          ),
        ),
      );
    } finally {
      live.close();
      saved?.close();
      displayed.dispose();
    }
  }

  static Future<void> _present(
    BuildContext context,
    Widget Function(bool asSheet) build,
  ) {
    if (isMobilePlatform(Theme.of(context).platform)) {
      return showMobileSheet<void>(
        context: context,
        wide: true,
        builder: (_) => build(true),
      );
    }
    return showRevericDialog<void>(
      context: context,
      builder: (_) => build(false),
    );
  }

  @override
  ConsumerState<AgentRoundDetailDialog> createState() =>
      _AgentRoundDetailDialogState();
}

class _AgentRoundDetailDialogState
    extends ConsumerState<AgentRoundDetailDialog> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final title =
        widget.title ??
        '${widget.runState.agentName} · Round ${widget.runState.round}';
    final leading = RevericIcon(
      RevericIcons.checklist_rounded,
      size: 18,
      color: colors.accent,
    );
    // 推理块与工具块按真实时序交错（推理/工具/推理/…），最终输出单独置于末尾。
    final processBlocks = widget.runState.blocks;
    final hasProcess = processBlocks.isNotEmpty;
    final hasOutput = widget.runState.accumulatedText.isNotEmpty;

    final content = Scrollbar(
      controller: _scrollController,
      thumbVisibility: !widget.asSheet,
      child: widget.scrollContentBuilder != null
          ? widget.scrollContentBuilder!(_scrollController)
          : SingleChildScrollView(
              controller: _scrollController,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasProcess)
                    // 与主对话「执行过程」同一套步骤行，推理与工具按时序交错。
                    AiToolStepList(
                      blocks: processBlocks,
                      work: widget.work,
                      isStreamingTail: !widget.runState.isComplete,
                    ),
                  if (hasOutput) ...[
                    if (hasProcess) const SizedBox(height: RevericSpacing.x2l),
                    _sectionHeader(
                      icon: RevericIcons.text_snippet_outlined,
                      label: context.t(
                        widget.runState.isComplete
                            ? LocaleKeys.aiFinalOutputSection
                            : LocaleKeys.aiCurrentOutputSection,
                      ),
                      colors: colors,
                      typo: typo,
                    ),
                    const SizedBox(height: RevericSpacing.sm),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(RevericSpacing.md),
                      decoration: BoxDecoration(
                        color: widget.asSheet
                            ? colors.surfaceContainer
                            : colors.surface,
                        borderRadius: BorderRadius.circular(
                          RevericRadius.large,
                        ),
                      ),
                      child: SelectionArea(
                        child: GptMarkdown(
                          widget.runState.accumulatedText,
                          style: typo.ui.copyWith(
                            color: colors.textPrimary,
                            height: 1.6,
                          ),
                          codeBuilder: buildMarkdownCodeBlock,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
    if (widget.asSheet) {
      return MobileSheetScaffold(
        header: MobileSheetHeader(
          leading: leading,
          title: title,
          closeButton: RevericIconButton(
            icon: RevericIcons.close,
            tooltip: context.t(LocaleKeys.commonClose),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(RevericSpacing.lg),
          child: content,
        ),
      );
    }

    final screenSize = MediaQuery.sizeOf(context);
    final dialogWidth = screenSize.width > 760
        ? 680.0
        : screenSize.width * 0.88;
    // Dialog shrink-wraps content up to this cap; short content => short dialog.
    final maxDialogHeight = (screenSize.height * 0.72).clamp(360.0, 560.0);
    return AlertDialog(
      backgroundColor: colors.surfaceContainerHigh,
      title: Row(
        children: [
          leading,
          const SizedBox(width: RevericSpacing.sm),
          Expanded(
            child: Text(
              title,
              style: typo.uiSemibold.copyWith(color: colors.textPrimary),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: dialogWidth,
          maxHeight: maxDialogHeight,
        ),
        child: SizedBox(width: dialogWidth, child: content),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            context.t(LocaleKeys.commonClose),
            style: typo.uiSemibold.copyWith(color: colors.accent),
          ),
        ),
      ],
    );
  }

  Widget _sectionHeader({
    required String icon,
    required String label,
    required RevericColors colors,
    required RevericTypography typo,
  }) {
    return Row(
      children: [
        RevericIcon(icon, size: 15, color: colors.accent),
        const SizedBox(width: RevericSpacing.xs),
        Text(label, style: typo.uiSemibold.copyWith(color: colors.textPrimary)),
      ],
    );
  }
}
