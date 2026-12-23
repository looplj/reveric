// 职责: 扫码配对、多地址错峰并发直连、关联远程回执，在重连时只恢复仍被监听的订阅。
// 关联文件:
//   lib/shared/services/remote_access/discovery.dart
//   lib/shared/services/remote_access/rpc.dart
//   lib/shared/services/remote_access/pairing.dart
//   lib/shared/services/remote_access/transport.dart
//   lib/shared/providers/remote_access_providers.dart

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../logger/app_logger.dart';
import 'discovery.dart';
import 'pairing.dart';
import 'rpc.dart';
import 'transport.dart';

final _log = AppLogger.forModule('RemoteClient');
const _defaultStaggerDelay = Duration(milliseconds: 300);

class AccessDenied implements Exception {}

class InvitationExpired implements Exception {}

class PairingCancelled implements Exception {}

/// 一次扫码或手动配对可尝试多个地址。离开等待页时同时停止当前握手和后续尝试。
final class PairingAttempt {
  RemoteTransport? _channel;
  void Function()? _onCancel;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _onCancel?.call();
    unawaited(_channel?.close());
  }

  void _check() {
    if (_cancelled) {
      throw PairingCancelled();
    }
  }
}

// disconnected 表示电脑主动断开，不自动重连；offline 表示多次重试仍连不上，仍在后台重试。
enum RemoteLink { online, connecting, offline, disconnected, denied }

/// 按优先顺序整理候选直连地址：mDNS 发现地址优先，其次局域网，再其次 Tailscale 及其他地址，去重。
List<Uri> orderRemoteAddresses(List<Uri> addresses, {Uri? discovered}) {
  final lan = <Uri>[];
  final other = <Uri>[];
  final seen = <Uri>{};

  void add(Uri uri, {bool preferLan = false}) {
    if (!seen.add(uri)) {
      return;
    }
    if (preferLan || isLanUri(uri)) {
      lan.add(uri);
    } else {
      other.add(uri);
    }
  }

  if (discovered != null) {
    add(discovered, preferLan: true);
  }
  for (final uri in addresses) {
    add(uri);
  }
  return [...lan, ...other];
}

typedef _Dialed = ({
  Uri address,
  RemoteTransport channel,
  StreamIterator<Params> messages,
  String host,
  String challenge,
});

Future<_Dialed> _dial(
  Uri address,
  String? expectedHost, {
  Future<void>? cancel,
}) async {
  final channel = await WebSocketTransport.connect(address, cancel: cancel);
  final messages = StreamIterator(channel.incoming);
  var cancelled = false;
  var handedOff = false;
  unawaited(
    cancel?.then((_) {
      cancelled = true;
      if (!handedOff) {
        unawaited(channel.close());
      }
    }),
  );
  try {
    if (cancelled) {
      throw StateError('remote.cancelled');
    }
    if (!await messages.moveNext().timeout(const Duration(seconds: 6)) ||
        (expectedHost != null && messages.current['host'] != expectedHost) ||
        messages.current['v'] != protocolVersion) {
      throw StateError('remote.wrong_host');
    }
    if (cancelled) {
      throw StateError('remote.cancelled');
    }
    handedOff = true;
    return (
      address: address,
      channel: channel,
      messages: messages,
      host: messages.current['host'] as String,
      challenge: messages.current['challenge'] as String,
    );
  } catch (_) {
    unawaited(channel.close());
    unawaited(messages.cancel());
    rethrow;
  }
}

/// 错峰并发探测候选地址：先拨高优先级地址，若未在 [staggerDelay] 内完成或提前失败，再拨下一个；
/// 首个通过 hostId 与协议版本校验的连接胜出，其余在途连接立即中止。
Future<_Dialed> _dialAny(
  List<Uri> addresses,
  String? expectedHost, {
  Duration staggerDelay = _defaultStaggerDelay,
  PairingAttempt? attempt,
  void Function(void Function()? cancel)? onCancel,
}) async {
  attempt?._check();
  if (addresses.isEmpty) {
    throw StateError('remote.unreachable');
  }
  final result = Completer<_Dialed>();
  final cancels = <void Function()>[];
  Timer? stagger;
  var next = 0;
  var inFlight = 0;
  var settled = false;
  Object? lastError;
  StackTrace? lastStack;

  void cancelAll({void Function()? except}) {
    stagger?.cancel();
    stagger = null;
    for (final cancel in cancels.toList()) {
      if (!identical(cancel, except)) {
        cancel();
      }
    }
    cancels.clear();
  }

  void abort(Object error) {
    if (settled) {
      return;
    }
    settled = true;
    cancelAll();
    if (!result.isCompleted) {
      result.completeError(error);
    }
  }

  void startNext() {
    if (settled || next >= addresses.length) {
      return;
    }
    stagger?.cancel();
    final address = addresses[next++];
    inFlight++;
    if (next < addresses.length) {
      stagger = Timer(staggerDelay, startNext);
    }
    var cancelled = false;
    final cancelToken = Completer<void>();
    void cancelThis() {
      cancelled = true;
      if (!cancelToken.isCompleted) {
        cancelToken.complete();
      }
    }

    cancels.add(cancelThis);
    _dial(address, expectedHost, cancel: cancelToken.future).then(
      (dialed) {
        if (settled || cancelled) {
          unawaited(dialed.channel.close());
          unawaited(dialed.messages.cancel());
          return;
        }
        settled = true;
        cancelAll(except: cancelThis);
        result.complete(dialed);
      },
      onError: (Object error, StackTrace stack) {
        inFlight--;
        cancels.remove(cancelThis);
        if (settled) {
          return;
        }
        lastError = error;
        lastStack = stack;
        if (next < addresses.length) {
          startNext();
        } else if (inFlight == 0) {
          settled = true;
          stagger?.cancel();
          result.completeError(
            lastError ?? StateError('remote.unreachable'),
            lastStack ?? StackTrace.current,
          );
        }
      },
    );
  }

  attempt?._onCancel = () => abort(PairingCancelled());
  onCancel?.call(() => abort(StateError('remote.closed')));
  startNext();
  try {
    return await result.future;
  } finally {
    stagger?.cancel();
    if (attempt != null) {
      attempt._onCancel = null;
    }
    onCancel?.call(null);
  }
}

