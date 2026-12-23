// 职责: 共享远程方法编解码、调用接口与桌面端方法注册。
// 关联文件:
//   lib/shared/services/remote_access/client.dart
//   lib/shared/services/remote_access/host.dart
//   lib/shared/services/remote_access/routes.dart

import 'dart:async';
import 'dart:typed_data';

typedef Params = Map<String, dynamic>;

final class RemoteMethod<T> {
  const RemoteMethod(this.name, this.encode, this.decode);

  final String name;
  final Object? Function(T) encode;
  final T Function(Object?) decode;
}

abstract interface class RemoteClient {
  Future<T> call<T>(
    RemoteMethod<T> method,
    Params args, {
    String? commandId,
    List<Uint8List> attachments = const [],
  });
  Stream<T> watch<T>(RemoteMethod<T> method, Params args);
  Future<Uint8List> read(String name, Params args);
}

final class RemoteRouter {
  final calls =
      <String, ({bool command, Future<Object?> Function(Params) run})>{};
  final streams = <String, Stream<Object?> Function(Params)>{};
  final readers = <String, Future<Uint8List> Function(Params)>{};

  void handle<T>(
    RemoteMethod<T> method,
    FutureOr<T> Function(Params) handler, {
    bool command = false,
  }) {
    calls[method.name] = (
      command: command,
      run: (args) async => method.encode(await handler(args)),
    );
  }

  void stream<T>(RemoteMethod<T> method, Stream<T> Function(Params) handler) {
    streams[method.name] = (args) => handler(args).map(method.encode);
  }

  void binary(String name, Future<Uint8List> Function(Params) handler) {
    readers[name] = handler;
  }
}
