// 职责: 通过双缓冲与独立 isolate 将合成帧送入同一个原生 H.264 编码会话。
// 关联文件:
//   lib/shared/services/compose/render_orchestrator.dart
//   lib/shared/services/production/ffmpeg_runner.dart
//   lib/shared/services/compose/video_encoder.c

import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../../models/production/media.dart';
import '../production/ffmpeg_runner.dart';
import 'draw_list.dart';

/// 一次导出独占一个编码器。调用方顺序等待 addFrame，成功时 finish，
/// 并在 finally 中等待 dispose 后再清理临时目录。
class ComposeVideoEncoder {
  ComposeVideoEncoder._(this._frameBytes, this._cancellation);

  final int _frameBytes;
  final MediaCancellation _cancellation;
  final _events = ReceivePort();
  final _ready = Completer<void>();
  final _buffers = <Pointer<Uint8>>[];
  final _free = <int>[];
  late final Future<void> _worker;
  SendPort? _commands;
  Completer<void>? _waiting;
  bool _closing = false;
  MediaException? _failure;
  StackTrace? _trace;

  static int videoToolboxQuality(int crf) =>
      (108 - crf * 2.1).round().clamp(45, 88);

  // 以 1080p48 的导出样片约 24 Mbps 为基准，随像素吞吐量和 CRF 调整。
  static int iosBitRate(int width, int height, int fps, int crf) {
    final rate = width * height * fps * 0.25 * math.pow(2, (15 - crf) / 6);
    return rate.round().clamp(256000, 120000000);
  }

