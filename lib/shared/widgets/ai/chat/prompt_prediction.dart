// 职责: 读取当前会话的临时预测，处理空草稿采纳与取消。
// 关联文件:
//   lib/shared/providers/ai_providers.dart
//   lib/desktop/widgets/ai/chat/composer.dart
//   lib/mobile/widgets/chat_composer.dart
//   lib/shared/utils/text_input_composing.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/text-input-ime.md
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../models/work_ref.dart';
import '../../../providers/ai_providers.dart';
import '../../../providers/session_access.dart';
import '../../../utils/text_input_composing.dart';

/// 只切换预测层，组词时不重建输入框或改写其装饰。
class ComposerPredictionOverlay extends HookWidget {
  const ComposerPredictionOverlay({
    super.key,
    required this.controller,
    required this.child,
  });

  final TextEditingController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final visible = useListenableSelector(
      controller,
      () => controller.text.isEmpty && !isTextInputComposing(controller),
    );
    return visible ? child : const SizedBox.shrink();
  }
}

class ComposerPrediction {
  const ComposerPrediction(
    this.text, {
    required this.isCurrent,
    required this.dismiss,
  });

  final String text;
  final bool Function() isCurrent;
  final bool Function() dismiss;

  static ComposerPrediction? watch(WidgetRef ref, String? sessionId) {
    if (sessionId == null || isTemporaryAiChatSessionId(sessionId)) {
      return null;
    }
    final provider = aiChatRuntimeProvider(sessionId);
    final selection = provider.select((state) {
      final text = state.promptPrediction;
      return text == null ||
              state.isEditing ||
              state.queuedMessage != null ||
              state.isPreparingQueuedMessage
          ? null
          : (state.requestSequence, text);
    });
    final result = ref.watch(selection);
    if (result == null) {
      return null;
    }
    final (id, text) = result;
    final runtime = ref.read(provider.notifier);
    return ComposerPrediction(
      text,
      isCurrent: () => ref.context.mounted && ref.read(selection) == result,
      dismiss: () => runtime.consumePromptPrediction(id, text),
    );
  }

  static ComposerPrediction? watchRemote(WidgetRef ref, SessionRef target) {
    final provider = remotePromptProvider(target);
    final offered = ref.watch(provider);
    if (offered == null) {
      return null;
    }
    final notifier = ref.read(provider.notifier);
    return ComposerPrediction(
      offered.text,
      isCurrent: () => ref.context.mounted && ref.read(provider) == offered,
      dismiss: () => notifier.consume(offered),
    );
  }

  // 采纳只填入草稿。删空后仍可使用本轮提示，只有显式忽略才消耗它。
  bool accept(TextEditingController controller) {
    if (controller.text.isNotEmpty ||
        isTextInputComposing(controller) ||
        !isCurrent()) {
      return false;
    }
    writeControllerTextAfterComposing(controller, (_) => text);
    return true;
  }

  bool handleKey(KeyEvent event, TextEditingController controller) {
    final keyboard = HardwareKeyboard.instance;
    if (event is! KeyDownEvent ||
        keyboard.isShiftPressed ||
        keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        controller.text.isNotEmpty ||
        isTextInputComposing(controller)) {
      return false;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      return dismiss();
    }
    return event.logicalKey == LogicalKeyboardKey.tab && accept(controller);
  }
}
