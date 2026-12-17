// 职责: 验证 macOS 文本输入连接恢复钩子的平台、无障碍语义与 IME 组词边界。
// 关联文件:
//   lib/shared/hooks/use_text_input_recovery.dart
// 遵循的 Rules:
//   .agents/rules/testing.md
//   .agents/rules/flutter-workarounds.md

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/hooks/use_text_input_recovery.dart';

void main() {
  test('only recovers on macOS when semantics is off, focused, and not composing', () {
    expect(
      shouldRecoverTextInputConnection(
        isMacOS: true,
        semanticsEnabled: false,
        hasFocus: true,
        isComposing: false,
      ),
      isTrue,
    );

    // Flutter #194199: 无障碍语义开启时禁止主动 unfocus/requestFocus。
    expect(
      shouldRecoverTextInputConnection(
        isMacOS: true,
        semanticsEnabled: true,
        hasFocus: true,
        isComposing: false,
      ),
      isFalse,
    );

    // Windows / Linux / 移动端不需要该 macOS embedder 恢复路径。
    expect(
      shouldRecoverTextInputConnection(
        isMacOS: false,
        semanticsEnabled: false,
        hasFocus: true,
        isComposing: false,
      ),
      isFalse,
    );

    // 未聚焦或正在 IME 组词时不重连。
    expect(
      shouldRecoverTextInputConnection(
        isMacOS: true,
        semanticsEnabled: false,
        hasFocus: false,
        isComposing: false,
      ),
      isFalse,
    );
    expect(
      shouldRecoverTextInputConnection(
        isMacOS: true,
        semanticsEnabled: false,
        hasFocus: true,
        isComposing: true,
      ),
      isFalse,
    );
  });
}
