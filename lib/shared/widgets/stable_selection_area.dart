// 职责: 内容流式增长期间禁用文本选区的 SelectionArea 替身，规避框架选区索引失稳崩溃。
// 关联文件:
//   lib/shared/widgets/ai/chat/chat_message_view.dart
//   lib/shared/widgets/ai/chat/chat_message_parts.dart
//   lib/shared/widgets/ai/thinking_card.dart
// 遵循的 Rules:
//   .agents/rules/flutter-workarounds.md
import 'package:material_ui/material_ui.dart';

/// [SelectionArea] 的安全封装。
///
/// 流式内容增长时将 [selectable] 置为 false，通过 [SelectionContainer.disabled]
/// 避免选区元素在遍历期间变化，内容稳定后再恢复选择。
/// 见 .agents/rules/flutter-workarounds.md 和相关问题
/// https://github.com/flutter/flutter/issues/111821。
class StableSelectionArea extends StatelessWidget {
  const StableSelectionArea({
    super.key,
    required this.child,
    this.selectable = true,
  });

  final Widget child;

  /// false 期间文本不可选中（用于内容仍在增长的流式阶段）。
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    if (selectable) {
      return SelectionArea(child: child);
    }
    return SelectionContainer.disabled(child: child);
  }
}
