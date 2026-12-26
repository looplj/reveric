// 职责: 展示 MCP 服务来源、执行状态和返回内容。
// 关联文件:
//   lib/shared/models/ai_message_block.dart
//   lib/shared/widgets/ai/tools/tool_detail_body.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/tool.json
//   assets/translations/zh-CN/tool.json
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import '../../../models/ai_message_block.dart';
import '../../../localization/app_localization.dart';
import '../../../localization/locale_keys.dart';
import '../../../theme/theme.dart';
import 'tool_card_common.dart';

class McpToolCardBody extends StatelessWidget {
  const McpToolCardBody({super.key, required this.block});
  final AiToolCallBlock block;
  @override
  Widget build(BuildContext context) {
    final result = block.result;
    final typo = RevericTheme.typographyOf(context);
    final progress = result?['mcp_progress'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (block.status == AiToolCallStatus.running && progress is Map)
          Text(
            '${progress['progress']}${progress['total'] == null ? '' : ' / ${progress['total']}'}${progress['message'] == null ? '' : ' · ${progress['message']}'}',
            style: typo.ui,
          ),
        if (block.mcpServer != null)
          Text(block.mcpServer!, style: typo.uiSemibold),
        if (result?['executionState'] == 'unknown')
          Text(context.t(LocaleKeys.settingsMcpUnknown), style: typo.ui),
        if (result?['ok'] == false && result?['executionState'] != 'unknown')
          Text(context.t(LocaleKeys.settingsMcpError), style: typo.ui),
        if (result?['executionState'] is String) ..._previews(context, result!),
        if (result != null &&
            !result.containsKey('executionState') &&
            !result.containsKey('mcp_progress') &&
            result['ok'] != false)
          AiToolPreviewBlock(
            label: context.t(LocaleKeys.toolPreview),
            text: jsonEncode(result),
            maxLines: 8,
            monospace: true,
          ),
      ],
    );
  }

  Iterable<Widget> _previews(
    BuildContext context,
    Map<String, dynamic> result,
  ) sync* {
    final content = result['content'];
    final text = result['ok'] != false && content is String ? content : '';
    final structured = result['structuredContent'];
    Widget preview(String value, {bool monospace = false}) =>
        AiToolPreviewBlock(
          label: context.t(LocaleKeys.toolPreview),
          text: value,
          maxLines: 8,
          monospace: monospace,
        );
    if (result['ok'] != false && text.isEmpty && structured != null) {
      yield preview(jsonEncode(structured), monospace: true);
    }
    var start = 0;
    if (result['attachments'] case final List attachments) {
      for (final item in attachments) {
        // Codemode 的子调用预览只保留图片元数据。
        if (item case {'type': 'image', 'data': final String data}) {
          final offset = item['textOffset'];
          final end = offset is int
              ? offset.clamp(start, text.length)
              : text.length;
          if (end > start) {
            yield preview(text.substring(start, end));
            start = text.startsWith('\n', end) ? end + 1 : end;
          }
          yield _imagePreview(context, data);
        }
      }
    }
    if (start < text.length) {
      yield preview(text.substring(start));
    }
  }

  Widget _imagePreview(BuildContext context, String data) {
    final unavailable = Text(
      context.t(LocaleKeys.aiAttachmentUnavailable),
      style: RevericTheme.typographyOf(context).ui,
    );
    try {
      return Padding(
        padding: const EdgeInsets.only(top: RevericSpacing.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxHeight: RevericSizes.mediaPreviewMaxHeight,
          ),
          child: Image.memory(
            base64Decode(data),
            fit: BoxFit.contain,
            cacheHeight: RevericSizes.mediaPreviewMaxHeight.toInt(),
            semanticLabel: context.t(LocaleKeys.toolPreview),
            errorBuilder: (_, _, _) => unavailable,
          ),
        ),
      );
    } on FormatException {
      return unavailable;
    }
  }
}
