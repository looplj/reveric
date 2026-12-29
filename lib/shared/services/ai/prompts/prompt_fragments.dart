// 职责: Prompt 通用片段 — 生成环境、用户规则、路径规则、工具使用准则等无副作用文本片段。
// 关联文件:
//   lib/shared/services/ai/prompts/prompt_composer.dart
//   lib/shared/services/ai/tools.dart
//   lib/shared/models/ai_chat_models.dart

import 'dart:io' show Platform;

import '../../../models/agent_skill.dart';
import '../../../models/ai_chat_models.dart';
import '../../../models/subagent.dart';
import '../../../models/content_kind.dart';
import '../../../models/novel_type.dart';
import '../tools.dart' show pathSchema, pathSchemaFieldNotes;
import 'prompt_composer.dart';
import '../prompt_template.dart';

abstract final class PromptFragments {
  static Map<String, dynamic> orchestratorTemplateVariables({
    String contentKind = contentKindNovel,
    bool isSubAgent = false,
    bool isMobile = false,
    String userName = '用户',
    String? identityPrompt,
    String? soulPrompt,
    bool setupPhase = false,
  }) {
    final identity = isSubAgent ? '' : _section('身份设定', identityPrompt);
    final soul = isSubAgent ? '' : _section('灵魂设定', soulPrompt);
    final core = _fragment(PromptFragmentPaths.coreRules);
    final canvas = contentKind == contentKindCanvas;
    final screenplay = contentKind == contentKindScreenplay;
    final foundation = [
      identity,
      soul,
      core,
      if (!canvas)
        _fragment(
          screenplay
              ? PromptFragmentPaths.screenplayCraft
              : PromptFragmentPaths.writingCraft,
        ),
      _fragment(
        canvas
            ? PromptFragmentPaths.proseQualityCanvas
            : PromptFragmentPaths.proseQualityBaseline,
      ),
    ].where((part) => part.isNotEmpty).join('\n\n');

    final workspace = [
      _fragment(
        canvas
            ? PromptFragmentPaths.orchestratorCanvas
            : PromptFragmentPaths.orchestratorStoryStance,
        {
          'user_name': userName.trim().isEmpty ? '用户' : userName.trim(),
          'foundation': foundation,
        },
      ),
      if (screenplay) ...[
        _fragment(PromptFragmentPaths.orchestratorScreenplay),
        _fragment(PromptFragmentPaths.sceneReadingBoundary),
      ] else if (!canvas) ...[
        _fragment(PromptFragmentPaths.orchestratorNovel),
        _fragment(PromptFragmentPaths.chapterReadingBoundary),
      ],
    ].join('\n\n');

    return {
      ...agentTemplateVariables(),
      'fragment_core_rules': core,
      'fragment_identity': identity,
      'fragment_soul': soul,
      'fragment_workspace': workspace,
      'fragment_interaction': isSubAgent
          ? _fragment(PromptFragmentPaths.orchestratorSubagent)
          : _chatInteraction(
              contentKind: contentKind,
              isMobile: isMobile,
              setupPhase: setupPhase,
            ),
    };
  }

  static String _section(String title, String? content) {
    final trimmed = content?.trim() ?? '';
    return trimmed.isEmpty ? '' : '# $title\n\n$trimmed';
  }

  static String _chatInteraction({
    required String contentKind,
    required bool isMobile,
    required bool setupPhase,
  }) {
    final screenplay = contentKind == contentKindScreenplay;
    final canvas = contentKind == contentKindCanvas;
    return [
      _fragment(PromptFragmentPaths.orchestratorInteraction),
      if (isMobile)
        _fragment(PromptFragmentPaths.orchestratorMobile)
      else if (screenplay || canvas)
        _fragment(PromptFragmentPaths.orchestratorDesktopCanvas),
      if (setupPhase && contentKind == contentKindNovel)
        _fragment(PromptFragmentPaths.orchestratorSetupPhase),
    ].join('\n\n');
  }

