// 职责: 验证制片提示词中的补充平面字符、素材标签和输入法组词能完整渲染。
// 关联文件:
//   lib/shared/widgets/production/prompt_controller.dart
//   lib/shared/widgets/production/prompt_field.dart
//   lib/shared/models/storyboard/prompt.dart

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/shared/models/storyboard/prompt.dart';
import 'package:reveric/shared/widgets/production/prompt_controller.dart';
import 'package:reveric/shared/widgets/production/prompt_field.dart';

import '../../../desktop/director/harness.dart';

void main() {
  setUpAll(initializeDirectorTest);
  setUp(() => rootBundle.clear());

  testWidgets('emoji and rare characters survive inline reference editing', (
    tester,
  ) async {
    final prompt = ProductionPromptController('🎬@𠮷👩‍🎨');
    addTearDown(prompt.dispose);
    prompt.selection = TextSelection.collapsed(offset: '🎬@'.length);
    prompt.insertReference('actor', '主角🎭');
    prompt.inputIds = {'actor'};
    String? preview;
    prompt.onPreview = (id) => preview = id;
    await tester.pumpWidget(
      directorTestApp(ProductionPromptField(controller: prompt, footer: false)),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(prompt.selection.extentOffset, '🎬'.length + 1);
    expect(
      prompt.source,
      '🎬${StoryboardPrompt.reference('actor', '主角🎭')}𠮷👩‍🎨',
    );
    expect(prompt.plainText, '🎬主角🎭𠮷👩‍🎨');
    await tester.tap(find.text('@主角🎭'));
    expect(preview, 'actor');
  });

  testWidgets(
    'composition never splits a UTF-16 pair or changes editor offsets',
    (tester) async {
      final prompt = ProductionPromptController('a🎬拼𠮷b');
      addTearDown(prompt.dispose);
      await tester.pumpWidget(
        directorTestApp(
          ProductionPromptField(controller: prompt, footer: false),
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byType(EditableText);
      await tester.showKeyboard(field);
      final context = tester.element(field);
      List<TextSpan> spans(bool composing) => prompt
          .buildTextSpan(context: context, withComposing: composing)
          .children!
          .cast<TextSpan>();

      // 两端分别落在 🎬 和 𠮷 的代理对中间，只扩展显示范围。
      final editing = prompt.value.copyWith(
        composing: const TextRange(start: 2, end: 5),
        selection: const TextSelection.collapsed(offset: 4),
      );
      tester.testTextInput.updateEditingValue(editing);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      final parts = spans(true);
      expect(parts.map((s) => s.text), ['a', '🎬拼𠮷', 'b']);
      expect(parts[1].style?.decoration, TextDecoration.underline);
      expect(spans(false).single.text, editing.text);
      expect(prompt.value, editing);
      tester.testTextInput.updateEditingValue(
        editing.copyWith(composing: TextRange.empty),
      );
      await tester.pump();
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      expect(spans(true).single.text, editing.text);
    },
  );
}
