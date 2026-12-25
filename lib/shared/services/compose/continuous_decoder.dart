// 职责: 在 Apple 平台按需从独立 FFmpegKit 会话读取连续的原始视频帧。
// 关联文件:
//   lib/shared/services/compose/frame_decoder.dart
//   lib/shared/services/production/ffmpeg_runner.dart
//   lib/shared/services/production/runtime.dart

import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_session.dart';

import '../../logger/app_logger.dart';
import '../../models/production/media.dart';
import '../production/ffmpeg_runner.dart';
import '../production/runtime.dart';

final _log = AppLogger.forModule('ComposeDecode');

/// 同一导出只开一个连续读会话。Apple 插件把 ffmpegExecute 派发到并发队列。
/// 若在普通编码队列中持有该会话，写满管道后会等下一块读取，而下一块又
/// 在等该队列完成当前块的编码。独立会话有自己的 ID，不占用主令牌的 bind。
class ContinuousDecoder {
  ContinuousDecoder._(this._path, this._reader, this._sessionId);

  final String _path;
  final Pointer<Void> _reader;
  final int _sessionId;
  late final Future<void> _completed;
  bool _finished = false;
  Object? _failure;
  Future<void>? _stopping;
  Future<void>? _closing;
  final _messages = ReceivePort();
  final _ready = Completer<SendPort>();
  final _exited = Completer<void>();
  Completer<TransferableTypedData?>? _pending;

  static Future<ContinuousDecoder> open(List<String> arguments) async {
    await initializeMediaRuntime();
    final path = await FFmpegKitConfig.registerNewFFmpegPipe();
    if (path == null || path.isEmpty) {
      throw StateError('FFmpegKit failed to create a FIFO');
    }
    Pointer<Void> guard = nullptr;
    Pointer<Void> reader = nullptr;
    try {
      final args = ffmpegSessionArguments(['-y', ...arguments, path]);
      final session = await FFmpegSession.create(args);
      final id = session.getSessionId();
      if (id == null) {
        throw StateError('FFmpegKit failed to create a decoder');
      }
      // Darwin 上以读写方式持有管道，避免读端在写端启动前阻塞或误判 EOF。
      // 即使 FFmpeg 在打开输出前失败，会话结束时关闭 guard 也会唤醒 fread。
      guard = _open(path, 'r+');
      reader = _open(path, 'rb');
      final stream = ContinuousDecoder._(path, reader, id);
      await stream._startReader();
      stream._completed = stream._run(session, args, guard);
      return stream;
    } catch (_) {
      if (reader != nullptr) {
        _close(reader);
      }
      if (guard != nullptr) {
        _close(guard);
      }
      await FFmpegKitConfig.closeFFmpegPipe(path);
      rethrow;
    }
  }

  Future<void> _startReader() async {
    final port = _messages.sendPort;
    _messages.listen((message) {
      if (message is SendPort) {
        _ready.complete(message);
      } else if (message is TransferableTypedData) {
        _pending!.complete(message);
        _pending = null;
      } else if (message == null) {
        // onExit 与数据共用有序端口，退出后才允许关闭 FILE*。
        if (!_ready.isCompleted) {
          _ready.completeError(
            _failure ?? StateError('Decoder reader failed to start'),
          );
        }
        _pending?.complete(null);
        _pending = null;
        _messages.close();
        _exited.complete();
      } else {
        _failure = StateError('Decoder reader exited: $message');
      }
    });
    try {
      await Isolate.spawn(
        _readFrames,
        (_reader.address, port),
        onError: port,
        onExit: port,
      );
      await _ready.future;
    } catch (_) {
      _messages.close();
      rethrow;
    }
  }

  Future<void> _run(
    FFmpegSession session,
    List<String> args,
    Pointer<Void> guard,
  ) async {
    try {
      await FFmpegKitConfig.ffmpegExecute(session);
      if (_stopping == null) {
        await readFfmpegSessionOutput(
          session,
          probe: false,
          cancellation: MediaCancellation(),
          arguments: args,
        );
      }
    } catch (error) {
      _failure = error;
    } finally {
      _finished = true;
      _close(guard);
    }
  }

  Future<void> _cancel() async {
    if (!_finished) {
      try {
        await FFmpegKit.cancel(_sessionId);
      } catch (error, trace) {
        _log.error(
          'Cancel continuous decoder session=$_sessionId',
          error: error,
          stackTrace: trace,
        );
      }
    }
  }

