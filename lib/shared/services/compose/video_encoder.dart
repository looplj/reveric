// 职责: 通过双缓冲与独立 isolate 将合成帧送入同一个原生 H.264 / HEVC 编码会话。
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

import '../../logger/app_logger.dart';
import '../../models/production/media.dart';
import '../production/ffmpeg_runner.dart';
import 'draw_list.dart';

enum _Pixels { rgba, i420, nv12, pixelBuffer }

/// 一次导出独占一个编码器。调用方顺序等待 addFrame，成功时 finish，
/// 并在 finally 中等待 dispose 后再清理临时目录。
class ComposeVideoEncoder {
  ComposeVideoEncoder._(this._width, this._height, this._cancellation);

  final int _width;
  final int _height;
  int get _frameBytes => _width * _height * 4;
  final MediaCancellation _cancellation;
  final _events = ReceivePort();
  final _ready = Completer<void>();
  final _buffers = <Pointer<_Video>>[];
  late final int backend;
  static const _videoToolbox = 1;
  // 与 video_encoder.c 的 MF 模式一致。实际打开软件后端时仍使用 I420。
  static const _mediaFoundation = 4;
  bool get prefersNV12 => backend == _mediaFoundation;
  bool get supportsNativeFrames =>
      (Platform.isWindows && prefersNV12) ||
      ((Platform.isMacOS || Platform.isIOS) && backend == _videoToolbox);
  static const _names = [
    'software',
    'VideoToolbox',
    'NVENC',
    'VAAPI',
    'MediaFoundation',
    'MediaCodec',
  ];
  static final _log = AppLogger.forModule('ComposeEncode');
  final _copy = Stopwatch();
  int _frames = 0;
  final _wait = Stopwatch();
  int _packed = 0;
  int _nativeFrames = 0;
  bool _filling = false;
  int _encodeUs = 0;
  int _convertUs = 0;
  static final _buffer = _encoderLibrary()
      .lookupFunction<
        Pointer<Uint8> Function(Pointer<_Video>, Int32),
        Pointer<Uint8> Function(Pointer<_Video>, int)
      >('reveric_video_buffer');
  static final _release = _encoderLibrary()
      .lookupFunction<
        Void Function(Pointer<_Video>),
        void Function(Pointer<_Video>)
      >('reveric_video_release');
  static final _reserveNV12 = _encoderLibrary()
      .lookupFunction<
        Int64 Function(Pointer<_Video>, Int32, Int32),
        int Function(Pointer<_Video>, int, int)
      >('reveric_video_reserve_nv12');
  static final _endNV12 = _encoderLibrary()
      .lookupFunction<Int32 Function(Int64), int Function(int)>(
        'reveric_video_end_nv12',
      );
  static final _reservePixel = _encoderLibrary()
      .lookupFunction<Int64 Function(Int32, Int32), int Function(int, int)>(
        'reveric_apple_reserve_pixel',
      );
  static final _dropPixel = _encoderLibrary()
      .lookupFunction<Void Function(Int64), void Function(int)>(
        'reveric_apple_drop_pixel',
      );
  // 编码器提前结束时，仍在消息队列中的令牌不会被工作 isolate 消费。
  final _pendingPixels = <int, int>{};
  final _free = <int>[];
  late final Future<void> _worker;
  SendPort? _commands;
  Completer<void>? _waiting;
  bool _closing = false;
  MediaException? _failure;
  StackTrace? _trace;

  // 目标码率是硬编的初始预算，实际文件大小、画质和吞吐均需在目标设备测量。
  static int targetBitRate(
    int width,
    int height,
    int fps,
    int crf,
    String videoCodec,
  ) {
    final rate =
        width *
        height *
        fps *
        (videoCodec == 'hevc' ? .13 : .20) *
        math.pow(2, (18 - crf) / 6);
    return rate.round().clamp(256000, 120000000);
  }

