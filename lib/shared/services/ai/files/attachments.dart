// 职责: 转换命令文件结果的展示路径，并按持久化副本引用加载模型内容。
// 关联文件:
//   lib/shared/agent/message.dart
//   lib/shared/agent/tool_result.dart
//   lib/shared/services/ai/files/session_files.dart
//   lib/shared/services/ai/agent_message_mapping.dart
//   lib/shared/utils/storage_paths.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../../production/audio_inspection.dart';
import 'package:path/path.dart' as p;
import 'package:image/image.dart' as img;
import '../../../agent/message.dart';
import '../../../agent/tool_result.dart';
import '../../../utils/storage_paths.dart';
import 'session_files.dart';

const maxAttachmentBytes = 3 * 1024 * 1024;
const maxAttachmentTotalBytes = 8 * 1024 * 1024;

/// Command paths are reusable within a work; snapshots retain application-root
/// references for chat replay, branch copies and backup collection.
Map<String, dynamic> commandFileResult(
  Map<String, dynamic> payload,
  SessionFiles files,
) {
  final id = files.novelId;
  if (id == null || id.isEmpty || id == 'shared') {
    throw const FormatException('File command results require a current work.');
  }
  final workspace = RevericPaths.fileWorkspaceDirectory(id);
  final absoluteWorkspace = p.join(files.root, workspace);
  String reference(String path) {
    if (p.posix.isWithin(workspace, path)) {
      return p.posix.relative(path, from: workspace);
    }
    if (p.isAbsolute(path) && p.isWithin(absoluteWorkspace, path)) {
      return p.posix.joinAll(
        p.split(p.relative(path, from: absoluteWorkspace)),
      );
    }
    return path;
  }

  Map<String, dynamic> item(Map<String, dynamic> value) {
    final result = Map<String, dynamic>.of(value);
    final stored = value['file_path'];
    if (stored is String) {
      result['file_path'] = reference(stored);
      if (SessionFiles.isSessionPath(stored)) {
        result.putIfAbsent('snapshot_path', () => stored);
      }
    }
    for (final key in ['source_file_path', 'result_file_path']) {
      if (value[key] case final String path) {
        result[key] = reference(path);
      }
    }
    return result;
  }

  final result = item(payload);
  for (final key in ['content', 'files']) {
    if (payload[key] case final List values) {
      result[key] = values.map((value) {
        if (value is! Map<String, dynamic>) {
          return value;
        }
        final converted = item(value);
        // FileReader emits one JSON metadata text block alongside its content.
        // Convert only that envelope, never paths mentioned in file text.
        if (key == 'content' &&
            payload['content_format'] == 'session_files_v1' &&
            payload['kind'] != null &&
            value['type'] == 'text' &&
            value['text'] is String) {
          final metadata = jsonDecode(value['text'] as String);
          if (metadata is Map<String, dynamic> &&
              metadata['file_path'] == payload['file_path'] &&
              metadata['kind'] == payload['kind']) {
            converted['text'] = jsonEncode(item(metadata));
          }
        }
        return converted;
      }).toList();
    }
  }
  if (payload['result'] case final Map<String, dynamic> nested) {
    result['result'] = commandFileResult(nested, files);
  }
  return result;
}

/// Only the explicitly versioned file-result contract contains model content.
/// Other tools may use a field called content with unrelated business meaning.
Map<String, dynamic>? fileContentPayload(Map<String, dynamic> payload) {
  // A cancel receipt preserves the original result for status reporting.
  // Never reattach its files on delivery or when restoring chat history.
  if (payload['run_id'] is String && payload['accepted'] is bool) {
    return null;
  }
  if (payload['content_format'] == 'session_files_v1') {
    return payload;
  }
  final result = payload['result'];
  if (result is Map<String, dynamic>) {
    return fileContentPayload(result);
  }
  return null;
}

/// File closure is separate from multimodal hydration. Media delivery results
/// explicitly reference session snapshots without supplying model image blocks.
Iterable<String> resultFilePaths(Map<String, dynamic> payload) sync* {
  if (payload['content_format'] == 'session_files_v1') {
    final snapshot = payload['snapshot_path'] ?? payload['file_path'];
    if (snapshot is String) {
      yield snapshot;
    }
    for (final item in payload['content'] as List? ?? const []) {
      if (item is Map &&
          (item['type'] == 'image' || item['type'] == 'audio') &&
          (item['snapshot_path'] ?? item['file_path']) is String) {
        yield (item['snapshot_path'] ?? item['file_path']) as String;
      }
    }
  }
  if (payload['content_format'] == 'session_files_v1' ||
      payload['ok'] is bool) {
    for (final file
        in payload['files'] is List ? payload['files'] as List : const []) {
      if (file is Map &&
          file['snapshot_path'] is String &&
          (payload['content_format'] == 'session_files_v1' ||
              (file['delivered'] is bool &&
                  file['file_path'] is String &&
                  SessionFiles.isSessionPath(
                    file['snapshot_path'] as String,
                  )))) {
        yield file['snapshot_path'] as String;
      }
    }
  }
  final result = payload['result'];
  if (result is Map<String, dynamic>) {
    yield* resultFilePaths(result);
  }
}

