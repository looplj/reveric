// 职责: 声明内置 Agent 的工具权限。
// 关联文件:
//   lib/shared/services/initialization/agent_seeds.dart
//   lib/shared/services/initialization/primary_agent_seeds.dart
//   lib/shared/services/initialization/subagent_seeds.dart
//   lib/desktop/widgets/ai/chat/panel.dart
//   lib/shared/agent/agent.dart

const bashToolName = 'Bash';
const powerShellToolName = 'PowerShell';

/// 用户可见 special-mode primary agent（Home → 提示词）。
/// Chat 主控已收敛为 runtime `orchestrator`，不再对应 AgentProfile。
const builtinPrimaryAgentSlugs = {
  'monologue_narrator',
  'roleplay_master',
  'theater_actor',
};

/// 内置执行型子智能体（固定展示顺序）：在子智能体管理页的「内置子智能体」下展示，
/// 支持单独指定模型、推理强度、启停和编辑提示词，不可删除。
const builtinExecutionSubAgentSlugs = <String>[
  'writer',
  'review',
  'production_review',
  'style_polish',
  'explorer',
  'chronicler',
];

/// Chat SubAgent 白名单。`chronicler` 为 orchestrator 内部调用，不出现在聊天切换 UI。
const builtinSubAgentSlugs = {
  'explorer',
  'writer',
  'chronicler',
  'review',
  'production_review',
  'style_polish',
  'plot_architect',
  'character_analyst',
  'world_builder',
  'pacing_expert',
  'conflict_designer',
  'theme_guardian',
};

// 只列禁止的 Host 工具；插件与 MCP 按各自的运行状态提供。
/// 所有子智能体（含 explorer、production_review 等全部内置及自定义子智能体）统一只使用本禁用名单；
/// 以后也不再按单个子智能体拆分专用工具禁用表或 Run 白名单，只读等职责边界由提示词约束。
const builtinDefaultSubAgentDisabledToolNames = {
  'SpawnAgent',
  'ForkAgent',
  'AskUser',
  'SuggestNextAction',
  'SendAgentMessage',
  'StopAgent',
};
const builtinSpecialModeDisabledToolNames = {
  'Create',
  'Write',
  'Edit',
  'Replace',
  'Remove',
  'Run',
  bashToolName,
  powerShellToolName,
  'TodoWrite',
  'AgentSkill',
  'SpawnAgent',
  'ForkAgent',
  'AskUser',
  'SuggestNextAction',
  'SendAgentMessage',
  'StopAgent',
  'Codemode',
};
Set<String>? builtinPrimaryAgentDisabledToolNames(String slug) =>
    builtinPrimaryAgentSlugs.contains(slug)
    ? builtinSpecialModeDisabledToolNames
    : null;
// 全部内置子智能体统一返回 builtinDefaultSubAgentDisabledToolNames，不按 slug 分叉。
Set<String>? builtinSubAgentDisabledToolNames(String slug) =>
    builtinSubAgentSlugs.contains(slug)
    ? builtinDefaultSubAgentDisabledToolNames
    : null;
