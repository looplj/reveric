// 职责: 稳定功能标识符枚举 — 用于 feature 元数据映射与发现横幅
// 关联文件:
//   lib/shared/heuristic/feature_metadata.dart
// 遵循的 Rules:
//   .agents/rules/form.md

/// 功能标识符 — 用于 feature usage 追踪、场景启发式判断、发现推荐。
///
/// 枚举值使用 snake_case，因为代表功能分类（非表单字段）。
enum FeatureId {
  overview,
  chapters,
  novel_description,
  outlines,
  characters,
  worldbuilding,
  maps,
  materials,
  foreshadowings,
  factions,
  creatures,
  items,
  skills,
  entity_graph,
  ai_chat,
  ai_council,
  ai_monologue,
  ai_theater,
  ai_roleplay,
  ai_cover_studio,
  ai_style_polish,
  ai_review,
  agent_profile,
  sub_agent,
}

extension FeatureIdX on FeatureId {
  String get storageKey => name;

  static FeatureId? fromStorageKey(String key) {
    for (final f in FeatureId.values) {
      if (f.name == key) return f;
    }
    return null;
  }
}
