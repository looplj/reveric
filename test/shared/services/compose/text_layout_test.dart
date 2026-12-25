// 职责: 验证原生文字排版与 JS 光标、字形和行边界的约定。
// 关联文件:
//   lib/shared/services/compose/text_layout.dart
//   lib/shared/services/compose/draw_list.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/compose/draw_list.dart';
import 'package:reveric/shared/services/compose/text_layout.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('center and right alignment without a width use the text box', () {
    for (final align in ['center', 'right']) {
      final layout = measureComposeText('Test', {
        'fontSize': 20,
        'align': align,
      });
      final width = layout['width'] as double;
      final line = (layout['lines'] as List).single;
      expect(width, greaterThan(0));
      expect(width, lessThan(200));
      expect(line['left'], closeTo(0, 1));
      expect(line['width'], closeTo(width, 1));
      final constrained = measureComposeText('Test', {
        'fontSize': 20,
        'align': align,
        'maxWidth': 320,
      });
      final constrainedLine = (constrained['lines'] as List).single;
      expect(constrained['width'], 320);
      expect(
        constrainedLine['left'],
        closeTo((320 - line['width']) / (align == 'center' ? 2 : 1), 1),
      );
    }
  });

  test('caret and glyph offsets index UTF-16 text across line breaks', () {
    const text = 'A🦊B\nCD';
    final layout = measureComposeText(text, {'fontSize': 20});
    final glyphs = layout['glyphs'] as List;
    final lines = layout['lines'] as List;
    final carets = layout['carets'] as List;
    expect(lines, hasLength(2));
    expect(lines.last['start'], text.indexOf('C'));
    expect(lines.last['end'], text.length);
    expect(glyphs, hasLength(text.length));
    expect(glyphs[1], glyphs[2]);
    expect(carets, hasLength(text.length + 1));
    expect(carets.last[0], greaterThan(carets[text.indexOf('C')][0]));
    expect(carets.last[1], greaterThan(carets.first[1]));
  });

  test('limits bound paragraph work and reject non-finite parameters', () {
    expect(
      () => measureComposeText('a' * 4097, {}),
      throwsA(isA<ComposeException>()),
    );
    expect(
      () => measureComposeText('x', {'letterSpacing': double.nan}),
      throwsA(isA<ComposeException>()),
    );
  });
}
