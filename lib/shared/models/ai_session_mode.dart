// 职责: AI 会话模式权限模型，负责定义各模式可用工具与提示说明。
// 关联文件:
//   lib/shared/services/ai/tools.dart
//   lib/shared/services/ai/chat.dart

import '../services/ai/builtin_agent_tools.dart';

enum AiSessionMode {
  chat('chat'),
  council('council'),
  monologue('monologue'),
  theater('theater'),
  roleplay('roleplay');

  const AiSessionMode(this.value);

  final String value;

  static AiSessionMode fromString(String value) => switch (value) {
    'council' => council,
    'monologue' => monologue,
    'theater' => theater,
    'roleplay' => roleplay,
    'chat' => chat,
    _ => chat,
  };

  bool get isChat => this == chat;
  bool get isCouncil => this == council;
  bool get isSpecialMode =>
      this == council ||
      this == monologue ||
      this == theater ||
      this == roleplay;

  bool canUseTool(String toolName) => switch (this) {
    chat => true,
    council when toolName == 'AgentSkill' => true,
    council ||
    monologue ||
    theater ||
    roleplay => !builtinSpecialModeDisabledToolNames.contains(toolName),
  };
}
