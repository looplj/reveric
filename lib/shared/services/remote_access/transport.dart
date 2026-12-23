// 职责: 在同一条 WebSocket 上传送版本化 JSON 消息与紧随其后的二进制分块。
// 关联文件:
//   lib/shared/services/remote_access/rpc.dart
//   lib/shared/services/remote_access/client.dart
//   lib/shared/services/remote_access/host.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'rpc.dart';

const protocolVersion = 1;
const _chunkSize = 256 * 1024;

// 地址可随 NSD 重新解析，用一次性挑战验证设备，避免向新地址交出长期凭据。
String deviceProof(String token, String challenge) =>
    Hmac(sha256, utf8.encode(token)).convert(utf8.encode(challenge)).toString();

abstract interface class RemoteTransport {
  Stream<Params> get incoming;
  void send(Params message, [List<Uint8List> attachments = const []]);
  Future<void> close();
}

final class WebSocketTransport implements RemoteTransport {
  WebSocketTransport(this._socket) {
    _socket.pingInterval = const Duration(seconds: 15);
  }

  final WebSocket _socket;

  static Future<WebSocketTransport> connect(
    Uri uri, {
    Future<void>? cancel,
  }) async {
    final http = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..connectionTimeout = const Duration(seconds: 4);
    var aborted = false;
    unawaited(
      cancel?.then((_) {
        aborted = true;
        http.close(force: true);
      }),
    );
    try {
      final socket = await WebSocket.connect(
        uri.toString(),
        customClient: http,
      ).timeout(const Duration(seconds: 6));
      if (aborted) {
        unawaited(socket.close());
        throw StateError('remote.cancelled');
      }
      return WebSocketTransport(socket);
    } finally {
      // 升级完成后 WebSocket 已接管连接，超时或取消时则中止仍在等待响应的请求。
      http.close(force: true);
    }
  }

  @override
  void send(Params message, [List<Uint8List> attachments = const []]) {
    _socket.add(
      jsonEncode({
        ...message,
        if (attachments.isNotEmpty)
          'sizes': [for (final bytes in attachments) bytes.length],
      }),
    );
    for (final bytes in attachments) {
      for (var start = 0; start < bytes.length; start += _chunkSize) {
        _socket.add(
          Uint8List.sublistView(
            bytes,
            start,
            min(bytes.length, start + _chunkSize),
          ),
        );
      }
    }
  }

  @override
  Stream<Params> get incoming async* {
    final frames = StreamIterator<dynamic>(_socket);
    var greeting = true;
    try {
      while (await frames.moveNext()) {
        final message = jsonDecode(frames.current as String) as Params;
        final sizes = message.remove('sizes') as List?;
        if (greeting && sizes != null) {
          throw const FormatException('remote.invalid_greeting');
        }
        greeting = false;
        if (sizes != null) {
          final attachments = <Uint8List>[];
          for (final size in sizes.cast<int>()) {
            final buffer = BytesBuilder(copy: false);
            while (buffer.length < size) {
              if (!await frames.moveNext()) {
                throw const FormatException('remote.incomplete_attachment');
              }
              buffer.add(frames.current as Uint8List);
            }
            if (buffer.length != size) {
              throw const FormatException('remote.attachment_size');
            }
            attachments.add(buffer.takeBytes());
          }
          message['attachments'] = attachments;
        }
        yield message;
      }
    } finally {
      await frames.cancel();
    }
  }

  @override
  Future<void> close() async {
    await _socket.close();
  }
}
