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
  MediaCard("m"),
  Stat("Progress", "8 / 12", "67%", 67, "positive"),
  Chart("hbar", "Ranking", ["Alpha", "Beta"], [12, 8], "pts", target=10),
  Chart("radar", "Traits", ["A", "B", "C"], [80, 60, 90], target=100),
  Chart("stacked_bar", "Mix", ["S1", "S2"], unit="shots", series=[{name: "A", values: [2, 3]}, {name: "B", values: [1, 4]}]),
  Timeline("Arcs", ["Hint 1", "Hint 2"], [1, 4], [10, 4], "ch", ["done", "active"]),
  Heatmap("Density", ["Lin", "Shen"], ["C1", "C2"], [[2, 0], [1, 3]], "scenes"),
  Card(Text("Summary")), Divider()
])
''').dispose();
    for (final source in [
      'root = Button(Text("write"))',
      'root = Column([',
      'root = Chart("pie","Words",["a","b"],[1])',
      'root = Chart("pie","Words",["a"],[1],target=2)',
      'root = Chart("radar","Stats",["a","b"],[1,2])',
      'root = Chart("stacked_bar","Mix",["a"],[1])',
      'root = Stat("Progress", "50%", progress=120)',
      'root = Timeline("Bad", ["A"], [5], [2])',
      'root = Heatmap("Bad", ["R1", "R2"], ["C1", "C2"], [[1, 2]])',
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
        {
          'id': 'root',
          'component': 'Chart',
          'kind': 'bar',
          'title': 'Both values and series',
          'labels': ['a'],
          'values': [1],
          'series': [
            {
              'name': 's1',
              'values': [1],
            },
          ],
        },
      ],
      [
        {
          'id': 'root',
          'component': 'Chart',
          'kind': 'line',
          'title': 'Injected action in series',
          'labels': ['a'],
          'series': [
            {
              'name': 's1',
              'values': [1],
              'action': 'save',
            },
          ],
        },
      ],
      [
        {
          'id': 'root',
          'component': 'Stat',
          'label': 'Rate',
          'value': '50%',
          'tone': 'invalid',
        },
      ],
      [
        {
          'id': 'root',
          'component': 'Timeline',
          'title': 'Arcs',
          'labels': ['A'],
          'starts': [1],
          'ends': [3],
          'statuses': ['unknown'],
        },
      ],
      [
        {
          'id': 'root',
          'component': 'Heatmap',
          'title': 'Grid',
          'rows': ['R1'],
          'columns': ['C1', 'C2'],
          'values': [
            [1],
          ],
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