  static Future<ComposeVideoEncoder> open({
    required File file,
    required int width,
    required int height,
    required int fps,
    required int crf,
    required MediaCancellation cancellation,
  }) async {
    if (cancellation.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    if (width < 2 ||
        (width > composeMaxDimension && (width > 5040 || height > 2160)) ||
        width.isOdd ||
        height < 2 ||
        height > composeMaxDimension ||
        height.isOdd ||
        fps < composeMinFps ||
        fps > composeMaxFps ||
        crf < 0 ||
        crf > 51) {
      throw ArgumentError('Invalid H.264 dimensions, frame rate or crf.');
    }
    final encoder = ComposeVideoEncoder._(width * height * 4, cancellation);
    encoder._worker = encoder._run(file.absolute.path, width, height, fps, crf);
    try {
      await encoder._ready.future;
      encoder._checkActive();
      // 保留 libswscale 向量化读取所需的 64 字节零填充，不写入像素范围之外。
      for (var i = 0; i < 2; i++) {
        encoder._buffers.add(calloc<Uint8>(encoder._frameBytes + 64));
        encoder._free.add(i);
      }
      cancellation.addCancelListener(encoder._abort);
      return encoder;
    } catch (_) {
      await encoder.dispose();
      rethrow;
    }
  }

  Future<void> _run(
    String path,
    int width,
    int height,
    int fps,
    int crf,
  ) async {
    _events.listen((event) {
      if (event is SendPort) {
        _commands = event;
        _ready.complete();
      } else if (event is int) {
        _free.add(event);
        _waiting?.complete();
        _waiting = null;
      }
    });
    try {
      await _startWorker(_events.sendPort, path, width, height, fps, crf);
    } catch (error, trace) {
      _failure = error is MediaException
          ? error
          : MediaException(
              MediaFailure.encoding_failed,
              message: 'Video encoder worker: $error',
            );
      _trace = trace;
    } finally {
      // 即使取消或编码失败，也等原生调用和编码器释放完毕后才回收共享内存。
      _closing = true;
      _cancellation.removeCancelListener(_abort);
      _events.close();
      for (final buffer in _buffers) {
        calloc.free(buffer);
      }
      if (!_ready.isCompleted) {
        _ready.complete();
      }
      _waiting?.complete();
      _waiting = null;
    }
  }

  void _checkResult() {
    if (_cancellation.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    if (_failure case final failure?) {
      Error.throwWithStackTrace(failure, _trace!);
    }
  }

  void _checkActive() {
    _checkResult();
    if (_closing || _waiting != null) {
      throw StateError('Video encoder closed or awaiting a frame buffer.');
    }
  }

  /// 一次颜色转换后编码 repeat 帧，以保留时间线上的静止画面。
  Future<void> addFrame(Uint8List rgba, int repeat) async {
    _checkActive();
    if (rgba.length != _frameBytes ||
        repeat < 1 ||
        repeat > composeMaxDurationFrames) {
      throw ArgumentError('Invalid RGBA frame size or repeat count.');
    }
    if (_free.isEmpty) {
      _waiting = Completer<void>();
      await _waiting!.future;
      _checkActive();
    }
    final index = _free.removeLast();
    final buffer = _buffers[index];
    buffer.asTypedList(_frameBytes).setAll(0, rgba);
    _commands!.send((index, buffer.address, repeat));
  }

  Future<void> finish() async {
    _checkActive();
    _closing = true;
    _commands!.send(true);
    await _worker;
    _checkResult();
  }

  void _abort() {
    if (!_closing) {
      _closing = true;
      _commands?.send(false);
    }
  }

  Future<void> dispose() {
    _abort();
    return _worker;
  }
}

DynamicLibrary _encoderLibrary() {
  if (Platform.isMacOS || Platform.isIOS) {
    return DynamicLibrary.process();
  }
  if (Platform.isAndroid) {
    return DynamicLibrary.open('libreveric_video.so');
  }
  final directory = p.dirname(Platform.resolvedExecutable);
  if (Platform.isWindows) {
    return DynamicLibrary.open(p.join(directory, 'reveric_video.dll'));
  }
  if (Platform.isLinux) {
    return DynamicLibrary.open(p.join(directory, 'lib', 'libreveric_video.so'));
  }
  throw UnsupportedError('Unsupported video encoder platform');
}

typedef _Video = Pointer<Void>;

// 只捕获值和端口。FFI 句柄的创建、使用、销毁全部发生在工作 isolate。
Future<void> _startWorker(
  SendPort events,
  String path,
  int width,
  int height,
  int fps,
  int crf,
) => Isolate.run(
  () => using((arena) async {
    final lib = _encoderLibrary();
    final open = lib
        .lookupFunction<
          Int32 Function(
            Pointer<_Video>,
            Pointer<Utf8>,
            Int32,
            Int32,
            Int32,
            Int32,
            Int32,
            Int32,
          ),
          int Function(
            Pointer<_Video>,
            Pointer<Utf8>,
            int,
            int,
            int,
            int,
            int,
            int,
          )
        >('reveric_video_open');
    final push = lib
        .lookupFunction<
          Int32 Function(_Video, Pointer<Uint8>, Int32),
          int Function(_Video, Pointer<Uint8>, int)
        >('reveric_video_push');
    final finish = lib
        .lookupFunction<Int32 Function(_Video), int Function(_Video)>(
          'reveric_video_finish',
        );
    final dispose = lib
        .lookupFunction<Void Function(_Video), void Function(_Video)>(
          'reveric_video_dispose',
        );
    final describe = lib
        .lookupFunction<
          Int32 Function(Int32, Pointer<Utf8>, Int32),
          int Function(int, Pointer<Utf8>, int)
        >('reveric_video_error');

    const encoderNotFound = -1129203192; // AVERROR_ENCODER_NOT_FOUND
    void check(String stage, int code) {
      if (code >= 0) {
        return;
      }
      final text = arena<Uint8>(256).cast<Utf8>();
      final detail = describe(code, text, 256) >= 0
          ? text.toDartString()
          : 'FFmpeg error $code';
      throw MediaException(
        stage == 'open' && code == encoderNotFound
            ? MediaFailure.tool_unavailable
            : MediaFailure.encoding_failed,
        nativeExitCode: code,
        message: 'Video encoder $stage: $detail',
      );
    }

    final out = arena<_Video>();
    final destination = path.toNativeUtf8(allocator: arena);
    final apple = Platform.isMacOS || Platform.isIOS;
    final vtQuality = Platform.isMacOS
        ? ComposeVideoEncoder.videoToolboxQuality(crf)
        : 0;
    final vtBitRate = Platform.isIOS
        ? ComposeVideoEncoder.iosBitRate(width, height, fps, crf)
        : 0;
    var status = open(
      out,
      destination,
      width,
      height,
      fps,
      crf,
      vtQuality,
      vtBitRate,
    );
    // VideoToolbox 在模拟器或资源不足时可能拒绝建会话。首帧前仍能用 libx264 连续编码。
    if (apple && status == encoderNotFound) {
      status = open(out, destination, width, height, fps, crf, 0, 0);
    }
    check('open', status);
    final video = arena.using(out.value, dispose);
    final input = ReceivePort();
    try {
      events.send(input.sendPort);
      await for (final command in input) {
        if (command is bool) {
          if (command) {
            check('finish', finish(video));
          }
          return;
        }
        final (index, address, repeat) = command as (int, int, int);
        check('push', push(video, Pointer<Uint8>.fromAddress(address), repeat));
        events.send(index);
      }
    } finally {
      input.close();
    }
  }),
  debugName: 'compose-video-encoder',
);
