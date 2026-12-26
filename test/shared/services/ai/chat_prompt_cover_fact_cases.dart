// 职责: 测试「封面：（未设置）」事实注入 — 仅在无封面且元数据齐备时出现，有封面则不注入。
// 关联文件:
//   lib/shared/services/ai/prompts/use_cases/chat_prompt_use_case.dart
//   lib/shared/models/novel.dart
//   assets/prompts/agent/orchestrator.md

import 'dart:io';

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

  group('orchestrator 下一步建议场景指引', () {
    test('画布提示词保留下步建议并使用画布任务', () {
      final rendered = const ChatPromptUseCase().system(
        ChatPanelPromptInput(
          context: const AiSessionContext(contentKind: contentKindCanvas),
          systemInstruction: File(
            'assets/prompts/agent/orchestrator.md',
          ).readAsStringSync(),
        ),
      );
      expect(rendered, contains('SuggestNextAction'));
      expect(rendered, contains('当前画布的后续制作任务用 `kind=prompt` 建议'));
      expect(rendered, isNot(contains('feature=ai_council')));
    });
    test('调用时机经由 orchestrator 组装进主对话 system prompt，且按作品区分', () {
      final rawOrchestrator = File(
        'assets/prompts/agent/orchestrator.md',
      ).readAsStringSync();
      final novelRendered = const ChatPromptUseCase().system(
        ChatPanelPromptInput(
          context: const AiSessionContext(contentKind: contentKindNovel),
          systemInstruction: rawOrchestrator,
        ),
      );
      final screenplayRendered = const ChatPromptUseCase().system(
        ChatPanelPromptInput(
          context: const AiSessionContext(contentKind: contentKindScreenplay),
          systemInstruction: rawOrchestrator,
        ),
      );

      for (final rendered in [novelRendered, screenplayRendered]) {
        expect(rendered, contains('# 下一步建议'));
        expect(rendered, contains('SuggestNextAction'));
        expect(rendered, contains('没有值得推荐的下一步时不要调用'));
        expect(rendered, contains('每回合最多调用一次本工具'));
        expect(rendered, contains('多步任务执行途中不要挂建议'));
        expect(rendered, contains('feature=ai_council'));
        expect(rendered, contains('feature=ai_theater'));
        expect(rendered, contains('feature=ai_roleplay'));
        expect(rendered, contains('一次为限'));
      }
      expect(novelRendered, contains('本章要核对什么'));
      expect(screenplayRendered, contains('本场 / 本集要核对什么'));
    });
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