Future<Params> _authenticate(
  _Dialed dialed,
  String device,
  String name, {
  String? pair,
  String? token,
  PairingAttempt? attempt,
}) async {
  try {
    attempt?._channel = dialed.channel;
    attempt?._check();
    dialed.channel.send({
      'device': device,
      'name': name,
      'platform': Platform.operatingSystem,
      'pair': ?pair,
      if (token != null) 'proof': deviceProof(token, dialed.challenge),
    });
    if (!await dialed.messages.moveNext().timeout(
      Duration(seconds: pair == null ? 8 : 70),
    )) {
      throw StateError('remote.closed');
    }
    if (dialed.messages.current['error'] == 'expired') {
      throw InvitationExpired();
    }
    if (dialed.messages.current.containsKey('error')) {
      throw AccessDenied();
    }
    return dialed.messages.current;
  } catch (_) {
    unawaited(dialed.channel.close());
    unawaited(dialed.messages.cancel());
    rethrow;
  }
}

Future<PairedDevice> pairDevice(
  PairingInvitation invitation,
  String device,
  String name, {
  PairingAttempt? attempt,
  Duration staggerDelay = _defaultStaggerDelay,
}) async {
  final candidates = orderRemoteAddresses(invitation.addresses);
  try {
    final dialed = await _dialAny(
      candidates,
      invitation.id,
      staggerDelay: staggerDelay,
      attempt: attempt,
    );
    final response = await _authenticate(
      dialed,
      device,
      name,
      pair: invitation.code,
      attempt: attempt,
    );
    unawaited(dialed.channel.close());
    await dialed.messages.cancel();
    attempt?._check();
    final now = DateTime.now();
    return PairedDevice(
      dialed.host,
      response['name'] as String,
      response['token'] as String,
      platform: response['platform'] as String,
      addresses: mergeRemoteAddresses(
        parseRemoteAddresses(response['addresses']),
        dialed.address,
      ),
      pairedAt: now,
      lastSeenAt: now,
    );
  } on PairingCancelled {
    rethrow;
  } on AccessDenied {
    rethrow;
  } on InvitationExpired {
    rethrow;
  } catch (error) {
    attempt?._check();
    _log.warning('Pair connection failed: ${error.runtimeType}');
    throw StateError('remote.unreachable');
  }
}

final class RemoteConnection implements RemoteClient {
  RemoteConnection(
    this.device,
    this.host,
    this.changed, {
    required this.name,
    this.staggerDelay = _defaultStaggerDelay,
  });

  final String device;
  // 连上或断开时更新电脑的名称、平台、地址列表和最近连接时间，调用方在 changed 中保存。
  PairedDevice host;
  final void Function() changed;
  String name;
  final Duration staggerDelay;

  RemoteTransport? _channel;
  void Function()? _cancelDial;
  final _pending = <int, Completer<Params>>{};
  final _streams =
      <int, ({Params request, StreamController<Object?> controller})>{};
  int _nextId = 0;
  bool _active = true;
  bool _closed = false;

  void setForeground(bool active) {
    _active = active;
    if (!active) {
      _retry?.cancel();
    } else if (!denied) {
      unawaited(connect());
    }
  }

  bool _connecting = false;
  bool denied = false;
  // 电脑主动断开后不再自动重连，直到用户重试或应用回到前台。
  bool released = false;
  int _failures = 0;
  DateTime? since;
  Uri? activeAddress;
  bool get online => _channel != null;
  RemoteLink get link => online
      ? RemoteLink.online
      : denied
      ? RemoteLink.denied
      : released
      ? RemoteLink.disconnected
      : _failures < 3
      ? RemoteLink.connecting
      : RemoteLink.offline;
  Uri? discovered;
  Timer? _retry;

  Future<void> connect() {
    released = false;
    return _attempt();
  }

