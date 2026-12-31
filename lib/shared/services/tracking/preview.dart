// 职责: 为主体选择解码按原片序号定位的缩小预览帧。
// 关联文件:
//   lib/shared/widgets/production/subject_dialog.dart
//   lib/shared/services/production/ffmpeg_runner.dart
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
  MediaCancellation token,
) async {
  final folder = await Directory.systemTemp.createTemp(
    'reveric_subject_preview_',
  );
  try {
    final info = await MediaService(runner).probe(input, cancellation: token);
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
      count: info.frameCount ?? 1,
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
