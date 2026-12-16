// 职责: 统一跨平台 AI 输入区发送/停止圆形主按钮，规范尺寸、状态色与向上箭头图标。
// 关联文件:
//   lib/shared/theme/theme.dart
//   lib/shared/widgets/home/start_composer.dart
//   lib/desktop/widgets/ai/chat/composer.dart
//   lib/mobile/widgets/chat_composer.dart
//   lib/shared/widgets/ai/theater_director_bar.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/icons.md

import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

/// 跨桌面端与移动端统一的圆形发送/停止按钮（实心主色圆 + 向上箭头）。
///
/// 推荐尺寸：桌面输入区 `36`，移动输入区 `40`，单行输入框内嵌 `28`。
class RevericSendButton extends StatelessWidget {
  const RevericSendButton({
    super.key,
    required this.onPressed,
    this.tooltip,
    this.size = 36,
    this.loading = false,
    this.stop = false,
  });

  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final bool loading;
  final bool stop;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final enabled = onPressed != null && !loading;
    final active = enabled || loading;
    final bg = active ? colors.accent : colors.surfaceDim;
    final fg = active ? colors.onAccent : colors.textSubtle;
    final iconSize = size >= 40
        ? 20.0
        : size >= 34
        ? 18.0
        : 15.0;
    final spinnerSize = size >= 40
        ? 18.0
        : size >= 34
        ? 16.0
        : 13.0;

    final button = Semantics(
      button: true,
      enabled: enabled,
      label: tooltip,
      child: Material(
        color: bg,
        shape: const CircleBorder(),
        child: InkWell(
          onTap: enabled ? onPressed : null,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: loading
                  ? SizedBox(
                      width: spinnerSize,
                      height: spinnerSize,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: fg,
                      ),
                    )
                  : RevericIcon(
                      stop
                          ? RevericIcons.stop_rounded
                          : RevericIcons.arrow_upward_rounded,
                      size: iconSize,
                      color: fg,
                    ),
            ),
          ),
        ),
      ),
    );

    if (tooltip == null || tooltip!.isEmpty) {
      return button;
    }
    return Tooltip(message: tooltip!, child: button);
  }
}
