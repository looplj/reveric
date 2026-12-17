// 职责: 按作品和剧集管理大纲草稿、外部回流及切集前的串行保存。
// 关联文件:
//   lib/desktop/features/screenplay/outline.dart
//   lib/mobile/features/screenplay/outline_page.dart
//   lib/shared/providers/screenplay_outline_providers.dart
//   lib/shared/services/document_save_coordinator.dart
//   lib/shared/widgets/md/reveric_markdown_editor.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/text-input-ime.md

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/work_ref.dart';
import '../../providers/screenplay_outline_providers.dart';
import '../../services/document_save_coordinator.dart';
import '../../utils/text_input_composing.dart';
import '../md/reveric_markdown_editor.dart';

final _log = AppLogger.forModule('ScreenplayOutlineEditor');

class ScreenplayOutlineEditor extends HookConsumerWidget {
  const ScreenplayOutlineEditor({
    super.key,
    required this.target,
    required this.outline,
    required this.registerFlush,
    required this.minHeight,
  });

  final EpisodeRef target;
  final String outline;
  final ValueChanged<Future<void> Function()?> registerFlush;
  final double minHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = useTextEditingController(text: outline);
    final focusNode = useFocusNode();
    final container = ProviderScope.containerOf(context, listen: false);
    final coordinator = useMemoized(
      () => DocumentSaveCoordinator<String>(
        save: (text) async {
          // 切集后旧队列仍绑定入队时的目标，不读取当前选择或已释放的 WidgetRef。
          final commands = await container.read(
            screenplayOutlineCommandsProvider(target.work).future,
          );
          await commands.saveEpisodeOutline(target, text);
        },
      ),
      [container, target],
    );
    final failed = useListenableSelector(
      coordinator,
      () => coordinator.lastError != null,
    );
    final register = useRef(registerFlush)..value = registerFlush;
    useEffect(() {
      Future<void> flush() async {
        if (isTextInputComposing(controller)) {
          throw StateError('screenplay.outline_composing');
        }
        await coordinator.flush();
      }

      // 旧集的组件在本帧结束前才卸载，等旧回调清空后再交付新集的保存入口。
      var active = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (active) {
          register.value(flush);
        }
      });
      return () {
        active = false;
        register.value(null);
        unawaited(
          coordinator.flush().onError((error, stackTrace) {
            _log.error(
              'Failed to flush episode outline id=${target.episodeId}',
              error: error,
              stackTrace: stackTrace,
            );
          }),
        );
        coordinator.dispose();
      };
    }, [coordinator, controller, target]);

    // 对比上一次确定的本地文本，而非数据库快照。撤销至原文同样要替换待保存的草稿。
    final lastText = useRef(outline);
    useOnListenableChange(controller, () {
      if (isTextInputComposing(controller) ||
          controller.text == lastText.value) {
        return;
      }
      lastText.value = controller.text;
      coordinator.schedule(controller.text);
    });
    useEffect(() {
      var active = true;
      void adopt() {
        if (!active || coordinator.isDirty || coordinator.isSaving) {
          return;
        }
        lastText.value = outline;
        if (controller.text != outline) {
          controller.text = outline;
        }
      }

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (active) {
          runAfterComposing(controller, adopt);
        }
      });
      return () => active = false;
    }, [controller, coordinator, outline]);

    return RevericMarkdownEditor(
      controller: controller,
      focusNode: focusNode,
      hintText: context.t(LocaleKeys.screenplayOutlineHint),
      errorText: failed ? context.t(LocaleKeys.commonSaveFailed) : null,
      autoHeight: true,
      minHeight: minHeight,
    );
  }
}
