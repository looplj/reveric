// 职责: 测试用 RemoteClient 桩实现 — 按远程方法名分发 watch 流，供本地与远端来源隔离测试复用。
// 关联文件:
//   lib/shared/services/remote_access/rpc.dart
//   lib/shared/providers/remote_access_providers.dart

import 'dart:typed_data';

import 'package:reveric/shared/services/remote_access/rpc.dart';

class FakeRemoteClient implements RemoteClient {
  const FakeRemoteClient({this.streams = const {}});

  final Map<String, Stream<Object?> Function(Params)> streams;

  @override
  Stream<T> watch<T>(RemoteMethod<T> method, Params args) {
    final handler = streams[method.name];
    if (handler == null) {
      throw StateError('Unexpected remote watch: ${method.name}');
    }
    return handler(args).cast<T>();
  }

  @override
  Future<T> call<T>(
    RemoteMethod<T> method,
    Params args, {
    String? commandId,
    List<Uint8List> attachments = const [],
  }) => throw UnimplementedError('Unexpected remote call: ${method.name}');

  @override
  Future<Uint8List> read(String name, Params args) =>
      throw UnimplementedError('Unexpected remote read: $name');
}
