// 职责: 用单字符内联标签编辑资源引用，并在剪贴板与持久化边界还原 ref 协议。
// 关联文件:
//   lib/shared/models/storyboard/prompt.dart
//   lib/shared/widgets/production/composer.dart
//   lib/shared/utils/utf16_safe_text.dart
import 'package:material_ui/material_ui.dart';
import '../../models/storyboard/prompt.dart';
import '../../theme/theme.dart';
import '../../utils/utf16_safe_text.dart';

class ProductionPromptController extends TextEditingController {
  ProductionPromptController(String source) {
    text = encode(source);
  }
  final _references = <String, PromptPart>{};
  Set<String> inputIds = {};
  void Function(String)? onPreview;
  String encode(String source) =>
      StoryboardPrompt.parse(source).parts.map((part) {
        if (!part.isReference) {
          return part.text;
        }
        final code = String.fromCharCode(0xe000 + _references.length);
        if (_references.length >= 6400) {
          throw const FormatException('Too many references');
        }
        _references[code] = part;
        return code;
      }).join();
  String decode(String text) =>
      text.split('').map((c) => _references[c]?.text ?? c).join();
  String get source => decode(text);

  /// Visible text remains readable while the user is typing an incomplete tag.
  String get plainText =>
      text.split('').map((c) => _references[c]?.label ?? c).join();
  void insertReference(String id, String label) {
    final selection = this.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    final at = start > 0 && text[start - 1] == '@' ? start - 1 : start;
    final encoded = encode(StoryboardPrompt.reference(id, label));
    value = TextEditingValue(
      text: text.replaceRange(at, end, encoded),
      selection: TextSelection.collapsed(offset: at + encoded.length),
    );
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final spans = <InlineSpan>[];
    // 输入法偏移量按 UTF-16 计数。只向外调整下划线边界，保留原始选区和组词范围。
    final range = value.composing;
    final composing =
        withComposing && value.isComposingRangeValid && !range.isCollapsed
        ? range
        : TextRange.empty;
    var from = composing.start;
    var to = composing.end;
    if (splitsSurrogatePair(text, from)) {
      from--;
    }
    if (splitsSurrogatePair(text, to)) {
      to++;
    }

    var start = 0;
    void addText(int end) {
      if (start == end) {
        return;
      }
      spans.add(
        TextSpan(
          text: text.substring(start, end),
          style: start >= from && start < to
              ? (style ?? typo.bodySmall).copyWith(
                  decoration: TextDecoration.underline,
                )
              : null,
        ),
      );
    }

    for (var i = 0; i < text.length; i++) {
      final ref = _references[text[i]];
      if (ref != null) {
        addText(i);
        start = i + 1;
        final valid = inputIds.contains(ref.inputId);
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: GestureDetector(
              onTap: () => onPreview?.call(ref.inputId!),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: RevericSpacing.xs,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceDim,
                  borderRadius: BorderRadius.circular(RevericRadius.large),
                ),
                child: Text(
                  '@${ref.label}',
                  style: typo.uiSmall.copyWith(
                    color: valid ? colors.accent : colors.error,
                  ),
                ),
              ),
            ),
          ),
        );
      } else if (i == from || i == to) {
        addText(i);
        start = i;
      }
    }
    addText(text.length);
    return TextSpan(style: style, children: spans);
  }
}
