// 职责: 串行管理桌面与移动端预览播放会话，读取当前视频帧并按拥有者释放解码资源。
// 关联文件:
//   lib/desktop/features/asset/media_preview.dart
//   lib/shared/providers/production_media.dart
//   lib/shared/services/crash_reporting/native_crash_reporting.dart
//   lib/shared/services/production/runtime.dart

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:fvp/fvp.dart';
import 'package:video_player/video_player.dart';
import '../../logger/app_logger.dart';
import '../../logger/startup_failure_reporter.dart';
import '../crash_reporting/native_crash_reporting.dart';
import 'runtime.dart';

final _log = AppLogger.forModule('Playback');

typedef VideoFrameCapture = ({
  ui.Image image,
  Duration timestamp,
  int? frameNumber,
});

class PlaybackService {
  PlaybackService({
    this._initializeRuntime = initializeMediaRuntime,
    UnhandledErrorReporter? reporter,
    Future<void> Function(PlaybackPhase)? recordPhase,
  }) : _reporter = reporter ?? UnhandledErrorReporter(),
       _recordPhase =
           recordPhase ??
           (Platform.isWindows && !kDebugMode
               ? NativeCrashReporting.recordPlaybackPhase
               : null);

  final Future<void> Function() _initializeRuntime;
  final UnhandledErrorReporter _reporter;
  final Future<void> Function(PlaybackPhase)? _recordPhase;
  PlaybackPhase _phase = PlaybackPhase.idle;
  VideoPlayerController? _player;
  String? _owner;
  Future<void>? _pending;
  int _generation = 0;
  Future<void>? _closing;
  bool get _disposed => _closing != null;

  /// 当前画面属于哪个拥有者；换人打开或释放前先置空，旧拥有者据此停用已失效的 [player]。
  final active = ValueNotifier<String?>(null);

