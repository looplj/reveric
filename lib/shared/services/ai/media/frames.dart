// 职责: 保存检查拼图并生成模型可直接查看的会话图片结果。
// 关联文件:
//   lib/shared/services/production/contact_sheet.dart
//   lib/shared/services/ai/files/session_files.dart
import '../../production/contact_sheet.dart';
import '../../production/ffmpeg_runner.dart';
import '../../../models/production/media.dart';
import '../files/session_files.dart';

String frameTimeLabel(int milliseconds) {
  final seconds = milliseconds ~/ 1000;
  final remainder = milliseconds % 1000;
  if (remainder == 0) {
    return '${seconds}s';
  }
  final fraction = remainder
      .toString()
      .padLeft(3, '0')
      .replaceFirst(RegExp(r'0+$'), '');
  return '$seconds.${fraction}s';
}

Future<Map<String, dynamic>> deliverFrameSheet(
  SessionFiles files,
  String sessionId,
  ContactSheet sheet,
  MediaCancellation cancellation,
) async {
  final file = await files.allocate(sessionId, '.jpg');
  try {
    if (cancellation.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    await file.writeAsBytes(sheet.jpeg, flush: true);
    if (cancellation.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    final path = files.reference(file);
    return {
      'ok': true,
      'width': sheet.width,
      'height': sheet.height,
      'cells': sheet.cells,
      'content_format': 'session_files_v1',
      'file_path': path,
      'attachments': [
        {'type': 'image', 'file_path': path, 'mime_type': 'image/jpeg'},
      ],
    };
  } catch (_) {
    if (await file.exists()) {
      await file.delete();
    }
    rethrow;
  }
}
