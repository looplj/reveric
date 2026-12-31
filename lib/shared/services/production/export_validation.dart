// 职责: 校验剪辑与 Compose 导出成片的规格与抽样音视频帧。
// 关联文件:
//   lib/shared/services/production/ffmpeg_runner.dart
//   lib/shared/services/editing/render_service.dart
//   lib/shared/services/compose/render_orchestrator.dart
//   lib/shared/models/production/media.dart

import '../../models/production/media.dart';
import 'ffmpeg_runner.dart';

/// 复用封装后已探测的结果，预览及其无声分块只检查规格。
Future<void> validateVideoExport(
  MediaInfo info, {
  required FfmpegRunner runner,
  required MediaCancellation cancellation,
  required String path,
  required (int, int) size,
  required int frames,
  required int fps,
  required bool audio,
  required String videoCodec,
  bool preview = false,
}) async {
  void checkCancelled() {
    if (cancellation.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
  }

  checkCancelled();
  final durationUs = (frames * Duration.microsecondsPerSecond / fps).round();
  if (!info.hasVideo ||
      info.width != size.$1 ||
      info.height != size.$2 ||
      info.frameRate != fps ||
      info.videoCodec != videoCodec ||
      info.pixelFormat != 'yuv420p' ||
      info.frameCount != frames ||
      info.timeBase != '1/${fps * 1000}' ||
      (info.duration.inMicroseconds - durationUs).abs() >
          Duration.microsecondsPerSecond / fps ||
      info.hasAudio != audio ||
      (audio && info.audioCodec != 'aac')) {
    throw const MediaException(MediaFailure.encoding_failed);
  }
  if (preview) {
    return;
  }

  // 在输入侧定位开头、中间和最后一帧附近，仍需从最近关键帧推进。
  // 导出编码器以三秒为关键帧间隔。短片顺序检查一次，避免反复从同一
  // 关键帧解码，也避免两秒带音轨的短片在窄窗口内偶发空视频输出。
  // 尾段从倒数第二帧开始，给解码器完整两帧的输出窗口，避免只剩一帧时
  // 在最后一个时间戳附近定位被当作空输出。损坏的末帧仍须触发解码错误。
  final singleWindow = frames <= 6 || frames <= fps * 3;
  final starts = singleWindow ? [0] : [0, frames ~/ 2, frames - 2];
  final duration = ((singleWindow ? frames : 2) / fps).toStringAsFixed(6);
  for (final frame in starts) {
    checkCancelled();
    await runner.execute(
      [
        '-v', 'error',
        '-xerror',
        // FFmpeg 定位到截断文件的末尾时可能成功返回零帧，必须拒绝空流。
        '-abort_on', 'empty_output_stream',
        // 提前四分之一帧，避免微秒取整后跳过目标帧。
        if (frame > 0) ...['-ss', ((frame - .25) / fps).toStringAsFixed(6)],
        '-i', path,
        '-map', '0:v:0',
        if (audio) ...['-map', '0:a:0'],
        '-t', duration,
        '-f', 'null', '-',
      ],
      probe: false,
      cancellation: cancellation,
    );
  }
  checkCancelled();
}
