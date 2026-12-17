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
      slug: 'chronicler',
      name: '编年史者',
      description:
          '小说章节与剧本场次的事实提取、连续性核验和故事状态维护。触发时机：剧本场次正文写入完成后，或需要跨章节/跨场次整理硬事实与维护 story_state 时默认委派（仅规划未写正文时不触发）。委派时只传本次改动的章节或场次路径，以及这些正文造成的状态变化。不要指定 story_state 的栏目、分集记录、台词摘录或处理说明。返回后核对写入的是当前状态。',
      prompt: '',
    ),
    SubAgentSeed(
      slug: 'writer',
      name: '正文写手',
      description:
          '按任务要求完成小说或剧本正文创作与写入，交付实际写入结果和未解决问题。触发时机：独立章节、批量正文撰写或按审稿意见返修大段正文时委派；不要将审查任务委派给写手。',
      prompt: '',
    ),
    SubAgentSeed(
      slug: 'review',
      name: '内容核验',
      description:
          '核验小说与剧本正文的情节逻辑、角色一致性、世界观规则及用户自定义规则符合度。触发时机：小说正文写入目标章节或作为正式章节润色完成后默认委派审查（传章节位置、临时要求与风险点）；返回阻塞则补读后重审，发现问题修正后复审，最多 2 轮。',
      prompt: '',
    ),
    SubAgentSeed(
      slug: 'production_review',
      name: '制片审查',
      description:
          '承担两类独立只读把关：1）开工前审查：核验空间布局锚定、三类衔接与关键帧策略、单段任务熵、定妆与角色音色绑定及提示词逻辑，提示词与配置写入后、提交生成前默认委派并同步等待放行（严禁与同一片段的生成并行提交，也不可先提交再补审）；2）关键帧／成片盲审：关键帧成批产出或视频出片后，独立盲看像素提取客观空间、人物、道具与文字事实，再对照布局基准与前段判通过或打回。传入目标片段／资产路径、基准图及剧本位置；阻塞或打回时修正后复审，最多复审 2 轮。',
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
      description:
          '搜索互联网、读取网页、浏览内部资料，收集背景知识、参考与写作素材。触发时机：需要外部调研、多源资料检索或事实背景查证时委派；引用须可核对。',
      prompt: '',
    ),
  ];
}