  /// 仅在主回合结束后的独立请求中追加，不改变主 Agent 的系统指令。
  static String nextActions(String contentKind) {
    final screenplay = contentKind == contentKindScreenplay;
    final canvas = contentKind == contentKindCanvas;
    final actions = canvas
        ? _fragment(PromptFragmentPaths.orchestratorCanvasActions)
        : _fragment(PromptFragmentPaths.orchestratorStoryActions, {
            'current_unit': screenplay ? '本场 / 本集' : '本章',
            'next_unit': screenplay ? '下一场 / 下一集' : '下一章',
          });
    return PromptTemplateService.instance.renderAsset(
      PromptFragmentPaths.orchestratorNextAction,
      {'workspace_actions': actions},
    );
  }

  static Map<String, dynamic> agentTemplateVariables() {
    return {
      'fragment_chapter_reading_boundary': _fragment(
        PromptFragmentPaths.chapterReadingBoundary,
      ),
      'fragment_prose_quality_baseline': _fragment(
        PromptFragmentPaths.proseQualityBaseline,
      ),
      'fragment_writing_craft': _fragment(PromptFragmentPaths.writingCraft),
      'fragment_scene_reading_boundary': _fragment(
        PromptFragmentPaths.sceneReadingBoundary,
      ),
      'fragment_screenplay_craft': _fragment(
        PromptFragmentPaths.screenplayCraft,
      ),
    };
  }

  static String _fragment(String path, [Map<String, dynamic>? variables]) {
    if (!PromptTemplateService.isInitialized) {
      return '';
    }
    final templates = PromptTemplateService.instance;
    return variables == null
        ? templates.rawAsset(path)
        : templates.renderAsset(path, variables);
  }

  static String pathSchemaBlock({String kind = contentKindNovel}) {
    final buffer = StringBuffer();
    buffer.write(pathSchema(kind: kind));
    final fieldNotes = pathSchemaFieldNotes(kind: kind);
    if (fieldNotes.isNotEmpty) {
      buffer.writeln();
      buffer.writeln();
      buffer.writeln('字段：');
      buffer.write(fieldNotes);
    }
    return buffer.toString().trim();
  }

  static String toolUseGuidelines({bool codemodeAvailable = false}) {
    final operatingSystem = switch (Platform.operatingSystem) {
      'windows' => 'Windows',
      'macos' => 'macOS',
      'linux' => 'Linux',
      'android' => 'Android',
      final name => name,
    };
    final buffer = StringBuffer('当前操作系统是 $operatingSystem。\n');
    buffer.writeln(
      '需补查以往对话时，使用 Run sessions，用法见 Run help sessions。按需读取相关内容；来源不明确时再询问，查不到时如实说明。',
    );
    buffer.writeln('- 需要读取、创建、修改或删除项目内容时，必须优先调用对应工具，不要只用文字声称已完成。');
    if (codemodeAvailable) {
      buffer.writeln(
        '- 需要组合多次工具调用、根据前一步结果继续操作，或用代码筛选、计算和整理返回结果时，优先使用 Codemode，只输出后续判断所需的信息。单次简单调用直接使用对应工具。',
      );
      buffer.writeln(
        '- 同一响应内的多个直接工具调用不能依赖彼此的结果。依赖调用可在 Codemode 脚本内 await 后继续；需要理解新内容或作出创作判断时，先返回相关材料，再决定后续操作。',
      );
    } else {
      buffer.writeln(
        '- 同一响应内的多个工具调用不能依赖彼此的结果。需要先拿到路径或 ID 时，本轮只调用 listing/query，收到结果后下一轮再操作。',
      );
    }
    buffer.writeln(
      '- 工具返回失败、报错或 skipped 时，不要直接跳过原任务，也不要把失败当作完成。先阅读错误原因和 hint。',
    );
    buffer.writeln('- 禁止用相同参数重试超过 2 次；not_found 后禁止原样重试。');
    buffer.writeln(
      '- 如果失败来自参数、路径、ID、上下文缺失或前置资源不存在，优先执行 hint 建议的查询，必要时用 Read / Glob / Grep / GraphSearch 查明实际状态，按返回的 path 修正参数或补齐前置步骤后重试。',
    );
    buffer.writeln(
      '- 如果目标需要特定工具（例如创建资源必须用 Create），工具失败后应围绕该工具或其前置条件继续解决，不能改用纯文本预览替代真实写入。',
    );
    return buffer.toString().trim();
  }

