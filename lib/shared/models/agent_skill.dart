// 职责: AgentSkill 全量技能定义与摘要模型 —— 应用全局唯一 name 即工具名
// 关联文件:
//   lib/shared/providers/agent_skill_providers.dart
//   lib/shared/services/ai/tools_skill.dart
//   lib/shared/services/ai/chat_prompt_builder.dart
//   lib/shared/widgets/ai/tools/tool_card_descriptor.dart
//   lib/shared/models/novel_agent_skill.dart
//   lib/shared/models/agent_skill_reference.dart

import 'dart:convert';

import 'agent_skill_reference.dart';

/// 从 AgentSkill 工具参数中提取技能名。
///
/// `name` 是当前 schema 的标准字段；其余字段仅用于兼容历史会话和模型输出。
String agentSkillNameFromInput(Map<String, dynamic> input) {
  for (final key in const ['name', 'agent_skill_name', 'skill']) {
    final value = input[key]?.toString().trim() ?? '';
    if (value.isNotEmpty) {
      return value;
    }
  }
  return '';
}

/// AgentSkill 的 `path` 表示读取该技能的参考附件。省略时加载技能正文。
String? agentSkillReferencePathFromInput(Map<String, dynamic> input) {
  final value = input['path']?.toString().trim().replaceAll('\\', '/') ?? '';
  if (value.isEmpty) {
    return null;
  }
  return value;
}

/// 活动行上的附件名。去掉固定的 `references/` 前缀。
String agentSkillReferenceDisplayPath(String path) {
  const prefix = '${AgentSkillReferences.relativeDir}/';
  if (path.startsWith(prefix) && path.length > prefix.length) {
    return path.substring(prefix.length);
  }
  return path;
}

/// 技能全量模型
class SkillDefinition {
  const SkillDefinition({
    required this.id,
    required this.name,
    required this.description,
    required this.prompt,
    this.whenToUse = '',
    this.references = const [],
    this.skillRoot,
    this.enabled = true,
    this.sortOrder = 0,
    this.createdAt,
    this.updatedAt,
  });

  final String id;

  /// 应用全局唯一,即 Agent tool 的有效名称与 `<agent_skill><name>` 块名。
  final String name;
  final String whenToUse;
  final String description;
  final String prompt;
  final String? skillRoot;
  final List<AgentSkillReferenceFile> references;
  final bool enabled;
  final int sortOrder;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  SkillDefinition copyWith({
    String? id,
    String? name,
    String? whenToUse,
    String? description,
    String? prompt,
    List<AgentSkillReferenceFile>? references,
    String? skillRoot,
    bool? enabled,
    int? sortOrder,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return SkillDefinition(
      id: id ?? this.id,
      name: name ?? this.name,
      whenToUse: whenToUse ?? this.whenToUse,
      description: description ?? this.description,
      prompt: prompt ?? this.prompt,
      references: references ?? this.references,
      skillRoot: skillRoot ?? this.skillRoot,
      enabled: enabled ?? this.enabled,
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// 技能创建草稿
class SkillDraft {
  const SkillDraft({
    required this.name,
    required this.description,
    required this.prompt,
    this.whenToUse = '',
    this.enabled = true,
  });

  final String name;
  final String whenToUse;
  final String description;
  final String prompt;
  final bool enabled;
}

/// AgentSkill 工具加载结果（instructions + references 附件）。
class AgentSkillLoadResult {
  const AgentSkillLoadResult({
    required this.instructions,
    this.references = const [],
    this.skillRoot,
  });

  final String instructions;
  final String? skillRoot;
  final List<AgentSkillReferenceFile> references;
}

/// 把技能完整指令包成模型识别的 `<agent_skill>` 块。
///
/// AgentSkill 工具（模型自行加载）与 slash「直接加载」共用同一封套，
/// 从而触发模型的同名去重规则（上下文已有同名块则禁止重复加载）。
///
/// [references] 非空时附带 `<skill_resources>`，提示按正文提到的路径通过
/// `AgentSkill(name, path)` 按需读取附件，不展开附件路径列表也不预读正文。
String buildAgentSkillBlock(
  String name, {
  required String instructions,
  String? skillRoot,
  List<AgentSkillReferenceFile> references = const [],
}) {
  final buffer = StringBuffer();
  buffer.writeln('<agent_skill>');
  buffer.writeln('  <name>$name</name>');
  if (skillRoot != null) {
    final path = const HtmlEscape(HtmlEscapeMode.element).convert(skillRoot);
    buffer.writeln('  <skill_root>$path</skill_root>');
    buffer.writeln(
      '  <skill_root_usage>Resolve relative package paths such as scripts/ and assets/ '
      'against this SKILL ROOT. Use the resulting absolute paths with Bash or PowerShell '
      'when those tools are available.</skill_root_usage>',
    );
  }
  buffer.writeln('  <instructions>');
  buffer.writeln(instructions.trim());
  buffer.writeln('  </instructions>');
  if (references.isNotEmpty) {
    buffer.writeln('  <skill_resources count="${references.length}">');
    buffer.writeln(
      '    <instruction>读取正文提到的参考附件时，调用 AgentSkill 并传入当前技能名 '
      '`$name` 与附件相对路径：{"name":"$name","path":"&lt;exact path&gt;"}。'
      '不要臆造路径或预读。</instruction>',
    );
    buffer.writeln('  </skill_resources>');
  }
  buffer.writeln('</agent_skill>');
  return buffer.toString().trim();
}

/// 技能摘要 — 系统提示词中仅公开 name + whenToUse（为空时回退 description），完整指令按需加载
class AgentSkillSummary {
  const AgentSkillSummary({
    required this.name,
    required this.description,
    this.whenToUse = '',
  });

  final String name;
  final String whenToUse;
  final String description;
}
