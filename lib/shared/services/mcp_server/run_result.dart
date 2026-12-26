// 职责: 将 Run 已校验的会话附件转成 MCP 图像和音频，保留原始 JSON 回执。
// 关联文件:
//   lib/shared/services/mcp_server/tool_bridge.dart
//   lib/shared/services/ai/files/attachments.dart
//   lib/shared/agent/tool_result.dart
import 'dart:convert';

import 'package:mcp_dart/mcp_dart.dart' as sdk;

import '../../agent/message.dart';
import '../../agent/tool_result.dart';
import '../ai/files/attachments.dart';
import '../ai/tool_error_normalize.dart';

Future<sdk.CallToolResult> mcpRunResult(Map<String, dynamic> result) async {
  final media = <sdk.Content>[];
  final payload = fileContentPayload(result);
  if (toolResultIsSuccess(result) && payload != null) {
    // executeTool 已通过 prepareToolResult 加载并校验副本。不能按普通 JSON
    // 里的文件名再次读盘，也不重复发送附件中的元数据文本。
    if (result is StructuredToolResult) {
      for (final block in result.content) {
        if (block is ImageBlock) {
          media.add(
            sdk.ImageContent(data: block.data, mimeType: block.mimeType),
          );
        } else if (block is AudioBlock) {
          media.add(
            sdk.AudioContent(data: block.data, mimeType: block.mimeType),
          );
        }
      }
    }
    final expected = (payload['attachments'] as List? ?? const [])
        .whereType<Map>()
        .where((item) => item['type'] == 'image' || item['type'] == 'audio')
        .length;
    if (expected != media.length) {
      result = {
        ...result,
        'ok': false,
        'error_code': 'unavailable',
        'error': 'One or more media attachments could not be loaded.',
      };
    }
  }
  return sdk.CallToolResult(
    structuredContent: result,
    content: [
      sdk.TextContent(text: jsonEncode(result)),
      ...media,
    ],
    isError: !toolResultIsSuccess(result),
  );
}
