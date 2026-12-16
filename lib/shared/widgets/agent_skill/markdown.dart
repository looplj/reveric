// 职责: 渲染只读技能文档，按当前文档的相对路径打开同一技能包中的附件。
// 关联文件:
//   lib/shared/models/agent_skill_reference.dart
//   lib/shared/widgets/ai/markdown_text.dart
//   lib/shared/widgets/ai/markdown_code_block.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/file-access.md
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/agent_skill_reference.dart';
import '../../theme/theme.dart';
import '../ai/markdown_code_block.dart';
import '../ai/markdown_text.dart';

class SkillMarkdown extends StatelessWidget {
  const SkillMarkdown({
    super.key,
    required this.data,
    required this.references,
    required this.onOpenReference,
    this.path = 'SKILL.md',
  });

  final String data;
  final String path;
  final List<AgentSkillReferenceFile> references;
  final ValueChanged<AgentSkillReferenceFile> onOpenReference;

  void _openLink(String url, String _) {
    final link = Uri.tryParse(url);
    if (link == null ||
        link.hasScheme ||
        link.hasAuthority ||
        link.hasAbsolutePath ||
        link.path.isEmpty) {
      return;
    }
    // 仅匹配内存中的附件，不把 Markdown 链接当作本机文件路径。
    final target = Uri(path: path).resolveUri(link).path;
    for (final file in references) {
      if (file.path != path && Uri(path: file.path).path == target) {
        onOpenReference(file);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = RevericTheme.typographyOf(
      context,
    ).uiSmall.copyWith(color: RevericTheme.colorsOf(context).textSecondary);
    if (!path.toLowerCase().endsWith('.md')) {
      return SelectionArea(child: Text(data, style: style));
    }
    return SelectionArea(
      child: GptMarkdownTheme(
        gptThemeData: AiMarkdownText.buildMarkdownTheme(context, style),
        child: GptMarkdown(
          data.trim(),
          textDirection: Directionality.of(context),
          style: style,
          codeBuilder: buildMarkdownCodeBlock,
          imageBuilder: (_, _, _, _) => const SizedBox.shrink(),
          onLinkTap: _openLink,
        ),
      ),
    );
  }
}
