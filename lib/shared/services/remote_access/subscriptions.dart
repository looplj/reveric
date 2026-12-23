// 职责: 在远程订阅存续期间持有桌面端 Provider，取消时同步释放。
// 关联文件:
//   lib/shared/services/remote_access/rpc.dart
//   lib/shared/services/remote_access/works.dart
//   lib/shared/services/remote_access/session.dart

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

Stream<T> watchValue<T>(
  ProviderContainer container,
  ProviderListenable<T> provider,
) {
  final updates = StreamController<T>();
  updates.onListen = () {
    final subscription = container.listen(
      provider,
      (_, value) => updates.add(value),
      fireImmediately: true,
      onError: updates.addError,
    );
    updates.onCancel = subscription.close;
  };
  return updates.stream;
}

Stream<T> watchProvider<T>(
  ProviderContainer container,
  ProviderListenable<AsyncValue<T>> provider,
) => watchValue(container, provider).transform(
  StreamTransformer.fromHandlers(
    handleData: (value, sink) {
      if (value.hasError) {
        sink.addError(value.error!, value.stackTrace);
      } else if (value.hasValue) {
        sink.add(value.requireValue);
      }
    },
  ),
);