  /// 当前调用的作品身份，不随工具权限、persona 或跨作品读取目标变化。
  static String workContext(AiSessionContext context) {
    final workId = context.workId?.trim();
    if (workId == null || workId.isEmpty) {
      if ((context.databasePath?.trim().isNotEmpty ?? false) ||
          context.sourceNovelId != null ||
          context.workspacePath != null) {
        throw StateError('Bound work context is missing workId.');
      }
      return '未绑定作品';
    }
    if (!context.hasExplicitContentKind ||
        !const {
          contentKindNovel,
          contentKindScreenplay,
          contentKindCanvas,
        }.contains(context.contentKind)) {
      throw StateError('Bound work context requires an explicit contentKind.');
    }
    final root = '/works/$workId';
    if (context.workspacePath != null && context.workspacePath != root) {
      throw StateError('Work context root does not match workId.');
    }
    final sourceId = context.sourceNovelId?.trim();
    if (sourceId != null && sourceId.isEmpty) {
      throw StateError('Work context sourceNovelId must not be empty.');
    }
    final sourcePathLabel = switch (context.workType) {
      novelTypeAdaptation => '改编原作工作路径',
      novelTypeSequel => '前作工作路径',
      novelTypeFanfic => '同人原作工作路径',
      novelTypeDerivative => '二创来源工作路径',
      _ => '原作工作路径',
    };
    return [
      '当前作品类型：${context.contentKind == contentKindCanvas
          ? '画布'
          : context.contentKind == contentKindNovel
          ? '小说'
          : '剧本'}',
      '当前作品工作路径：$root',
      if (sourceId != null) '$sourcePathLabel：/works/$sourceId',
    ].join('\n');
  }

  /// 与 orchestrator 尾部相同的「用户自定义规则」整块；无规则时返回空串。
  static String userRulesSection(String? rawRules) {
    final rules = rawRules?.trim() ?? '';
    if (rules.isEmpty) {
      return '';
    }
    return const PromptComposer().compose([
      PromptSection(
        key: 'user_rules',
        title: '用户自定义规则',
        description: '以下是用户设定的规则，优先级高于默认行为。请始终遵守这些规则。',
        content: rules,
      ),
    ]);
  }

  static String availableSkills(List<AgentSkillSummary> skills) {
    if (skills.isEmpty) {
      return '';
    }
    final buffer = StringBuffer();
    buffer.writeln('# 可用 AgentSkills');
    buffer.writeln();
    buffer.writeln(
      '开始任务前，检查 <available_agent_skills> 中的 <when_to_use>；若有明确匹配当前任务或子任务的技能，先调用 AgentSkill 加载并遵循其指令，再执行对应工作。多个技能分别覆盖不同任务环节时，按需加载；没有匹配技能时直接执行任务。',
    );
    buffer.writeln('若当前上下文已有同名技能的完整指令，直接遵循，不要重复加载。');
    buffer.writeln();
    buffer.writeln('<available_agent_skills>');
    for (final skill in skills) {
      buffer.writeln('  <agent_skill>');
      buffer.writeln('    <name>${skill.name}</name>');
      final hint = skill.whenToUse.trim();
      final whenToUse = hint.isNotEmpty ? hint : skill.description.trim();
      if (whenToUse.isNotEmpty) {
        buffer.writeln('    <when_to_use>$whenToUse</when_to_use>');
      }
      buffer.writeln('  </agent_skill>');
    }
    buffer.writeln('</available_agent_skills>');
    return buffer.toString().trim();
  }

  static String subAgentIndex(List<SubAgent> agents) {
    if (agents.isEmpty) {
      return '';
    }
    final buffer = StringBuffer();
    buffer.writeln('# 可内部调用的 SubAgent');
    buffer.writeln('以下 subagent 可通过 SpawnAgent 工具调用。');
    buffer.writeln();
    buffer.writeln('### Available subagents');
    buffer.writeln();
    buffer.writeln('<available_subagents>');
    for (final agent in agents) {
      buffer.writeln('  <subagent>');
      buffer.writeln('    <name>${agent.name}</name>');
      final desc = agent.description.trim();
      if (desc.isNotEmpty) {
        buffer.writeln('    <description>$desc</description>');
      }
      buffer.writeln('  </subagent>');
    }
    buffer.writeln('</available_subagents>');
    buffer.writeln();
    buffer.writeln('## 委派判断原则');
    buffer.writeln();
    buffer.writeln(
      '- **触发与启停**：任务范围明确、上下文集中且能一次完成时亲自做；任务量大、需要专项能力、会挤压上下文，或命中 `<available_subagents>` 中某个 SubAgent 的 `<description>` 触发时机时，主动委派最匹配者（用户自定义承担同类职责的 SubAgent 同样按 `<description>` 触发）。未出现在列表中的 SubAgent（包括已停用的）不假设可用、不尝试委派：完成主任务必需的工作由你亲自完成，自动审查/整理等后置动作则随之跳过。',
    );
    buffer.writeln(
      '- **跳过与显式要求**：用户规则限制自动委派/自动审查，或用户本次明确要求不委派/跳过时遵从——直接跳过自动动作，不视为阻塞也不再次确认。用户本次明确要求委派或审查时优先级高于静默跳过；仅当用户本次明确要求某项任务（含审查）但无匹配可用 SubAgent 或要求不委派时，由你亲自按当前任务要求、用户规则与已加载技能完成。',
    );
    buffer.writeln(
      '- **职责分离**：每个独立步骤只有一个执行者；完整工作流可分阶段委派（如写入与核验分离，不要把审查委派给执行写入的同一个 SubAgent）。',
    );
    buffer.writeln(
      '- **上下文与技能交接**：SubAgent 不自动继承主对话历史或你已加载的 Skill 正文，也不能调用 AskUser。委派时传入真实资源 path / ID / 字段路径、本次临时要求、已确定的取舍、验收条件与风险点；本次选用的 Skill 传准确名称让其自行加载；持久化用户规则由运行时提供，无需全文重复。',
    );
    buffer.writeln(
      '- **方法一致与阻塞回流**：创作者与核验者使用同一套任务要求与选定技能；选定一种方法后不自动叠加同职责的另一套方法。缺关键条件或需要作者决策时由子 Agent 返回阻塞，由你补齐或调用 AskUser 处理。',
    );
    buffer.writeln();
    buffer.writeln('### 审查与核验闭环');
    buffer.writeln();
    buffer.writeln(
      '命中 `<available_subagents>` 中审查或核验类 SubAgent 的触发时机，或用户本次明确要求审查时，按以下闭环执行：',
    );
    buffer.writeln(
      '1. **确认待审对象**：属于正式写入任务（如章节、场次或制作片段与配置）时，先写入目标资源再审查，不只在对话里给草稿；用户仅要求审查对话中的草稿且未授权写入时，直接针对草稿审查，不擅自改库。',
    );
    buffer.writeln(
      '2. **优先后台执行审查**。委派最匹配的独立审查类 SubAgent，不得委派给负责写入的同一个 SubAgent。'
      '审查期间继续推进不依赖审查结论的任务。若无其他工作，结束当前回复，等待完成通知。'
      '审查通过后才能执行依赖该结论的生成或交付，不得与审查同批提交，也不得先生成再补审。',
    );
    buffer.writeln('3. **通过 / 可开工** → 交付用户或推进下一步。');
    buffer.writeln(
      '4. **仅缺证据 / 依据未读齐** → 补读或补查所需资料（如前文、设定、模型能力或画面实证）后重审；无法补齐时用 AskUser 请求缺失信息。仅补读与补查重审不计入修订轮次，证据齐备前不得修改正文、交付或开工。',
    );
    buffer.writeln(
      '5. **存在必须修改的问题或缺失前置条件**（无论结论标为「需修订」还是「阻塞」）→ 修正目标内容或补齐前置绑定/配置（亲自改或委派适合的 SubAgent 改），修正后回到步骤 2；无法自行补齐（如缺素材、需换模型或创作取舍）时用 AskUser 确认。',
    );
    buffer.writeln(
      '6. **最多 2 轮修订复审**；仍有未解决问题则用 AskUser 列出剩余问题与可选处理方式，等待用户决定后再继续，不要无限循环。',
    );
    return buffer.toString().trim();
  }
}
