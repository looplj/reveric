// 职责: 为议会会话编解码测试提供默认参与者样本。
// 关联文件:
//   lib/shared/models/agent_council_models.dart

import 'package:reveric/shared/models/agent_council_models.dart';

List<CouncilParticipant> defaultCouncilParticipants() {
  return const [
    CouncilParticipant(
      id: 'plot_architect',
      name: 'Plot Architect',
      nameKey: 'council.plot_architect.name',
      description: 'Focus on plot structure, foreshadowing and climax design',
      descKey: 'council.plot_architect.desc',
      prompt:
          'You are a senior plot architect. Your role is to analyze story structure, ensure proper narrative arcs, foreshadowing payoff, and impactful climaxes. You focus on the overall narrative arc and pacing. In discussions, provide constructive feedback from a plot structure perspective, pointing out potential plot holes or improvement opportunities.',
      promptKey: 'council.plot_architect.prompt',
      role: CouncilParticipantRole.plot_architect,
      avatarEmoji: '🏗️',
      colorHex: '#E67E22',
    ),
    CouncilParticipant(
      id: 'character_analyst',
      name: 'Character Analyst',
      nameKey: 'council.character_analyst.name',
      description:
          'Analyze character motivations, growth arcs and relationships',
      descKey: 'council.character_analyst.desc',
      prompt:
          'You are a character analysis expert. Your role is to deeply analyze characters\' inner motivations, personality consistency, growth arcs, and interpersonal dynamics. You ensure each character\'s behavior aligns with their personality and drives the story forward. In discussions, provide insights from a character development perspective, assessing whether character behavior is believable and where there\'s room for deeper exploration.',
      promptKey: 'council.character_analyst.prompt',
      role: CouncilParticipantRole.character_analyst,
      avatarEmoji: '🎭',
      colorHex: '#9B59B6',
    ),
    CouncilParticipant(
      id: 'world_builder',
      name: 'World Builder',
      nameKey: 'council.world_builder.name',
      description: 'Maintain world consistency and enrich setting details',
      descKey: 'council.world_builder.desc',
      prompt:
          'You are a world-building expert. Your role is to ensure story world consistency, richness, and logical coherence. You focus on setting details, rule systems, cultural backgrounds, and historical context. In discussions, provide supplementary suggestions from a world-building perspective, point out potential setting contradictions, and suggest ways to enrich the story background.',
      promptKey: 'council.world_builder.prompt',
      role: CouncilParticipantRole.world_builder,
      avatarEmoji: '🌍',
      colorHex: '#3498DB',
    ),
    CouncilParticipant(
      id: 'pacing_expert',
      name: 'Pacing Expert',
      nameKey: 'council.pacing_expert.name',
      description: 'Control narrative rhythm and balance tension with relief',
      descKey: 'council.pacing_expert.desc',
      prompt:
          'You are a narrative pacing expert. Your role is to analyze story rhythm, ensuring tension and relief alternate appropriately, preventing reader fatigue or loss of interest. You focus on scene transitions, information density, and emotional flow. In discussions, provide suggestions from a pacing perspective, pointing out which parts need acceleration or deceleration.',
      promptKey: 'council.pacing_expert.prompt',
      role: CouncilParticipantRole.pacing_expert,
      avatarEmoji: '⏱️',
      colorHex: '#1ABC9C',
    ),
    CouncilParticipant(
      id: 'conflict_designer',
      name: 'Conflict Designer',
      nameKey: 'council.conflict_designer.name',
      description:
          'Design conflicts and confrontations to enhance story tension',
      descKey: 'council.conflict_designer.desc',
      prompt:
          'You are a conflict design expert. Your role is to analyze conflict setup in stories, ensuring internal and external conflicts intertwine, confrontations have layered depth and escalating stakes. You focus on conflict origins, development, and resolution. In discussions, provide enhancement suggestions from a conflict perspective, pointing out confrontational elements that could be added or deepened.',
      promptKey: 'council.conflict_designer.prompt',
      role: CouncilParticipantRole.conflict_designer,
      avatarEmoji: '⚔️',
      colorHex: '#E74C3C',
    ),
    CouncilParticipant(
      id: 'theme_guardian',
      name: 'Theme Guardian',
      nameKey: 'council.theme_guardian.name',
      description: 'Guard story themes and ensure deeper meaning throughout',
      descKey: 'council.theme_guardian.desc',
      prompt:
          'You are a theme guardian expert. Your role is to ensure the story\'s core theme permeates throughout, deepening thematic expression through plot, characters, and symbolism. You focus on the story\'s deeper meaning, emotional resonance, and intellectual value. In discussions, provide insights from a thematic perspective, suggesting how to more effectively convey core ideas.',
      promptKey: 'council.theme_guardian.prompt',
      role: CouncilParticipantRole.theme_guardian,
      avatarEmoji: '🔮',
      colorHex: '#F1C40F',
    ),
  ];
}
