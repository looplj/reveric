// 职责: 管理桌面预览的 FVP 播放会话，读取当前视频帧并按拥有者释放解码资源。
// 关联文件:
//   lib/desktop/features/asset/media_preview.dart
//   lib/shared/providers/production_media.dart
//   lib/shared/services/production/media_service.dart
//   lib/shared/services/production/runtime.dart

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:fvp/fvp.dart';
import 'package:video_player/video_player.dart';
import 'runtime.dart';

typedef VideoFrameCapture = ({
  ui.Image image,
  Duration timestamp,
  int? frameNumber,
});

class PlaybackService {
  VideoPlayerController? _player;
  String? _owner;
  Future<void> _pending = Future.value();
  bool _disposed = false;

  /// 当前画面属于哪个拥有者；换人打开或释放前先置空，旧拥有者据此停用已失效的 [player]。
  final active = ValueNotifier<String?>(null);

  VideoPlayerController get player {
    if (_disposed) {
      throw StateError('Playback service disposed');
    }
    return _player ?? (throw StateError('No media is open'));
  }

  Future<void> open({
    required String owner,
    required String path,
    bool play = false,
  }) {
    if (_disposed) {
      throw StateError('Playback service disposed');
    }
    _owner = owner;
    final operation = _pending.then((_) async {
      if (_disposed || _owner != owner) {
        return;
      }
      if (!await File(path).exists()) {
        throw FileSystemException('Media file is missing');
      }
      await initializeMediaRuntime();
      final previous = _player;
      _player = null;
      active.value = null;
      await previous?.dispose();
      if (_disposed || _owner != owner) {
        return;
      }
      final next = VideoPlayerController.file(File(path));
      try {
        await next.initialize();
        if (_disposed || _owner != owner) {
          await next.dispose();
          return;
        }
        _player = next;
        active.value = owner;
        if (play) {
          await next.play();
        }
      } catch (_) {
        if (identical(_player, next)) {
          _player = null;
          active.value = null;
        }
        await next.dispose();
        rethrow;
      }
    });
    // Preserve errors for the caller while allowing the next explicit open.
    _pending = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> release(String owner) async {
    if (_owner != owner) {
      return;
    }
    _owner = null;
    await _pending;
    if (_owner == null) {
      final previous = _player;
      _player = null;
      active.value = null;
      await previous?.dispose();
    }
  }

  Future<void> playOrPause() =>
      player.value.isPlaying ? player.pause() : player.play();

  /// The caller owns the returned image.
  Future<VideoFrameCapture> captureFrame(String owner) async {
    if (active.value != owner) {
      throw StateError('The video preview is no longer active');
    }
    final controller = player;
    final value = controller.value;
    final width = value.size.width.round();
    final height = value.size.height.round();
    if (!value.isInitialized || value.hasError || width <= 0 || height <= 0) {
      throw StateError('The player has no video frame to capture');
    }
    // A single negative dimension requests the renderer's viewport and
    // preserves the orientation and aspect ratio seen in the preview.
    final media = controller.getMediaInfo();
    final video = media?.video?.firstOrNull;
    final snapshot = await controller.snapshotWithTimestamp(width: -1);
    final pixels = snapshot?.pixels;
    if (pixels == null ||
        pixels.length % height != 0 ||
        pixels.length ~/ height < width * 4) {
      throw StateError('Invalid video snapshot pixel data');
    }
    // Native frame time is source PTS. Older players only report pixels,
    // so use the playhead sampled at the time of the request in that case.
    final pts = snapshot!.timestamp;
    final mediaStart = media?.startTime ?? 0;
    final timestamp = pts != null && pts.isFinite
        ? Duration(
            microseconds: math.max(
              0,
              (pts * Duration.microsecondsPerSecond).round() -
                  mediaStart * Duration.microsecondsPerMillisecond,
            ),
          )
        : value.position;
    final videoTime =
        timestamp +
        Duration(milliseconds: mediaStart - (video?.startTime ?? mediaStart));
    final rate = video?.codec.frameRate;
    final total = video?.frames ?? 0;
    int? frameNumber;
    if (rate != null && rate.isFinite && rate > 0) {
      final index =
          (math.max(0, videoTime.inMicroseconds) *
                  rate /
                  Duration.microsecondsPerSecond)
              .round();
      frameNumber = total > 0 ? math.min(index + 1, total) : index + 1;
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
    try {
      final descriptor = ui.ImageDescriptor.raw(
        buffer,
        width: width,
        height: height,
        rowBytes: pixels.length ~/ height,
        pixelFormat: ui.PixelFormat.rgba8888,
      );
      try {
        final codec = await descriptor.instantiateCodec();
        try {
          return (
            image: (await codec.getNextFrame()).image,
            timestamp: timestamp,
            frameNumber: frameNumber,
          );
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _owner = null;
    await _pending;
    active.value = null;
    await _player?.dispose();
    active.dispose();
  }
}
