// 职责: 为主体选择解码按原片序号定位的缩小预览帧。
// 关联文件:
//   lib/shared/widgets/production/subject_dialog.dart
//   lib/shared/services/production/ffmpeg_runner.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;

import '../../logger/app_logger.dart';
import '../production/ffmpeg_runner.dart';
import '../production/media_service.dart';

final _log = AppLogger.forModule('Tracking');

Future<({Uint8List bytes, double aspect, int count})> subjectPreview(
  String input,
  FfmpegRunner runner,
  int index,
  MediaCancellation token, {
  int? knownCount,
}) async {
  final folder = await Directory.systemTemp.createTemp(
    'reveric_subject_preview_',
  );
  try {
    var count =
        knownCount ??
        (await MediaService(
          runner,
        ).probe(input, cancellation: token)).frameCount;
    if (count == null || count <= 0) {
      // 容器未声明帧数时按实际解码帧计数，避免用平均帧率估算变帧率素材。
      final report = await runner.execute(
        [
          '-v',
          'error',
          '-select_streams',
          'v:0',
          '-count_frames',
          '-show_entries',
          'stream=nb_read_frames',
          '-of',
          'json',
          input,
        ],
        probe: true,
        cancellation: token,
      );
      final streams = jsonDecode(report)['streams'] as List;
      count = int.tryParse('${streams.firstOrNull?['nb_read_frames']}');
      if (count == null || count <= 0) {
        throw const FormatException(
          'Cannot determine subject video frame count',
        );
      }
    }
    RangeError.checkValueInInterval(index, 0, count - 1, 'index');
    final frame = File(p.join(folder.path, 'frame.png'));
    await runner.execute(
      [
        '-v',
        'error',
        '-i',
        input,
        '-map',
        '0:v:0',
        '-an',
        '-vf',
        "select='eq(n,$index)',scale=960:960:force_original_aspect_ratio=decrease",
        '-frames:v',
        '1',
        '-update',
        '1',
        frame.path,
      ],
      probe: false,
      cancellation: token,
    );
    final bytes = await frame.readAsBytes();
    final data = ByteData.sublistView(bytes);
    return (
      bytes: bytes,
      aspect: data.getUint32(16) / data.getUint32(20),
      count: count,
    );
  } catch (error, stack) {
    if (!token.cancelled) {
      _log.error(
        'Subject preview failed type=${error.runtimeType}',
        stackTrace: stack,
      );
    }
    rethrow;
  } finally {
    await folder.delete(recursive: true);
  }
}
