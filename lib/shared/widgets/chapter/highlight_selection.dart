// 职责: 为正文选区提供高亮操作，并将已保存标记交给编辑器绘制。
// 关联文件:
//   lib/shared/widgets/chapter/dialogue_highlight_controller.dart
//   lib/shared/providers/chapter_highlight_provider.dart
//   lib/shared/services/chapter_annotation_commands.dart
//   lib/shared/components/reveric_color_picker_dialog.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/chapter.json
//   assets/translations/zh-CN/chapter.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json

import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../components/reveric_color_picker_dialog.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/work_ref.dart';
import '../../providers/chapter_highlight_provider.dart';
import 'dialogue_highlight_controller.dart';

final _log = AppLogger.forModule('ChapterHighlightSelection');

class ChapterHighlightSelection {
  const ChapterHighlightSelection({
    required this.chapter,
    required this.savedBody,
    required this.flush,
  });

  final ChapterRef chapter;
  final String savedBody;
  final Future<bool> Function() flush;

  void configure(WidgetRef ref, ChapterDialogueHighlightController controller) {
    final highlights = ref.watch(chapterHighlightsProvider(chapter));
    controller.configureManualHighlights(
      marks: highlights.value ?? const [],
      savedBody: savedBody,
    );
  }

  List<ContextMenuButtonItem> menuItems(
    BuildContext context,
    WidgetRef ref,
    ChapterDialogueHighlightController controller,
  ) {
    final value = controller.value;
    final selection = value.selection;
    if (!selection.isValid ||
        selection.isCollapsed ||
        selection.end > value.text.length ||
        (value.composing.isValid && !value.composing.isCollapsed) ||
        ref.read(chapterHighlightsProvider(chapter)).asData == null) {
      return const [];
    }
    final mark = controller.highlightAt(selection);
    final failed = context.t(LocaleKeys.commonSaveFailed);
    final container = ProviderScope.containerOf(context, listen: false);
    final commands = chapterAnnotationCommandsProvider(chapter.work).future;
    Future<void> run(Future<void> Function() action) async {
      ContextMenuController.removeAny();
      try {
        await action();
      } catch (error, stackTrace) {
        _log.error(
          'Failed to save annotation chapterId=${chapter.chapterId}',
          error: error,
          stackTrace: stackTrace,
        );
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(
            context,
          )?.showSnackBar(SnackBar(content: Text(failed)));
        }
      }
    }

    Future<void> writeSelection({required bool clear}) => run(() async {
      if (!await flush()) {
        throw StateError('Could not save chapter before writing highlight');
      }
      final writer = await container.read(commands);
      await writer.writeHighlight(
        chapter,
        expectedContent: value.text,
        selection: (start: selection.start, end: selection.end),
        clear: clear,
      );
    });

    final customColor = mark?.colorArgb;
    return [
      if (mark == null && selection.textInside(value.text).trim().isNotEmpty)
        ContextMenuButtonItem(
          label: context.t(LocaleKeys.chapterHighlightSelection),
          onPressed: () => writeSelection(clear: false),
        ),
      if (mark != null)
        ContextMenuButtonItem(
          label: context.t(LocaleKeys.chapterChangeHighlightColor),
          onPressed: () => run(() async {
            final picked = await showRevericColorPickerDialog(
              context: context,
              initialColor: customColor == null
                  ? controller.highlightBackground
                  : Color(customColor),
            );
            if (picked != null) {
              final writer = await container.read(commands);
              await writer.setHighlightColor(
                chapter,
                highlightId: mark.id,
                colorArgb: picked.toARGB32(),
              );
            }
          }),
        ),
      if (mark != null && customColor != null)
        ContextMenuButtonItem(
          label: context.t(LocaleKeys.chapterUseDefaultHighlightColor),
          onPressed: () => run(() async {
            final writer = await container.read(commands);
            await writer.setHighlightColor(
              chapter,
              highlightId: mark.id,
              colorArgb: null,
            );
          }),
        ),
      ContextMenuButtonItem(
        label: context.t(LocaleKeys.chapterRemoveHighlight),
        onPressed: () => writeSelection(clear: true),
      ),
    ];
  }
}
