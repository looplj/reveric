// 职责: 移动端大纲编辑页 — 标题/状态/正文 markdown 编辑（防抖自动保存）、节奏点列表（增/改/左滑删/拖拽排序）。
// 关联文件:
//   lib/mobile/widgets/outlines_panel.dart
//   lib/mobile/pages/outline_beat_editor_page.dart
//   lib/mobile/widgets/segmented_tab_switcher.dart
//   lib/shared/components/reveric_select.dart
//   lib/shared/components/reveric_slidable_delete.dart
//   lib/shared/widgets/md/reveric_markdown_editor.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/models/outline.dart
//   lib/shared/theme/theme.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/workspace.json
//   assets/translations/zh-CN/workspace.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/mobile.json
//   assets/translations/zh-CN/mobile.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
//   .agents/rules/i18n.md
//   .agents/rules/error-handling.md
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../shared/components/reveric_select.dart';
import '../../shared/components/reveric_slidable_delete.dart';
import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';
import '../../shared/models/outline.dart';
import '../../shared/models/outline_edit.dart';
import '../../shared/logger/app_logger.dart';
import '../../shared/models/work_ref.dart';
import '../../shared/services/outline_commands.dart';
import '../../shared/utils/text_input_composing.dart';
import '../../shared/providers/novel_providers.dart';
import '../../shared/theme/theme.dart';
import '../../shared/widgets/md/reveric_markdown_editor.dart';
import '../widgets/detail_scaffold.dart';
import '../widgets/editor_app_bar.dart';
import '../widgets/segmented_tab_switcher.dart';
import 'outline_beat_editor_page.dart';

final _log = AppLogger.forModule('MobileOutlineEditor');

/// 详情按作品和大纲 ID 订阅，离开列表后仍能独立接收更新。
class MobileOutlineEditorPage extends ConsumerWidget {
  const MobileOutlineEditorPage({
    super.key,
    required this.work,
    required this.outlineId,
  });

  final WorkRef work;
  final String outlineId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = (work: work, documentId: outlineId);
    final async = ref.watch(outlineProvider(target));
    final draft = async.value;
    if (draft == null) {
      return MobileDetailPlaceholder(loading: async.isLoading);
    }
    return _OutlineEditorBody(key: ValueKey(target), work: work, draft: draft);
  }
}

class _OutlineEditorBody extends HookConsumerWidget {
  const _OutlineEditorBody({
    super.key,
    required this.work,
    required this.draft,
  });

  final WorkRef work;
  final OutlineDraft draft;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final readOnly = work.source != localSource;
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    final titleController = useTextEditingController(text: draft.title);
    final contentController = useTextEditingController(text: draft.content);
    final contentFocusNode = useFocusNode();
    final scrollController = useScrollController();
    final editorSectionKey = useMemoized(GlobalKey.new);
    // 共享 undo/redo 控制器：标题与正文 markdown 同页，按钮作用于当前焦点字段。
    final undoController = useMemoized(UndoHistoryController.new);
    useEffect(() => undoController.dispose, const []);
    final status = useState<String>(draft.status);
    final startChapterNum = useRef(math.max(1, draft.startChapterNum));
    final startChapterController = useTextEditingController(
      text: '${startChapterNum.value}',
    );
    // 本地节拍列表保留未提交的编辑和排序。
    final beats = useState<List<OutlineBeatDraft>>(draft.beats.toList());

    final dirty = useRef(false);
    final autoSaveTimer = useRef<Timer?>(null);
    final saveState = useState<(bool, DateTime?)>((false, draft.updatedAt));

    final container = ProviderScope.containerOf(context, listen: false);
    final session = useRef(OutlineEditSession(work, draft));
    final syncing = useRef(false);

    final saveChain = useRef(Future<void>.value());
    final revision = useRef(0);
    final pendingDraft = useRef(draft);