/// Both the composer and listen_audio archive canonical PCM WAV snapshots.
/// Read the duration from the actual samples, including after backup and fork.
Future<AudioBlock> readAudioSnapshot(File file) async {
  const bytesPerSecond = audioPreviewRate * audioPreviewFrameBytes;
  const maximum = 44 + audioListenMaxSeconds * bytesPerSecond;
  if (await file.length() > maximum) {
    throw const FormatException('Audio snapshot exceeds limits');
  }
  final bytes = await file.readAsBytes();
  final header = ByteData.sublistView(bytes);
  final size = bytes.length - 44;
  if (size <= 0 ||
      bytes.length > maximum ||
      size % audioPreviewFrameBytes != 0 ||
      String.fromCharCodes(bytes, 0, 4) != 'RIFF' ||
      header.getUint32(4, Endian.little) != bytes.length - 8 ||
      String.fromCharCodes(bytes, 8, 16) != 'WAVEfmt ' ||
      header.getUint32(16, Endian.little) != 16 ||
      header.getUint16(20, Endian.little) != 1 ||
      header.getUint16(22, Endian.little) != 2 ||
      header.getUint32(24, Endian.little) != audioPreviewRate ||
      header.getUint32(28, Endian.little) != bytesPerSecond ||
      header.getUint16(32, Endian.little) != audioPreviewFrameBytes ||
      header.getUint16(34, Endian.little) != 16 ||
      String.fromCharCodes(bytes, 36, 40) != 'data' ||
      header.getUint32(40, Endian.little) != size) {
    throw const FormatException('Invalid audio snapshot');
  }
  return AudioBlock(
    data: base64Encode(bytes),
    mimeType: 'audio/wav',
    durationMs: (size * 1000 / bytesPerSecond).ceil(),
  );
}

bool isToolMediaBlock(MessageBlock block) =>
    block is ImageBlock || block is AudioBlock;

Future<List<MessageBlock>> assembleToolResultContent(
  Map<String, dynamic> payload, {
  String? root,
  bool strictAudio = false,
}) async {
  final mcpContent = _assembleMcpToolResult(payload);
  if (mcpContent != null) {
    return mcpContent;
  }
  final result = fileContentPayload(payload);
  if (result == null) {
    return [TextBlock(jsonEncode(payload))];
  }
  final blocks = <MessageBlock>[TextBlock(jsonEncode(payload))];
  final files = SessionFiles(root: root);
  var total = 0;
  for (final item in result['content'] as List? ?? const []) {
    if (item is! Map) {
      continue;
    }
    if (item['type'] == 'text' && item['text'] is String) {
      blocks.add(TextBlock(item['text'] as String));
    } else if (item['type'] == 'audio') {
      final path = item['snapshot_path'] ?? item['file_path'];
      try {
        if (path is! String ||
            !SessionFiles.isSessionPath(path) ||
            item['mime_type'] != 'audio/wav') {
          throw const FormatException('Invalid audio reference');
        }
        final file = await files.resolve(path);
        final size = await file.length();
        if (total + size > maxAttachmentTotalBytes) {
          throw const FormatException('Audio references exceed limits');
        }
        final audio = await readAudioSnapshot(file);
        if (item['duration_ms'] != audio.durationMs) {
          throw const FormatException('Invalid audio duration');
        }
        total += size;
        blocks.add(audio);
      } on Object catch (error) {
        if (strictAudio) {
          throw FormatException(
            'Audio snapshot unavailable: ${error.runtimeType}',
          );
        }
        blocks.add(TextBlock('Audio unavailable: $path'));
      }
    } else if (item['type'] == 'image') {
      final path = item['snapshot_path'] ?? item['file_path'];
      final mime = item['mime_type'];
      try {
        if (path is! String ||
            !SessionFiles.isSessionPath(path) ||
            !{'image/png', 'image/jpeg'}.contains(mime)) {
          throw const FormatException('Invalid image reference');
        }
        final file = await files.resolve(path);
        final length = await file.length();
        if (length > maxAttachmentBytes ||
            total + length > maxAttachmentTotalBytes) {
          throw const FormatException('Image reference exceeds limits');
        }
        final bytes = await file.readAsBytes();
        if (bytes.length > maxAttachmentBytes ||
            total + bytes.length > maxAttachmentTotalBytes) {
          throw const FormatException('Image reference exceeds limits');
        }
        final decoder = img.findDecoderForData(bytes);
        final info = decoder?.startDecode(bytes);
        if (info == null ||
            info.width > 2048 ||
            info.height > 2048 ||
            decoder!.decodeFrame(0) == null) {
          throw const FormatException('Unreadable image reference');
        }
        total += bytes.length;
        blocks.add(
          ImageBlock(data: base64Encode(bytes), mimeType: mime as String),
        );
      } catch (_) {
        // Explicit historical contract: unavailable copies never interrupt chat.
        blocks.add(TextBlock('Image unavailable: $path'));
      }
    }
  }
  return blocks.isEmpty ? [TextBlock(jsonEncode(payload))] : blocks;
}

List<MessageBlock>? _assembleMcpToolResult(Map<String, dynamic> payload) {
  if (payload['executionState'] is! String || payload['content'] is! List) {
    return null;
  }
  final images = <ImageBlock>[];
  final summary = <Object?>[];
  for (final item in payload['content'] as List) {
    if (item case {
      'type': 'image',
      'mimeType': final String mimeType,
      'data': final String data,
    }) {
      images.add(ImageBlock(data: data, mimeType: mimeType));
      summary.add({'type': 'image', 'mimeType': mimeType});
    } else {
      summary.add(item);
    }
  }
  if (images.isEmpty) {
    return null;
  }
  final modelPayload = {...payload, 'content': summary}..remove('_metadata');
  return [TextBlock(jsonEncode(modelPayload)), ...images];
}

Future<Map<String, dynamic>> prepareToolResult(
  Map<String, dynamic> result,
) async {
  if (result is StructuredToolResult) {
    return result;
  }
  if (_assembleMcpToolResult(result) case final content?) {
    return StructuredToolResult(result, content: content);
  }
  if (fileContentPayload(result) == null) {
    return result;
  }
  return StructuredToolResult(
    result,
    content: await assembleToolResultContent(result, strictAudio: true),
  );
}
