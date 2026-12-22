// 职责: 验证只读聊天的 Express 与 JSON 入口共享静态树限制、业务引用与统计规则。
// 关联文件:
//   lib/shared/widgets/a2ui/chat_protocol.dart
//   assets/bundled_skills/work-display/SKILL.md

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/bundled_control_skills.dart';
import 'package:reveric/shared/widgets/a2ui/chat_protocol.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'the bundled work display skill gives executable chat examples',
    () async {
      final skill = (await const BundledControlSkillsLoader().findByCallName(
        rootBundle,
        bundledControlRunCommandToCallName['ui']!,
      ))!;
      expect(skill.runCommand, 'ui');
      final examples = RegExp(
        r'<a2ui>\n([^<]+)\n</a2ui>',
      ).allMatches(skill.prompt).toList();
      expect(examples, hasLength(3));
      for (final example in examples) {
        loadChatExpress(example[1]!).dispose();
      }
      final runs = RegExp(
        r'```json\n(.+)\n```',
      ).allMatches(skill.prompt).toList();
      expect(runs, isNotEmpty);
      for (final run in runs) {
        final input = jsonDecode(run[1]!) as Map;
        expect(input['command'], 'ui');
        expect(input['subcommand'], 'render');
        loadChatComponents(input['options']['components']).dispose();
      }
    },
  );

  test('a single Express block composes read-only work references', () {
    loadChatExpress('''
root = Column([
  CharacterCard("c"), ChapterCard("ch"), OutlineCard("o"), LoreCard("l"),
  ForeshadowingCard("f"), CanvasCard("p"), CanvasNodeCard("p", "n"),
  MediaCard("m"), Card(Text("Summary")), Divider()
])
''').dispose();
    for (final source in [
      'root = Button(Text("write"))',
      'root = Column([',
      'root = Chart("pie","Words",["a","b"],[1])',
      r'$/name = "name"'
          '\n'
          r'root = Text($/name)',
      'root = Text("${'a' * 33000}")',
    ]) {
      expect(() => loadChatExpress(source), throwsFormatException);
    }
  });

  test('rejects actions, missing resources, invalid charts and graphs', () {
    const text = {'id': 'root', 'component': 'Text', 'text': 'Hello'};
    final child = {...text, 'id': 'child'};
    const column = {'id': 'root', 'component': 'Column'};
    for (final (index, invalid) in [
      [],
      [text, text],
      [text, child],
      [child],
      [
        {
          ...column,
          'children': ['root'],
        },
      ],
      [
        {
          ...column,
          'children': ['missing'],
        },
      ],
      [
        {
          ...column,
          'children': ['child', 'child'],
        },
        child,
      ],
      [
        {
          ...column,
          'children': {'componentId': 'child', 'path': '/items'},
        },
        child,
      ],
      [
        {
          ...text,
          'text': {'@call': 'openUrl'},
        },
      ],
      [
        {...text, 'action': 'save'},
      ],
      [
        {'id': 'root', 'component': 'CharacterCard', 'characterId': ' '},
      ],
      [
        {'id': 'root', 'component': 'CanvasNodeCard', 'nodeId': 'n'},
      ],
      [
        {
          'id': 'root',
          'component': 'Chart',
          'kind': 'pie',
          'title': 'Word count',
          'labels': ['a'],
          'values': [-1],
        },
      ],
      [
        {...text, 'text': 'a' * 33000},
      ],
      [
        for (var i = 0; i < 8; i++)
          {
            'id': i == 0 ? 'root' : '$i',
            'component': 'Card',
            'child': '${i + 1}',
          },
        {...text, 'id': '8'},
      ],
    ].indexed) {
      expect(
        () => loadChatComponents(invalid),
        throwsFormatException,
        reason: 'invalid case $index',
      );
    }
  });
}
