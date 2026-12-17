// 职责: 内置 SubAgent 种子数据
// 关联文件:
//   lib/shared/services/initialization/agent_seeds.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/agent.json
//   assets/translations/zh-CN/agent.json

class SubAgentSeed {
  const SubAgentSeed({
    required this.slug,
    required this.name,
    required this.description,
    required this.prompt,
    this.mode = 'chat',
  });

  final String slug;
  final String name;
  final String description;
  final String prompt;
  final String mode;
}

List<SubAgentSeed> defaultGlobalSubAgentSeeds() {
  return [
    SubAgentSeed(
      slug: 'general',
      name: '通用助手',
      description:
          '独立完成目标和范围明确的通用任务，如整理设定、比较方案或跨资料修改。没有更匹配的专项子智能体时委派，返回结果和需要主对话处理的问题。',
      prompt: '',
    ),
    SubAgentSeed(
      slug: 'chronicler',
      name: '编年史者',
      description:
          '剧本场次正文写入后，或需跨章节、跨场次核对事实并更新 story_state 时，默认委派。仅做规划时跳过。只传改动的章节或场次路径及状态变化。',
      prompt: '',
    ),
    SubAgentSeed(
      slug: 'writer',
      name: '正文写手',
      description: '负责小说和剧本的正文创作与写入。单章创作、批量写作或按审稿意见返修大段正文时委派。',
      prompt: '',
    ),
    SubAgentSeed(
      slug: 'review',
      name: '内容核验',
      description:
          '核验小说和剧本的情节逻辑、角色一致性，以及是否符合世界观和用户规则。小说正文写入目标章节或正式章节润色完成后默认委派。',
      prompt: '',
    ),
    SubAgentSeed(
      slug: 'production_review',
      name: '制片审查',
      description: '图像或视频提示词与配置写入后，默认委派只读审查，通过后再提交生成。关键帧批量生成或视频出片后，委派盲审画面连续性。',
      prompt: '',
    ),
    SubAgentSeed(
      slug: 'style_polish',
      name: '文风润色',
      description: '提升文笔流畅度、节奏和画面感，不改变剧情事实与 POV。触发时机：较大范围的正文文风打磨或润色任务时委派。',
      prompt: '',
    ),
    SubAgentSeed(
      slug: 'plot_architect',
      name: '剧情架构师',
      description: '分析剧情结构、伏笔布局和高潮设计。当需要规划或评估故事架构时可委派。',
      prompt: '',
      mode: 'council',
    ),
    SubAgentSeed(
      slug: 'character_analyst',
      name: '角色分析师',
      description: '分析角色动机、成长弧线和人际关系。当需要深入检查角色一致性时使用。',
      prompt: '',
      mode: 'council',
    ),
    SubAgentSeed(
      slug: 'world_builder',
      name: '世界观构建师',
      description: '维护世界观一致性，补充设定细节。当需要检查设定连贯性或扩写世界观时使用。',
      prompt: '',
      mode: 'council',
    ),
    SubAgentSeed(
      slug: 'pacing_expert',
      name: '叙事节奏师',
      description: '评估叙事节奏和紧张感平衡。当需要分析章节节奏或场景流转时使用。',
      prompt: '',
      mode: 'council',
    ),
    SubAgentSeed(
      slug: 'conflict_designer',
      name: '冲突设计师',
      description: '设计冲突与对抗以增强故事张力。当需要构建或评估戏剧张力时使用。',
      prompt: '',
      mode: 'council',
    ),
    SubAgentSeed(
      slug: 'theme_guardian',
      name: '主题守护者',
      description: '确保故事主题贯穿始终。当需要检查各章节和角色弧线的主题一致性时使用。',
      prompt: '',
      mode: 'council',
    ),
    SubAgentSeed(
      slug: 'explorer',
      name: '资料收集',
      description: '检索网页和内部资料，收集背景知识与写作素材。需要外部调研、多源检索或事实查证时委派。',
      prompt: '',
    ),
  ];
}