  static Future<ComposeVideoEncoder> open({
    required File file,
    required int width,
    required int height,
    required int fps,
    required int crf,
    String videoCodec = 'h264',
    int? pinnedBackend,
    required MediaCancellation cancellation,
  }) async {
    if (cancellation.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    if (!const {'h264', 'hevc'}.contains(videoCodec) ||
        width < 2 ||
        (width > composeMaxDimension && (width > 5040 || height > 2160)) ||
        width.isOdd ||
        height < 2 ||
        height > composeMaxDimension ||
        height.isOdd ||
        fps < composeMinFps ||
        fps > composeMaxFps ||
        crf < 0 ||
        crf > 51) {
      throw ArgumentError('Invalid codec, dimensions, frame rate or crf.');
    }
    final watch = Stopwatch()..start();
    final encoder = ComposeVideoEncoder._(width, height, cancellation);
    final candidates = pinnedBackend != null
        ? [pinnedBackend]
        : [
            if (Platform.isMacOS || Platform.isIOS) _videoToolbox,
            if (Platform.isLinux) ...[2, 3],
            if (Platform.isWindows) _mediaFoundation,
            if (Platform.isAndroid) 5,
            0,
          ];
    final bitrate = targetBitRate(width, height, fps, crf, videoCodec);
    encoder._worker = encoder._run(
      file.absolute.path,
      width,
      height,
      fps,
      crf,
      videoCodec,
      bitrate,
      candidates,
    );
    try {
      await encoder._ready.future;
      encoder._checkActive();
      final selected = _names[encoder.backend];
      final rate = encoder.backend == 0 ? 'crf=$crf' : 'targetBps=$bitrate';
      _log.info(
        '$videoCodec $selected ${width}x$height@$fps $rate openUs=${watch.elapsedMicroseconds}',
      );
      if (encoder.backend != candidates.first) {
        _log.warning(
          'Unavailable video hardware ${candidates.takeWhile((id) => id != encoder.backend).map((id) => _names[id]).join(", ")}, using $selected.',
        );
      }
      for (var i = 0; i < 2; i++) {
        encoder._buffers.add(calloc<_Video>());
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
    String videoCodec,
    int bitrate,
    List<int> candidates,
  ) async {
    _events.listen((event) {
      if (event case (SendPort port, int selected)) {
        _commands = port;
        backend = selected;
        _ready.complete();
      } else if (event is int) {
        _pendingPixels.remove(event);
        _free.add(event);
        _waiting?.complete();
        _waiting = null;
      }
    });
    try {
      final stats = await _startWorker(
        _events.sendPort,
        path,
        width,
        height,
        fps,
        crf,
        videoCodec,
        bitrate,
        candidates,
      );
      _convertUs = stats.$1;
      _encodeUs = stats.$2;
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
      for (final token in _pendingPixels.values) {
        _dropPixel(token);
      }
      _pendingPixels.clear();
      for (final buffer in _buffers) {
        _release(buffer);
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
    if (_closing || _waiting != null || _filling) {
      throw StateError('Video encoder closed or awaiting a frame buffer.');
    }
  }

  /// 一次颜色转换后编码 repeat 帧，以保留时间线上的静止画面。
  Future<void> addFrame(Uint8List rgba, int repeat) =>
      _push(rgba, repeat, _Pixels.rgba);

  Future<void> addI420Frame(Uint8List bytes, int repeat) =>
      _push(bytes, repeat, _Pixels.i420);

  Future<void> addNV12Frame(Uint8List bytes, int repeat) =>
      _push(bytes, repeat, _Pixels.nv12);

  Future<void> _waitForSlot() async {
    _waiting = Completer<void>();
    _wait.start();
    await _waiting!.future;
    _wait.stop();
    _waiting = null;
  }

  /// Windows 在原生线程填充缓冲槽，Apple 传递 CVPixelBuffer 的一次性令牌。
  /// 两种路径共用有界队列。驱动不支持时保留当前帧，交由普通绘制路径提交。
  Future<bool> tryNativeFrame(
    int repeat,
    Future<bool> Function(int token) fill,
  ) async {
    _checkActive();
    if (!supportsNativeFrames) {
      return false;
    }
    if (repeat < 1 || repeat > composeMaxDurationFrames) {
      throw ArgumentError.value(repeat, 'repeat');
    }
    if (_free.isEmpty) {
      await _waitForSlot();
      _checkActive();
    }
    final index = _free.last;
    final buffer = _buffers[index];
    final apple = backend == _videoToolbox;
    final token = apple
        ? _reservePixel(_width, _height)
        : _reserveNV12(buffer, _width, _height);
    if (token <= 0) {
      throw const MediaException(
        MediaFailure.encoding_failed,
        message: 'Cannot reserve native video frame',
      );
    }
    _filling = true;
    var submitted = false;
    try {
      late final bool supported;
      late final bool written;
      try {
        supported = await fill(token);
      } finally {
        written = apple || _endNV12(token) != 0;
        _filling = false;
      }
      // 异步读取期间可能已取消或结束，检查后才能把缓冲区交给编码器。
      _checkActive();
      if (!supported) {
        return false;
      }
      if (!written) {
        throw const MediaException(
          MediaFailure.encoding_failed,
          message: 'Native NV12 buffer was not filled',
        );
      }
      _free.remove(index);
      if (apple) {
        _pendingPixels[index] = token;
        _commands!.send((index, token, repeat, _Pixels.pixelBuffer));
      } else {
        _commands!.send((index, buffer.address, repeat, _Pixels.nv12));
        _packed++;
      }
      submitted = true;
      _frames += repeat;
      _nativeFrames += repeat;
      return true;
    } finally {
      if (apple && !submitted) {
        _dropPixel(token);
      }
    }
  }

  Future<bool> tryNativeNV12(
    int repeat,
    Future<bool> Function(int token) fill,
  ) async => Platform.isWindows && await tryNativeFrame(repeat, fill);

  Future<void> _push(Uint8List bytes, int repeat, _Pixels layout) async {
    final packed = layout != _Pixels.rgba;
    if (layout == _Pixels.nv12 && !prefersNV12) {
      throw StateError('NV12 requires a Media Foundation encoder.');
    }
    _checkActive();
    if (bytes.length != (packed ? _frameBytes ~/ 8 * 3 : _frameBytes) ||
        repeat < 1 ||
        repeat > composeMaxDurationFrames) {
      throw ArgumentError('Invalid video frame size or repeat count.');
    }
    if (_free.isEmpty) {
      await _waitForSlot();
      _checkActive();
    }
    final index = _free.removeLast();
    final buffer = _buffers[index];
    _copy.start();
    final data = _buffer(buffer, bytes.length);
    if (data == nullptr) {
      throw const MediaException(
        MediaFailure.encoding_failed,
        message: 'Cannot allocate encoder frame buffer',
      );
    }
    data.asTypedList(bytes.length).setAll(0, bytes);
    _copy.stop();
    _frames += repeat;
    if (packed) {
      _packed++;
    }
    _commands!.send((index, buffer.address, repeat, layout));
  }

  Future<void> finish() async {
    _checkActive();
    _closing = true;
    _commands!.send(true);
    await _worker;
    _checkResult();
    _log.info(
      'backend=${_names[backend]} frames=$_frames packed=$_packed nativeFrames=$_nativeFrames '
      'copyUs=${_copy.elapsedMicroseconds} cpuConversionUs=$_convertUs encodeMuxUs=$_encodeUs bufferWaitUs=${_wait.elapsedMicroseconds}',
    );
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

// 只跨 isolate 传递缓冲槽地址，编码器句柄只在工作 isolate 内使用。
Future<(int, int)> _startWorker(
  SendPort events,
  String path,
  int width,
  int height,
  int fps,
  int crf,
  String videoCodec,
  int bitrate,
  List<int> candidates,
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
            int,
          )
        >('reveric_video_open');
    final push = lib
        .lookupFunction<
          Int32 Function(_Video, Pointer<_Video>, Int32),
          int Function(_Video, Pointer<_Video>, int)
        >('reveric_video_push');
    final pushI420 = lib
        .lookupFunction<
          Int32 Function(_Video, Pointer<_Video>, Int32),
          int Function(_Video, Pointer<_Video>, int)
        >('reveric_video_push_i420');
    final pushNV12 = Platform.isWindows
        ? lib.lookupFunction<
            Int32 Function(_Video, Pointer<_Video>, Int32),
            int Function(_Video, Pointer<_Video>, int)
          >('reveric_video_push_nv12')
        : null;
    final pushPixel = Platform.isMacOS || Platform.isIOS
        ? lib.lookupFunction<
            Int32 Function(_Video, Int64, Int32),
            int Function(_Video, int, int)
          >('reveric_video_push_pixel')
        : null;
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
    final conversion = lib
        .lookupFunction<Int64 Function(_Video), int Function(_Video)>(
          'reveric_video_conversion_us',
        );
    final work = Stopwatch();
    var selected = candidates.first;
    for (final mode in candidates) {
      selected = mode;
      final status = open(
        out,
        destination,
        width,
        height,
        fps,
        crf,
        videoCodec == 'hevc' ? 1 : 0,
        bitrate,
        mode,
      );
      if (status != encoderNotFound || mode == candidates.last) {
        check('open', status);
        break;
      }
    }
    final video = arena.using(out.value, dispose);
    final input = ReceivePort();
    try {
      events.send((input.sendPort, selected));
      await for (final command in input) {
        if (command is bool) {
          if (command) {
            work.start();
            check('finish', finish(video));
            work.stop();
          }
          break;
        }
        final (index, handle, repeat, layout) =
            command as (int, int, int, _Pixels);
        work.start();
        final result = switch (layout) {
          _Pixels.pixelBuffer => pushPixel!(video, handle, repeat),
          _Pixels.rgba => push(
            video,
            Pointer<_Video>.fromAddress(handle),
            repeat,
          ),
          _Pixels.i420 => pushI420(
            video,
            Pointer<_Video>.fromAddress(handle),
            repeat,
          ),
          _Pixels.nv12 => pushNV12!(
            video,
            Pointer<_Video>.fromAddress(handle),
            repeat,
          ),
        };
        check(layout == _Pixels.pixelBuffer ? 'push pixel' : 'push', result);
        work.stop();
        events.send(index);
      }
      final convertUs = conversion(video);
      return (convertUs, work.elapsedMicroseconds - convertUs);
    } finally {
      input.close();
    }
  }),
  debugName: 'compose-video-encoder',
);