  VideoPlayerController get player {
    if (_disposed) {
      throw StateError('Playback service disposed');
    }
    if (active.value == null) {
      throw StateError('No media is open');
    }
    return _player!;
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final operation = (_pending ?? Future<void>.value()).then((_) => action());
    // 调用方收到原始异常，后续操作仍可进入队列。
    _pending = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  Future<void> _mark(PlaybackPhase phase) {
    if (_phase == phase) {
      return Future.value();
    }
    _phase = phase;
    return _recordPhase?.call(phase) ?? Future.value();
  }

  // 普通播放器异常与原生崩溃分开统计。SDK 原始消息可能包含媒体路径。
  void _reportFailure(PlaybackPhase phase, Object error, StackTrace stack) {
    final reason = switch (error) {
      PlatformException(code: 'media open error') => 'media_open',
      PlatformException(code: 'video size error') => 'size_or_texture',
      PlatformException(code: 'media timeout') => 'metadata_timeout',
      PlatformException(code: 'VideoError', details: {'errorCode': int code}) =>
        'media3_$code',
      FileSystemException() => 'file_unavailable',
      _ => phase.name,
    };
    final failure = LifecycleFailure(reason: reason, cause: error);
    _log.error('Playback failed: $failure', stackTrace: stack);
    unawaited(
      _reporter.report(
        phase: 'playback_error',
        error: failure,
        stackTrace: stack,
      ),
    );
  }

  Future<T> _run<T>(PlaybackPhase phase, Future<T> Function() action) async {
    await _mark(phase);
    try {
      return await action();
    } catch (error, stack) {
      _reportFailure(phase, error, stack);
      rethrow;
    }
  }

  // 控件和应用生命周期也可直接操作 controller。过滤播放进度等高频通知。
  void _onPlayerChanged() {
    final value = _player!.value;
    if (value.hasError) {
      if (_phase != PlaybackPhase.failed) {
        _reportFailure(
          _phase,
          StateError('Player stream error'),
          StackTrace.current,
        );
        unawaited(_mark(PlaybackPhase.failed));
      }
    } else if (value.isPlaying &&
        (_phase == PlaybackPhase.ready || _phase == PlaybackPhase.paused)) {
      unawaited(_mark(PlaybackPhase.playing));
    } else if (!value.isPlaying && _phase == PlaybackPhase.playing) {
      unawaited(_mark(PlaybackPhase.paused));
    }
  }

  Future<void> _closeCurrent() async {
    final previous = _player;
    if (previous == null) {
      await _mark(PlaybackPhase.idle);
      return;
    }
    previous.removeListener(_onPlayerChanged);
    _player = null;
    active.value = null;
    try {
      await _run(PlaybackPhase.releasing, previous.dispose);
    } finally {
      await _mark(PlaybackPhase.idle);
    }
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
    // 同一张卡片移出再移入时 owner 相同，旧请求仍必须失效。
    final generation = ++_generation;
    return _enqueue(() async {
      if (generation != _generation) {
        return;
      }
      await _closeCurrent();
      if (generation != _generation) {
        return;
      }
      // 远端媒体由本机代理按播放器的 Range 请求供给，普通路径仍只走文件播放器。
      final proxy = path.startsWith('http://127.0.0.1:')
          ? Uri.parse(path)
          : null;
      final file = proxy?.host == '127.0.0.1' ? null : File(path);
      if (file != null && !await file.exists()) {
        final error = FileSystemException('Media file is missing');
        _reportFailure(PlaybackPhase.opening, error, StackTrace.current);
        throw error;
      }
      if (generation != _generation) {
        return;
      }
      try {
        await _run(PlaybackPhase.opening, () async {
          await _initializeRuntime();
          if (generation == _generation) {
            final next = file == null
                ? VideoPlayerController.networkUrl(proxy!)
                : VideoPlayerController.file(file);
            _player = next;
            await next.initialize();
            if (next.value.hasError) {
              throw StateError('Player initialization failed');
            }
          }
        });
        if (generation == _generation) {
          final next = _player!;
          next.addListener(_onPlayerChanged);
          unawaited(_mark(PlaybackPhase.ready));
          active.value = owner;
          if (play && generation == _generation) {
            await _run(PlaybackPhase.playing, () async {
              if (generation == _generation) {
                await next.play();
              }
            });
          }
        }
      } catch (_) {
        await _closeCurrent();
        rethrow;
      }
      if (generation != _generation) {
        await _closeCurrent();
      }
    });
  }

  Future<void> release(String owner) {
    if (_owner != owner) {
      return Future.value();
    }
    _owner = null;
    _generation++;
    return _enqueue(_closeCurrent);
  }

  Future<void> playOrPause() {
    final controller = player;
    return _enqueue(() async {
      if (!_disposed && active.value != null && identical(controller, player)) {
        if (controller.value.isPlaying) {
          await _run(PlaybackPhase.paused, controller.pause);
        } else {
          await _run(PlaybackPhase.playing, controller.play);
        }
      }
    });
  }

  /// The caller owns the returned image.
  Future<VideoFrameCapture> captureFrame(String owner) {
    final generation = _generation;
    return _enqueue(() async {
      if (_disposed || generation != _generation || active.value != owner) {
        throw StateError('The video preview is no longer active');
      }
      final controller = player;
      try {
        return await _run(
          PlaybackPhase.capture,
          () => _captureFrame(controller),
        );
      } finally {
        if (_phase == PlaybackPhase.capture) {
          await _mark(
            controller.value.isPlaying
                ? PlaybackPhase.playing
                : PlaybackPhase.paused,
          );
        }
      }
    });
  }

  Future<VideoFrameCapture> _captureFrame(
    VideoPlayerController controller,
  ) async {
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

  Future<void> dispose() {
    _owner = null;
    _generation++;
    return _closing ??= _enqueue(_closeCurrent).whenComplete(active.dispose);
  }
}