  Future<void> _attempt() async {
    if (_closed || _connecting || online) {
      return;
    }
    final candidates = orderRemoteAddresses(
      host.addresses,
      discovered: discovered,
    );
    if (candidates.isEmpty) {
      return;
    }
    _retry?.cancel();
    _connecting = true;
    try {
      final dialed = await _dialAny(
        candidates,
        host.id,
        staggerDelay: staggerDelay,
        onCancel: (cancel) => _cancelDial = cancel,
      );
      if (_closed) {
        unawaited(dialed.channel.close());
        await dialed.messages.cancel();
        return;
      }
      final response = await _authenticate(
        dialed,
        device,
        name,
        token: host.token,
      );
      if (_closed) {
        unawaited(dialed.channel.close());
        await dialed.messages.cancel();
        return;
      }
      _channel = dialed.channel;
      activeAddress = dialed.address;
      discovered = null;
      denied = false;
      _failures = 0;
      since = DateTime.now();
      host = host.copyWith(
        name: response['name'] as String,
        platform: response['platform'] as String,
        addresses: mergeRemoteAddresses(
          parseRemoteAddresses(response['addresses']),
          dialed.address,
        ),
        lastSeenAt: since,
      );
      for (final stream in _streams.values) {
        dialed.channel.send(stream.request);
      }
      changed();
      unawaited(_listen(dialed.messages));
    } on AccessDenied {
      if (_closed) {
        return;
      }
      denied = true;
      changed();
    } catch (error) {
      if (_closed) {
        return;
      }
      if (_failures == 0) {
        _log.warning('Connection failed: ${error.runtimeType}');
      }
      _failures++;
      _schedule();
      changed();
    } finally {
      _cancelDial = null;
      _connecting = false;
    }
  }

  void _schedule() {
    if (!_closed && _active && !released && !denied) {
      _retry = Timer(const Duration(seconds: 5), _attempt);
    }
  }

  Future<void> _listen(StreamIterator<Params> messages) async {
    try {
      while (await messages.moveNext()) {
        final message = messages.current;
        if (message['disconnect'] == true) {
          denied = message['revoked'] == true;
          released = !denied;
          continue;
        }
        final id = message['id'] as int;
        final controller = _streams[id]?.controller;
        if (controller == null) {
          _pending.remove(id)?.complete(message);
        } else if (message['done'] == true) {
          _streams.remove(id);
          unawaited(controller.close());
        } else if (message['error'] != null) {
          controller.addError(StateError(message['error'] as String));
        } else {
          controller.add(message['data']);
        }
      }
    } catch (error) {
      _log.warning('Disconnected: ${error.runtimeType}');
    } finally {
      _disconnect();
      _schedule();
    }
  }

  void _disconnect() {
    final channel = _channel;
    if (channel != null) {
      host = host.copyWith(lastSeenAt: DateTime.now());
    }
    _channel = null;
    activeAddress = null;
    since = null;
    unawaited(channel?.close());
    for (final pending in _pending.values) {
      pending.completeError(StateError('workspace.source_unavailable'));
    }
    _pending.clear();
    if (!_closed) {
      changed();
    }
  }

  Future<Params> _request(
    Params request, [
    List<Uint8List> attachments = const [],
  ]) async {
    final channel = _channel;
    if (channel == null) {
      throw StateError('workspace.source_unavailable');
    }
    final id = ++_nextId;
    final response = _pending[id] = Completer<Params>();
    try {
      channel.send({'id': id, ...request}, attachments);
      final message = await response.future;
      if (message['error'] != null) {
        throw StateError(message['error'] as String);
      }
      return message;
    } finally {
      _pending.remove(id);
    }
  }

  @override
  Future<T> call<T>(
    RemoteMethod<T> method,
    Params args, {
    String? commandId,
    List<Uint8List> attachments = const [],
  }) async {
    final message = await _request({
      'op': 'call',
      'name': method.name,
      'args': args,
      'commandId': ?commandId,
    }, attachments);
    return method.decode(message['data']);
  }

  @override
  Future<Uint8List> read(String name, Params args) async {
    final message = await _request({'op': 'read', 'name': name, 'args': args});
    return (message['attachments'] as List<Uint8List>).single;
  }

  @override
  Stream<T> watch<T>(RemoteMethod<T> method, Params args) {
    final id = ++_nextId;
    final request = <String, dynamic>{
      'op': 'watch',
      'id': id,
      'name': method.name,
      'args': args,
    };
    final controller = StreamController<Object?>();
    controller.onListen = () {
      if (_closed) {
        controller.addError(StateError('workspace.source_unavailable'));
        unawaited(controller.close());
        return;
      }
      _streams[id] = (request: request, controller: controller);
      _channel?.send(request);
    };
    controller.onCancel = () {
      if (_streams.remove(id) != null) {
        _channel?.send({'op': 'cancel', 'id': id});
      }
    };
    return controller.stream.map(method.decode);
  }

  void close() {
    _closed = true;
    _retry?.cancel();
    _cancelDial?.call();
    _disconnect();
    for (final stream in _streams.values) {
      unawaited(stream.controller.close());
    }
    _streams.clear();
  }
}