  /// 调用方串行等待每次读取或释放。背压由 FIFO 容量限定，跳过的帧不传回 UI。
  Future<Uint8List> read(
    int frameBytes,
    int skip,
    MediaCancellation token,
  ) async {
    void stop() {
      _stopping ??= _cancel();
    }

    if (skip < 0 || frameBytes <= 0) {
      throw ArgumentError(
        'Expected nonnegative skip and positive RGBA frame size',
      );
    }
    final commands = await _ready.future;
    if (_closing != null || _pending != null) {
      throw StateError('Decoder closed or already reading');
    }
    token.addCancelListener(stop);
    try {
      TransferableTypedData? bytes;
      if (!_exited.isCompleted) {
        final pending = _pending = Completer<TransferableTypedData?>();
        commands.send((frameBytes, skip));
        bytes = await pending.future;
      }
      if (token.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      final failure = _failure;
      if (failure != null) {
        throw failure;
      }
      if (bytes == null) {
        throw StateError('Unexpected end of RGBA input');
      }
      return bytes.materialize().asUint8List();
    } finally {
      token.removeCancelListener(stop);
    }
  }

  Future<void> close() => _closing ??= _shutdown();

  Future<void> _shutdown() async {
    try {
      // FFmpeg 可正阻塞在 write，单独 cancel 无法令 write 返回。
      // 保持读端直到原生调用结束，确保中途退出不会留下会话或触发 SIGPIPE。
      await (_stopping ??= _cancel());
      (await _ready.future).send(null);
      await _exited.future;
      if (!_finished) {
        // 读端异常退出时主会话依然需要排空。正常退出时 guard 已关闭。
        await _drain(_reader.address);
      }
      await _completed;
    } finally {
      _close(_reader);
      await FFmpegKitConfig.closeFFmpegPipe(_path);
    }
  }
}

final _libc = DynamicLibrary.process();
final _fopen = _libc
    .lookupFunction<
      Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>),
      Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>)
    >('fopen');
final _close = _libc
    .lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>(
      'fclose',
    );
final _fread = _libc
    .lookupFunction<
      UintPtr Function(Pointer<Uint8>, UintPtr, UintPtr, Pointer<Void>),
      int Function(Pointer<Uint8>, int, int, Pointer<Void>)
    >('fread');

Pointer<Void> _open(String path, String mode) => using((arena) {
  final file = _fopen(
    path.toNativeUtf8(allocator: arena),
    mode.toNativeUtf8(allocator: arena),
  );
  if (file == nullptr) {
    throw StateError('Cannot open decoder FIFO ($mode)');
  }
  return file;
});

// 按需给一帧额度，发送后最多预读一帧并等下一次请求。复用工作 isolate 和
// 缓冲区，跳过的连续帧只在原地覆盖，不进入主 isolate。
Future<void> _readFrames((int, SendPort) args) async {
  final (address, port) = args;
  final file = Pointer<Void>.fromAddress(address);
  final input = ReceivePort();
  port.send(input.sendPort);
  Pointer<Uint8> data = nullptr;
  int bytes = 0;
  try {
    await for (final request in input) {
      if (request == null) {
        break;
      }
      final (length, skip) = request as (int, int);
      if (data == nullptr) {
        bytes = length;
        data = malloc<Uint8>(bytes);
        if (_fread(data, 1, bytes, file) != bytes) {
          return;
        }
      }
      if (length != bytes) {
        throw StateError('RGBA frame size changed');
      }
      for (var i = 0; i < skip; i++) {
        if (_fread(data, 1, bytes, file) != bytes) {
          return;
        }
      }
      port.send(TransferableTypedData.fromList([data.asTypedList(bytes)]));
      if (_fread(data, 1, bytes, file) != bytes) {
        return;
      }
    }
  } finally {
    input.close();
    if (data != nullptr) {
      malloc.free(data);
    }
  }
}

Future<void> _drain(int address) => Isolate.run(() {
  final file = Pointer<Void>.fromAddress(address);
  const bytes = 65536;
  final buffer = malloc<Uint8>(bytes);
  try {
    while (_fread(buffer, 1, bytes, file) == bytes) {
      // 读至 EOF。
    }
  } finally {
    malloc.free(buffer);
  }
});
