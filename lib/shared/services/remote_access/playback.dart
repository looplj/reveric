// 职责: 以资源身份提供分段读取，将本机播放器的 HTTP Range 请求转发给远程设备。
// 关联文件:
//   lib/shared/services/remote_access/rpc.dart
//   lib/shared/services/remote_access/media.dart
//   lib/shared/services/remote_access/work_images.dart
//   lib/mobile/widgets/production_media_preview.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md
//   .agents/rules/performance.md

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../logger/app_logger.dart';
import '../../utils/random_id.dart';
import 'rpc.dart';

final _log = AppLogger.forModule('RemotePlayback');
const _blockSize = 512 * 1024;
final _range = RegExp(r'^bytes=(\d*)-(\d*)$');

RemoteMethod<Params> _stat(String name) =>
    RemoteMethod('$name.stat', (v) => v, (v) => v as Params);

/// 文件只能由桌面端根据资源 ID、版本或会话中的附件块解析。
void registerPlayback(
  RemoteRouter router,
  String name,
  Future<({File file, String mime})> Function(Params args) resolve,
) {
  router.handle(_stat(name), (args) async {
    final media = await resolve(args);
    return {'size': await media.file.length(), 'mime': media.mime};
  });
  router.binary(name, (args) async {
    final offset = args['offset'] as int;
    final count = args['length'] as int;
    if (offset < 0 || count <= 0 || count > _blockSize) {
      throw const FormatException('Invalid media range');
    }
    final media = await resolve(args);
    final file = await media.file.open();
    try {
      await file.setPosition(offset);
      final bytes = await file.read(count);
      if (bytes.length != count) {
        throw StateError('media.incomplete_read');
      }
      return bytes;
    } finally {
      await file.close();
    }
  });
}

/// 单个播放器独占一个回环地址。退出时关闭连接，跳播时仅保留当前分块的在途读取。
final class RemoteMediaProxy {
  RemoteMediaProxy._(this._server, this.uri);
  final HttpServer _server;
  final Uri uri;
  bool _closed = false;

  static Future<RemoteMediaProxy> open(
    RemoteClient client,
    String name,
    Params args,
  ) async {
    final stat = await client.call(_stat(name), args);
    final size = stat['size'] as int;
    final type = ContentType.parse(stat['mime'] as String);
    return serve(
      name: name,
      size: size,
      type: type,
      read: (offset, length) =>
          client.read(name, {...args, 'offset': offset, 'length': length}),
    );
  }

  /// 本地合成的音频和远端文件共用相同的回环地址及 Range 协议。
  static Future<RemoteMediaProxy> serve({
    required String name,
    required int size,
    required ContentType type,
    required Future<Uint8List> Function(int offset, int length) read,
    int blockSize = _blockSize,
    String extension = '',
  }) async {
    if (size <= 0 || blockSize <= 0) {
      throw const FormatException('Invalid media size');
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final path = '/${buildRandomId('media')}$extension';
    final proxy = RemoteMediaProxy._(
      server,
      Uri.http('127.0.0.1:${server.port}', path),
    );
    server.listen((request) async {
      final response = request.response;
      var done = false;
      var started = false;
      unawaited(
        response.done.then<void>(
          (_) => done = true,
          onError: (Object _) => done = true,
        ),
      );
      try {
        if (request.uri.path != path ||
            (request.method != 'GET' && request.method != 'HEAD')) {
          response.statusCode = HttpStatus.notFound;
          return;
        }
        response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        response.headers.contentType = type;
        final header = request.headers.value(HttpHeaders.rangeHeader);
        final range = header == null ? (0, size) : _parseRange(header, size);
        if (range == null) {
          response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$size');
          return;
        }
        final (start, end) = range;
        if (header != null) {
          response.statusCode = HttpStatus.partialContent;
          response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-${end - 1}/$size',
          );
        }
        response.contentLength = end - start;
        if (request.method == 'HEAD') {
          return;
        }
        for (
          var offset = start;
          offset < end && !done && !proxy._closed;
          offset += blockSize
        ) {
          final length = min(blockSize, end - offset);
          final bytes = await read(offset, length);
          if (done || proxy._closed) {
            return;
          }
          started = true;
          response.add(bytes);
          await response.flush();
        }
      } on SocketException {
        // 播放器拖动进度或退出时主动关闭旧请求。
      } catch (error, stack) {
        if (!done && !proxy._closed) {
          _log.error(
            'Read $name failed: ${error.runtimeType}',
            stackTrace: stack,
          );
          if (!started) {
            response.statusCode = HttpStatus.badGateway;
            response.headers.removeAll(HttpHeaders.contentRangeHeader);
            response.contentLength = 0;
          }
        }
      } finally {
        // 发送过响应头后，close 会在正文不足 Content-Length 时中止连接。
        try {
          await response.close();
        } on IOException catch (error) {
          if (!done && !proxy._closed) {
            _log.warning('Playback interrupted: ${error.runtimeType}');
          }
        }
      }
    });
    return proxy;
  }

  Future<void> close() async {
    _closed = true;
    await _server.close(force: true);
  }
}

// 内部使用左闭右开区间，HTTP 的结束位置包含最后一个字节。
(int, int)? _parseRange(String header, int size) {
  final match = _range.firstMatch(header);
  if (match == null) {
    return null;
  }
  if (match[1]!.isEmpty) {
    final suffix = int.tryParse(match[2]!);
    return suffix == null || suffix == 0 ? null : (max(0, size - suffix), size);
  }
  final start = int.tryParse(match[1]!);
  final last = match[2]!.isEmpty ? size - 1 : int.tryParse(match[2]!);
  if (start == null || last == null || start >= size || last < start) {
    return null;
  }
  return (start, min(last, size - 1) + 1);
}
