// 职责: 为主对话与圆桌按作品类型装配可用技能摘要和按需加载器。
// 关联文件:
//   lib/shared/services/ai/chat_turn_runner.dart
//   lib/shared/services/ai/mode_run_resources.dart
//   lib/shared/providers/novel_agent_skill_providers.dart
//   lib/shared/services/bundled_control_skills.dart
import 'package:flutter/services.dart' show rootBundle;
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../logger/app_logger.dart';
import '../../models/agent_skill.dart';
import '../../models/novel_agent_skill.dart';
import '../../providers/novel_agent_skill_providers.dart';
import '../bundled_control_skills.dart';

final _log = AppLogger.forModule('AgentSkillContext');

class AgentSkillContext {
  const AgentSkillContext({required this.summaries, required this.loader});

  static const empty = AgentSkillContext(
    summaries: <AgentSkillSummary>[],
    loader: null,
  );

  final List<AgentSkillSummary> summaries;
  final Future<AgentSkillLoadResult?> Function(String name)? loader;

  static Future<AgentSkillContext> load(
    ProviderContainer container,
    String contentKind, {
    bool forParticipant = false,
  }) async {
    // 所有已安装的同名技能（包括停用或阻塞的技能）都优先于内置默认值。
    final List<NovelAgentSkillModel> skills;
    try {
      skills = await container.read(installedAgentSkillsProvider.future);
    } catch (e) {
      _log.error('Failed to load skills', error: e);
      return AgentSkillContext.empty;
    }

    final excludedNames = <String>{
      for (final skill in skills) skill.name,
      if (forParticipant) ...participantHiddenSkillNames,
    };
    final bundled = await const BundledControlSkillsLoader().loadSummaries(
      rootBundle,
      contentKind: contentKind,
      excludedNames: excludedNames,
    );

    Future<AgentSkillLoadResult?> loader(String name) async {
      final skill = await container
          .read(installedAgentSkillsProvider.notifier)
          .readPackageByName(name, forExecution: true);
      if (skill != null) {
        if (!skill.isExecutable) {
          return null;
        }
        return AgentSkillLoadResult(
          instructions: skill.prompt,
          skillRoot: skill.skillRoot,
          references: skill.references,
        );
      }
      final entry = await const BundledControlSkillsLoader().findByCallName(
        rootBundle,
        name,
        contentKind: contentKind,
      );
      if (entry == null) {
        return null;
      }
      return AgentSkillLoadResult(
        instructions: entry.prompt,
        references: entry.references,
      );
    }

    return AgentSkillContext(
      summaries: List.unmodifiable([
        for (final skill in skills)
          if (skill.isExecutable &&
              (!forParticipant ||
                  !participantHiddenSkillNames.contains(skill.name)))
            AgentSkillSummary(
              name: skill.name,
              whenToUse: skill.whenToUse,
              description: skill.description,
            ),
        ...bundled,
      ]),
      loader: loader,
    );
  }
}
