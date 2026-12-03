// 职责: Skill 工具卡片体 — 展示技能名称；读取参考附件时展示附件路径。
// 关联文件:
//   lib/shared/widgets/ai/tools/tool_card_common.dart
//   lib/shared/models/agent_skill.dart
//   lib/shared/models/ai_message_block.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/tool.json
//   assets/translations/zh-CN/tool.json
import 'package:material_ui/material_ui.dart';

import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:reveric/shared/models/agent_skill.dart';
import 'package:reveric/shared/models/ai_message_block.dart';
import 'tool_card_common.dart';

class SkillToolCardBody extends StatelessWidget {
  const SkillToolCardBody({super.key, required this.block});

  final AiToolCallBlock block;

  @override
  Widget build(BuildContext context) {
    final skillName = agentSkillNameFromInput(block.arguments);
    final referencePath = agentSkillReferencePathFromInput(block.arguments);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AiToolInfoChips(
          items: [
            context.t(
              referencePath == null
                  ? LocaleKeys.toolUsingSkill
                  : LocaleKeys.toolRunAgentSkillsReferenceGet,
            ),
            if (skillName.isNotEmpty) skillName,
            if (referencePath != null)
              agentSkillReferenceDisplayPath(referencePath),
          ],
        ),
      ],
    );
  }
}
