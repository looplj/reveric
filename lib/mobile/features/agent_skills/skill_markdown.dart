// 职责: 移动端技能文档预览及附件链接的阅读弹层。
// 关联文件:
//   lib/mobile/features/agent_skills/catalog_skill_detail_page.dart
//   lib/mobile/features/agent_skills/installed_skill_detail_page.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/widgets/agent_skill/markdown.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
import 'package:material_ui/material_ui.dart';

import '../../../shared/models/agent_skill_reference.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/agent_skill/markdown.dart';
import '../../widgets/sheet.dart';

class MobileSkillMarkdown extends StatelessWidget {
  const MobileSkillMarkdown({
    super.key,
    required this.data,
    required this.references,
    this.path = 'SKILL.md',
  });

  final String data;
  final String path;
  final List<AgentSkillReferenceFile> references;

  @override
  Widget build(BuildContext context) {
    return SkillMarkdown(
      data: data,
      path: path,
      references: references,
      onOpenReference: (file) {
        showMobileSheet<void>(
          context: context,
          wide: true,
          builder: (context) => MobileSheetScaffold(
            header: MobileSheetHeader.closable(
              title: file.path.substring(
                AgentSkillReferences.relativeDirPrefix.length,
              ),
              onClose: () => Navigator.pop(context),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(RevericSpacing.x2l),
              child: MobileSkillMarkdown(
                data: file.content,
                path: file.path,
                references: references,
              ),
            ),
          ),
        );
      },
    );
  }
}
