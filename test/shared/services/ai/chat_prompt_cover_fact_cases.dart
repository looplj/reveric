// 职责: 测试「封面：（未设置）」事实注入 — 仅在无封面且元数据齐备时出现，有封面则不注入。
// 关联文件:
//   lib/shared/services/ai/prompts/use_cases/chat_prompt_use_case.dart
//   lib/shared/models/novel.dart
//   assets/prompts/agent/orchestrator.md

import 'dart:io';
import 'package:reveric/shared/services/ai/prompts/prompt_fragments.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/ai_chat_models.dart'
    show AiSessionContext;
import 'package:reveric/shared/models/ai_session_mode.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/novel.dart' show Novel;
import 'package:reveric/shared/services/ai/prompt_template.dart';
import 'package:reveric/shared/services/ai/prompts/use_cases/chat_prompt_use_case.dart';

const _coverFact = '封面：（未设置）';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(PromptTemplateService.loadAll);

  group('封面事实注入', () {
    test('无封面且书名简介齐备 → metadata 段含「封面：（未设置）」', () {
      expect(_promptFor(_novel()), contains(_coverFact));
    });

    test('已有封面 → 不注入该行', () {
      expect(
        _promptFor(_novel(coverAssetId: '/covers/a.png')),
        isNot(contains(_coverFact)),
      );
    });

    test('简介为空 → 不注入（创作向导还没跑完）', () {
      expect(_promptFor(_novel(description: '')), isNot(contains(_coverFact)));
    });

    test('快速开书草稿 → 不注入', () {
      expect(_promptFor(_novel(draft: true)), isNot(contains(_coverFact)));
    });

    test('封面路径只有空白字符 → 视为没有封面', () {
      expect(_promptFor(_novel(coverAssetId: '   ')), contains(_coverFact));
    });
  });

  test('小说、剧本和画布的建议指令只出现在旁路请求', () {
    for (final kind in [
      contentKindNovel,
      contentKindScreenplay,
      contentKindCanvas,
    ]) {
      final main = const ChatPromptUseCase().system(
        ChatPanelPromptInput(
          context: AiSessionContext(contentKind: kind),
          systemInstruction: File(
            'assets/prompts/agent/orchestrator.md',
          ).readAsStringSync(),
        ),
      );
      expect(main, isNot(contains('SuggestNextAction')));
      expect(main, isNot(contains('下一步建议')));
      expect(main, isNot(contains('feature=ai_council')));
      final instruction = PromptFragments.nextActions(kind);
      expect(instruction, contains('"suggestions"'));
      expect(instruction, isNot(contains('{{')));
      if (kind == contentKindCanvas) {
        expect(instruction, isNot(contains('feature=ai_council')));
      } else {
        expect(instruction, contains('feature=ai_council'));
        expect(
          instruction,
          contains(kind == contentKindNovel ? '本章要核对什么' : '本场 / 本集要核对什么'),
        );
      }
    }
  });
}

String _promptFor(Novel novel) {
  const useCase = ChatPromptUseCase();
  return useCase.system(
    ChatPanelPromptInput(
      context: const AiSessionContext(),
      systemInstruction: '系统说明',
      mode: AiSessionMode.chat,
      novel: novel,
    ),
  );
}

Novel _novel({
  String? coverAssetId,
  String description = '一条被折断的调查线。',
  bool draft = false,
}) {
  final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
  return Novel(
    id: 'novel_cover',
    title: '夜航船',
    authorName: '周清远',
    description: description,
    coverAssetId: coverAssetId,
    status: 'in_progress',
    type: 'original',
    contentKind: contentKindNovel,
    wordCount: 12000,
    draft: draft,
    category: '悬疑',
    tags: const ['航船'],
    createdAt: now,
    updatedAt: now,
    deletedAt: DateTime.fromMillisecondsSinceEpoch(0),
  );
}
