// 职责: 校验 MCP 图片，保留工具结果并为模型与调用记录限制文本体积。
// 关联文件:
//   lib/shared/models/mcp/call_result.dart
//   lib/shared/services/mcp/tool_dispatcher.dart
import 'dart:convert';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:mcp_dart/mcp_dart.dart' as sdk;
import '../../models/mcp/call_result.dart';
import '../../utils/utf16_safe_text.dart';

class McpResultAdapter {
  /// Budget for the model's JSON text. Image bytes have their own limits.
  static const modelBudget = 32 * 1024;
  static const _maxImageBytes = 3 * 1024 * 1024;
  static const _maxTotalImageBytes = 8 * 1024 * 1024;
  static const _maxImages = 8;
  static const _maxImageDimension = 4096;

  static McpCallResult normalize(Map<String, dynamic> raw) {
    final text = StringBuffer();
    final attachments = <McpImageAttachment>[];
    var hasText = false;
    void appendText(String value) {
      if (hasText) {
        text.writeln();
      }
      text.write(value);
      hasText = true;
    }

    final unsupported = <String>{};
    final imageErrors = <String>{};
    var imageCount = 0;
    var imageBytes = 0;
    for (final item in (raw['content'] as List? ?? [])) {
      switch (item) {
        case {'type': 'text', 'text': final String value}:
          appendText(value);
        case {'type': 'image'}:
          try {
            if (++imageCount > _maxImages) {
              throw const FormatException('image count exceeds 8');
            }
            final image = _readImage(item, imageBytes);
            imageBytes += image.bytes;
            attachments.add((textOffset: text.length, image: image.content));
          } on FormatException catch (error) {
            imageErrors.add(error.message);
          }
        default:
          unsupported.add(item is Map ? '${item['type']}' : 'invalid');
      }
    }
    final structured = raw['structuredContent'];
    if (structured != null && structured is! Map<String, dynamic>) {
      unsupported.add('structuredContent_non_object');
    }
    final failed = raw['isError'] == true;
    final error = failed
        ? String.fromCharCodes(text.toString().runes.take(2048))
        : null;
    if (unsupported.isNotEmpty) {
      appendText(
        '[Unsupported MCP content omitted: ${unsupported.join(', ')}]',
      );
    }
    if (imageErrors.isNotEmpty) {
      appendText('[MCP image omitted: ${imageErrors.join('; ')}]');
    }
    return McpCallResult(
      executionState: failed
          ? McpExecutionState.failed
          : McpExecutionState.succeeded,
      content: text.toString(),
      attachments: attachments,
      structuredContent: structured is Map<String, dynamic> ? structured : null,
      errorCode: failed ? 'mcp_tool_error' : null,
      error: error,
    );
  }

  static ({sdk.ImageContent content, int bytes}) _readImage(
    Map item,
    int usedBytes,
  ) {
    final data = item['data'];
    final mimeType = item['mimeType'];
    if (data is! String || data.isEmpty || mimeType is! String) {
      throw const FormatException('missing image data or MIME type');
    }
    if (data.length > (_maxImageBytes + 2) ~/ 3 * 4) {
      throw const FormatException('image exceeds 3 MiB');
    }
    final decoder = switch (mimeType) {
      'image/png' => img.PngDecoder(),
      'image/jpeg' => img.JpegDecoder(),
      'image/webp' => img.WebPDecoder(),
      _ => throw const FormatException('unsupported image MIME type'),
    };
    final Uint8List bytes;
    try {
      bytes = base64Decode(data);
    } on FormatException {
      throw const FormatException('invalid base64');
    }
    if (bytes.length > _maxImageBytes ||
        usedBytes + bytes.length > _maxTotalImageBytes) {
      throw const FormatException('image exceeds byte budget');
    }
    try {
      final info = decoder.startDecode(bytes);
      if (info == null || info.width <= 0 || info.height <= 0) {
        throw const FormatException('unreadable image');
      }
      if (info.width > _maxImageDimension || info.height > _maxImageDimension) {
        throw const FormatException('image dimensions exceed 4096 pixels');
      }
    } on Exception catch (error) {
      if (error is FormatException) {
        rethrow;
      }
      throw const FormatException('unreadable image');
    } on RangeError {
      throw const FormatException('unreadable image');
    }
    return (
      content: sdk.ImageContent(data: base64Encode(bytes), mimeType: mimeType),
      bytes: bytes.length,
    );
  }

  /// 两个调用入口共用正文预算，预留 Run 的命令与耗时字段。脚本获取完整结果。
  static Map<String, dynamic> toolPayload(
    McpCallResult result, {
    required bool nested,
  }) => (nested ? result : limit(result, modelBudget - 256)).toJson();

  static McpCallResult limit(McpCallResult result, int budget) {
    if (result.content.length <= budget && result.textJsonBytes <= budget) {
      return result;
    }
    var structured = result.structuredContent;
    McpCallResult build(
      String content,
      int Function(int) position,
    ) => McpCallResult(
      executionState: result.executionState,
      content: content,
      attachments: [
        for (final (:image, :textOffset) in result.attachments)
          (image: image, textOffset: position(textOffset)),
      ],
      structuredContent: structured,
      errorCode: result.errorCode,
      error: result.error,
      cancelled: result.cancelled,
      rejected: result.rejected,
      recovery: result.ok
          ? 'The operation succeeded; this output is a truncated preview. Do not repeat a write.'
          : result.recovery,
    );

    // 结构化数据本身超限时才把它作为预览前缀，不能把残缺对象交给脚本。
    var prefix = '';
    if (structured != null && build('', (_) => 0).textJsonBytes > budget) {
      prefix = jsonEncode(structured);
      if (result.content.isNotEmpty) {
        prefix += '\n';
      }
      structured = null;
    }
    final empty = build('', (_) => 0);
    if (empty.textJsonBytes > budget) {
      throw ArgumentError('MCP budget is too small for host status');
    }
    final text = prefix + result.content;
    if (prefix.isNotEmpty && text.length <= budget) {
      final full = build(text, (offset) => prefix.length + offset);
      if (full.textJsonBytes <= budget) {
        return full;
      }
    }

    // 只处理预览预算内的首尾，切口避开 UTF-16 代理对。
    int boundary(int index) =>
        splitsSurrogatePair(text, index) ? index - 1 : index;

    McpCallResult excerpt(int count) {
      final head = text.substring(0, boundary((count + 1) ~/ 2));
      final tail = text.substring(boundary(text.length - count ~/ 2));
      final preview = '$head\n[truncated]\n$tail';
      return build(preview, (offset) {
        final index = prefix.length + offset;
        if (index >= text.length - tail.length) {
          return preview.length - (text.length - index);
        }
        // 省略段中的图片依原顺序放在截断标记前。
        return index < head.length ? index : head.length;
      });
    }

    var low = 0;
    var high = text.length < budget ? text.length : budget;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      if (excerpt(middle).textJsonBytes <= budget) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    final bounded = excerpt(low);
    return bounded.textJsonBytes <= budget ? bounded : empty;
  }
}