    void syncDraft(OutlineDraft next) {
      if (dirty.value ||
          isTextInputComposing(titleController) ||
          isTextInputComposing(contentController)) {
        return;
      }
      syncing.value = true;
      try {
        if (titleController.text != next.title) {
          titleController.text = next.title;
        }
        if (contentController.text != next.content) {
          contentController.text = next.content;
        }
        status.value = next.status;
        startChapterNum.value = math.max(1, next.startChapterNum);
        final number = '${startChapterNum.value}';
        if (startChapterController.text != number &&
            !isTextInputComposing(startChapterController)) {
          startChapterController.text = number;
        }
        beats.value = next.beats;
        pendingDraft.value = next;
        session.value = OutlineEditSession(work, next);
      } finally {
        syncing.value = false;
      }
    }

    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          syncDraft(draft);
        }
      });
      return null;
    }, [draft, work]);

    Future<void> persist({bool notify = true}) {
      autoSaveTimer.value?.cancel();
      if (readOnly || !dirty.value) {
        return saveChain.value;
      }
      final snapshot = pendingDraft.value;
      final editing = session.value;
      final commands = container.read(outlineCommandsProvider(work).future);
      final savingRevision = revision.value;
      if (notify && context.mounted) {
        saveState.value = (true, saveState.value.$2);
      }
      final next = saveChain.value.then((_) async {
        try {
          final stored = await editing.save(await commands, snapshot);
          if (revision.value == savingRevision) {
            dirty.value = false;
            if (notify && context.mounted) {
              syncDraft(stored);
            }
          }
          if (notify && context.mounted) {
            saveState.value = (false, DateTime.now());
          }
        } catch (error, stackTrace) {
          _log.error(
            'Outline save failed id=${snapshot.documentId}',
            error: error,
            stackTrace: stackTrace,
          );
          if (notify && context.mounted) {
            saveState.value = (false, saveState.value.$2);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(context.t(LocaleKeys.commonSaveFailed))),
            );
          }
        }
      });
      saveChain.value = next;
      return next;
    }

    void scheduleSave() {
      if (readOnly ||
          syncing.value ||
          isTextInputComposing(titleController) ||
          isTextInputComposing(contentController)) {
        return;
      }
      dirty.value = true;
      revision.value++;
      pendingDraft.value = draft.copyWith(
        title: titleController.text.trim(),
        content: contentController.text,
        status: status.value,
        startChapterNum: startChapterNum.value,
        beats: List.unmodifiable(beats.value),
      );
      autoSaveTimer.value?.cancel();
      autoSaveTimer.value = Timer(const Duration(milliseconds: 800), persist);
    }

    void scheduleTextSave() {
      if (titleController.text.trim() != pendingDraft.value.title ||
          contentController.text != pendingDraft.value.content) {
        scheduleSave();
      }
    }

    useOnListenableChange(titleController, scheduleTextSave);
    useOnListenableChange(contentController, scheduleTextSave);

    // 键盘弹出时把编辑区滚入可视区域，避免上半表单项占满压缩后的视口。
    useEffect(() {
      void scrollEditorIntoView() {
        if (!contentFocusNode.hasFocus) {
          return;
        }
        final target = editorSectionKey.currentContext;
        if (target == null) {
          return;
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!target.mounted) {
            return;
          }
          Scrollable.ensureVisible(
            target,
            alignment: 0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          );
        });
      }

      contentFocusNode.addListener(scrollEditorIntoView);
      return () {
        contentFocusNode.removeListener(scrollEditorIntoView);
      };
    }, const []);

    // Freeze drafts on input, so disposal never reads disposed controllers.
    final flushSave = useRef<Future<void> Function()>(
      () => persist(notify: false),
    );
    flushSave.value = () => persist(notify: false);
    useEffect(
      () => () {
        autoSaveTimer.value?.cancel();
        unawaited(flushSave.value());
      },
      const [],
    );

    Future<void> openBeatEditor([OutlineBeatDraft? existing]) async {
      final result = await Navigator.of(context).push<OutlineBeatDraft>(
        MaterialPageRoute<OutlineBeatDraft>(
          builder: (_) =>
              MobileOutlineBeatEditorPage(beat: existing, readOnly: readOnly),
        ),
      );
      if (readOnly || !context.mounted || result == null) {
        return;
      }
      final next = [...beats.value];
      if (existing == null) {
        next.add(result.copyWith(sortOrder: next.length));
      } else {
        final index = next.indexWhere((b) => b.id == existing.id);
        if (index >= 0) {
          final edit = OutlineBeatEdit.between(existing, result);
          next[index] = edit.apply(next[index]).copyWith(sortOrder: index);
        }
      }
      beats.value = next;
      scheduleSave();
    }

    void deleteBeat(int index) {
      if (index < 0 || index >= beats.value.length) {
        return;
      }
      final next = [...beats.value]..removeAt(index);
      beats.value = [
        for (var i = 0; i < next.length; i++) next[i].copyWith(sortOrder: i),
      ];
      scheduleSave();
    }

    void reorderBeats(int oldIndex, int newIndex) {
      if (oldIndex == newIndex) {
        return;
      }
      final next = [...beats.value];
      final moved = next.removeAt(oldIndex);
      next.insert(newIndex.clamp(0, next.length), moved);
      beats.value = [
        for (var i = 0; i < next.length; i++) next[i].copyWith(sortOrder: i),
      ];
      scheduleSave();
    }

    useListenable(titleController);

    final displayTitle = titleController.text.trim().isEmpty
        ? context.t(LocaleKeys.commonUntitled)
        : titleController.text.trim();

    return Scaffold(
      backgroundColor: colors.canvas,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            MobileEditorAppBar(
              title: displayTitle,
              subtitle: _statusLabel(context, status.value),
              saving: saveState.value.$1,
              savedAt: saveState.value.$2,
              onBack: () async {
                await persist();
                if (context.mounted && !dirty.value) {
                  Navigator.of(context).pop();
                }
              },
              undoController: readOnly ? null : undoController,
            ),
            Expanded(
              child: CustomScrollView(
                controller: scrollController,
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      mobileDetailBodyPadding.left,
                      mobileDetailBodyPadding.top,
                      mobileDetailBodyPadding.right,
                      0,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        children: [
                          MobileDetailTitleField(
                            readOnly: readOnly,
                            controller: titleController,
                            undoController: undoController,
                            hintText: context.t(LocaleKeys.workspaceOutlines),
                          ),
                          const SizedBox(height: RevericSpacing.xl),
                          MobileDetailFieldList(
                            children: [
                              MobileDetailFieldRow(
                                label: context.t(LocaleKeys.commonStatus),
                                child: MobileDetailSelect<String>(
                                  readOnly: readOnly,
                                  value: status.value,
                                  items: [
                                    for (final s in outlineStatuses)
                                      RevericSelectItem<String>(
                                        value: s,
                                        label: _statusLabel(context, s),
                                        color: _statusColor(s, colors),
                                      ),
                                  ],
                                  onChanged: (next) {
                                    status.value = next;
                                    scheduleSave();
                                  },
                                ),
                              ),
                              MobileDetailFieldRow(
                                label: context.t(
                                  LocaleKeys.workspaceOutlineStartChapter,
                                ),
                                child: SizedBox(
                                  width: 96,
                                  child: TextFormField(
                                    readOnly: readOnly,
                                    key: ValueKey(
                                      'outline-start-chapter-${draft.documentId}',
                                    ),
                                    controller: startChapterController,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                    ],
                                    textAlign: TextAlign.end,
                                    onChanged: (value) {
                                      final next = int.tryParse(value);
                                      if (next == null ||
                                          next < 1 ||
                                          next == startChapterNum.value) {
                                        return;
                                      }
                                      startChapterNum.value = next;
                                      scheduleSave();
                                    },
                                    // 与行内选择器同样式：无边框、值靠右。
                                    style: typo.uiSmallSemibold.copyWith(
                                      color: colors.textPrimary,
                                    ),
                                    decoration: const InputDecoration(
                                      isDense: true,
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(
                      RevericSpacing.x4l,
                      RevericSpacing.lg,
                      RevericSpacing.x4l,
                      RevericSpacing.x4l,
                    ),
                    sliver: SliverLayoutBuilder(
                      builder: (context, sliverConstraints) {
                        const sectionLabelHeight =
                            RevericSpacing.lg + RevericSpacing.sm;
                        final remainingHeight =
                            sliverConstraints.viewportMainAxisExtent -
                            sliverConstraints.precedingScrollExtent -
                            RevericSpacing.x4l;
                        final editorHeight = math.max(
                          360.0,
                          remainingHeight - sectionLabelHeight,
                        );

                        return SliverToBoxAdapter(
                          child: KeyedSubtree(
                            key: editorSectionKey,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                MobileDetailSectionLabel(
                                  text: context.t(LocaleKeys.commonContent),
                                ),
                                SizedBox(
                                  height: editorHeight,
                                  child: MobileSegmentedTabSwitcher(
                                    tabs: [
                                      context.t(LocaleKeys.commonContent),
                                      context.t(
                                        LocaleKeys
                                            .workspaceOutlineBeatChapterCountValue,
                                        namedArgs: {
                                          'count': '${beats.value.length}',
                                        },
                                      ),
                                    ],
                                    children: [
                                      RevericMarkdownEditor(
                                        disabled: readOnly,
                                        showToolbar: !readOnly,
                                        controller: contentController,
                                        focusNode: contentFocusNode,
                                        undoController: undoController,
                                        hintText: context.t(
                                          LocaleKeys
                                              .workspaceOutlineContentHint,
                                        ),
                                      ),
                                      _BeatsList(
                                        readOnly: readOnly,
                                        beats: beats.value,
                                        onAdd: () => openBeatEditor(),
                                        onEdit: (index) =>
                                            openBeatEditor(beats.value[index]),
                                        onDelete: deleteBeat,
                                        onReorder: reorderBeats,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BeatsList extends StatelessWidget {
  const _BeatsList({
    required this.readOnly,
    required this.beats,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
    required this.onReorder,
  });

  final bool readOnly;
  final List<OutlineBeatDraft> beats;
  final VoidCallback onAdd;
  final ValueChanged<int> onEdit;
  final ValueChanged<int> onDelete;
  final ReorderCallback onReorder;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    if (beats.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(RevericSpacing.x6l),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RevericIcon(
                RevericIcons.timeline_outlined,
                size: 32,
                color: colors.textSubtle,
              ),
              const SizedBox(height: RevericSpacing.lg),
              Text(
                context.t(LocaleKeys.workspaceOutlineTimelineEmptyTitle),
                style: typo.uiSemibold.copyWith(color: colors.textPrimary),
              ),
              const SizedBox(height: RevericSpacing.sm),
              Text(
                context.t(LocaleKeys.workspaceOutlineTimelineEmptyHint),
                textAlign: TextAlign.center,
                style: typo.uiSmall.copyWith(color: colors.textMuted),
              ),
              const SizedBox(height: RevericSpacing.x2l),
              if (!readOnly)
                FilledButton.icon(
                  onPressed: onAdd,
                  icon: RevericIcon(RevericIcons.add, size: 16),
                  label: Text(context.t(LocaleKeys.workspaceOutlineAddBeat)),
                ),
            ],
          ),
        ),
      );
    }

    Widget buildCard(BuildContext context, int index) {
      final beat = beats[index];
      return _BeatCard(
        key: ValueKey(beat.id),
        index: index,
        beat: beat,
        onEdit: () => onEdit(index),
        onDelete: readOnly ? null : () => onDelete(index),
      );
    }

    if (readOnly) {
      return ListView.builder(
        itemCount: beats.length,
        padding: const EdgeInsets.only(bottom: RevericSpacing.x5l),
        itemBuilder: buildCard,
      );
    }
    return Column(
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(bottom: RevericSpacing.sm),
            child: InkWell(
              onTap: onAdd,
              borderRadius: BorderRadius.circular(RevericRadius.pill),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: RevericSpacing.lg,
                  vertical: RevericSpacing.sm,
                ),
                decoration: BoxDecoration(
                  color: colors.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(RevericRadius.pill),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    RevericIcon(
                      RevericIcons.add,
                      size: 16,
                      color: colors.accent,
                    ),
                    const SizedBox(width: RevericSpacing.xs),
                    Text(
                      context.t(LocaleKeys.workspaceOutlineAddBeat),
                      style: typo.uiSmallSemibold.copyWith(
                        color: colors.accent,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: ReorderableListView.builder(
            buildDefaultDragHandles: false,
            itemCount: beats.length,
            onReorderItem: onReorder,
            padding: const EdgeInsets.only(bottom: RevericSpacing.x5l),
            itemBuilder: buildCard,
          ),
        ),
      ],
    );
  }
}

class _BeatCard extends StatelessWidget {
  const _BeatCard({
    super.key,
    required this.index,
    required this.beat,
    required this.onEdit,
    this.onDelete,
  });

  final int index;
  final OutlineBeatDraft beat;
  final VoidCallback onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final title = beat.title.trim().isEmpty
        ? context.t(LocaleKeys.workspaceOutlineUntitledBeat)
        : shortOutlineBeatTitle(beat.title);
    final statusColor = _statusColor(beat.status, colors);
    final preview = beat.content.trim();

    Widget card(BuildContext context, BorderRadius borderRadius) => Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onEdit,
        borderRadius: borderRadius,
        child: Container(
          padding: const EdgeInsets.all(RevericSpacing.lg),
          decoration: BoxDecoration(
            color: colors.surfaceContainer,
            borderRadius: borderRadius,
            border: Border.all(color: colors.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (onDelete != null)
                ReorderableDragStartListener(
                  index: index,
                  child: Padding(
                    padding: const EdgeInsets.only(
                      top: 2,
                      right: RevericSpacing.sm,
                    ),
                    child: RevericIcon(
                      RevericIcons.swap_horiz_rounded,
                      size: 18,
                      color: colors.textSubtle,
                    ),
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '${index + 1}.',
                          style: typo.uiSmallSemibold.copyWith(
                            color: colors.textSubtle,
                          ),
                        ),
                        const SizedBox(width: RevericSpacing.xs),
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: typo.uiSemibold.copyWith(
                              color: colors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: RevericSpacing.xxs),
                    Row(
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: statusColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: RevericSpacing.xs),
                        Text(
                          context.t(
                            LocaleKeys.workspaceOutlineBeatChapterCountValue,
                            namedArgs: {'count': '${beat.chapterCount}'},
                          ),
                          style: typo.uiTiny.copyWith(color: colors.textMuted),
                        ),
                      ],
                    ),
                    if (preview.isNotEmpty) ...[
                      const SizedBox(height: RevericSpacing.xs),
                      Text(
                        preview,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: typo.uiSmall.copyWith(
                          color: colors.textMuted,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final border = BorderRadius.circular(RevericRadius.large);
    final delete = onDelete;
    return Padding(
      padding: const EdgeInsets.only(bottom: RevericSpacing.sm),
      child: delete == null
          ? card(context, border)
          : RevericSlidableDelete(
              borderRadius: border,
              deleteLabel: context.t(LocaleKeys.commonDelete),
              onDelete: delete,
              childBuilder: card,
            ),
    );
  }
}

Color _statusColor(String status, RevericColors colors) {
  return switch (status) {
    outlineStatusInProgress => colors.accent,
    outlineStatusFinished => colors.accentWarm,
    _ => colors.warningText,
  };
}

String _statusLabel(BuildContext context, String status) {
  return switch (status) {
    outlineStatusInProgress => context.t(
      LocaleKeys.workspaceOutlineStatusInProgress,
    ),
    outlineStatusFinished => context.t(
      LocaleKeys.workspaceOutlineStatusFinished,
    ),
    _ => context.t(LocaleKeys.workspaceOutlineStatusPending),
  };
}
