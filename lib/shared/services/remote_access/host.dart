// 职责: 管理局域网监听、桌面确认、命令去重及已认证连接的订阅与主机活动。
// 关联文件:
//   lib/shared/services/remote_access/rpc.dart
//   lib/shared/services/remote_access/transport.dart
//   lib/shared/services/remote_access/pairing.dart
//   lib/shared/providers/remote_access_providers.dart

import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../../logger/app_logger.dart';
import '../../utils/random_id.dart';
import 'pairing.dart';
import 'rpc.dart';
import 'transport.dart';

final _log = AppLogger.forModule('RemoteHost');
final _random = Random.secure();

// 6 位数字便于在手机上手动输入；配对码只能用一次，且仍需在电脑上点「允许」。
String _pairingCode() => _random.nextInt(1000000).toString().padLeft(6, '0');

final class RemoteHost {
  RemoteHost({
    required this.router,
    required this.settings,
    required this.name,
    required this.authorize,
    required this.seen,
    required this.changed,
    this.addresses,
    this.setActivity,
  });

  final RemoteRouter router;
  final RemoteSettings Function() settings;
  final String Function() name;
  final Future<void> Function(PairedDevice device) authorize;
  // 已配对手机连上或断开时调用，用于刷新名称、平台和最近连接时间。
  final void Function(String device, String name, String platform) seen;
  final void Function() changed;
  // 握手时读取本机当前直连地址列表下发给手机，避免缓存过期。
  final Future<List<Uri>> Function()? addresses;
  // 仅已认证的连接需要主机保持活动，等待配对的连接不计入。
  final Future<void> Function(bool active)? setActivity;

  static const codeLifetime = Duration(minutes: 5);

  HttpServer? _server;
  int? get port => _server?.port;
  String _code = _pairingCode();
  DateTime _codeExpiresAt = DateTime.now().add(codeLifetime);
  DateTime get codeExpiresAt => _codeExpiresAt;
  PairingInvitation invitation(List<Uri> addresses) =>
      PairingInvitation(settings().id, name(), _code, addresses);

  void refreshCode() {
    _code = _pairingCode();
    _codeExpiresAt = DateTime.now().add(codeLifetime);
    changed();
  }

  final _connections = <RemoteTransport, ({String id, DateTime since})?>{};
  Map<String, DateTime> get since => {
    for (final peer in _connections.values.nonNulls) peer.id: peer.since,
  };
  Set<String> get online => since.keys.toSet();
  bool? _requestedActivity = false;
  final _receipts = <(String, String), Future<Object?>>{};
  ({String name, String platform, Completer<bool> decision})? _pending;
  ({String name, String platform})? get pending => switch (_pending) {
    null => null,
    final request => (name: request.name, platform: request.platform),
  };

  void decide(bool allow) {
    final request = _pending;
    if (request != null && !request.decision.isCompleted) {
      request.decision.complete(allow);
    }
  }

  Future<void> _syncActivity() async {
    final update = setActivity;
    if (update == null) {
      return;
    }
    final active = _connections.values.nonNulls.isNotEmpty;
    if (_requestedActivity == active) {
      return;
    }
    // 平台通道按发送顺序处理。先记录请求，避免握手和断开交错时重复申请。
    _requestedActivity = active;
    try {
      await update(active);
    } catch (error, stack) {
      if (_requestedActivity == active) {
        _requestedActivity = null;
      }
      _log.error(
        'Setting remote host activity failed active=$active',
        error: error,
        stackTrace: stack,
      );
    }
  }

  Future<void> start({InternetAddress? address, int port = 0}) async {
    final server = await HttpServer.bind(
      address ?? InternetAddress.anyIPv4,
      port,
    );
    _server = server;
    refreshCode();
    server.listen((request) async {
      if (request.uri.path != '/remote' ||
          !WebSocketTransformer.isUpgradeRequest(request)) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      try {
        final channel = WebSocketTransport(
          await WebSocketTransformer.upgrade(request),
        );
        if (server != _server) {
          await channel.close();
          return;
        }
        await _serve(channel);
      } catch (error) {
        _log.warning('Connection ended: ${error.runtimeType}');
      }
    });
  }

  Future<void> _serve(RemoteTransport channel) async {
    _connections[channel] = null;
    final subscriptions = <int, StreamSubscription<Object?>>{};
    final incoming = StreamIterator(channel.incoming);
    ({String id, String name, String platform})? peer;
    try {
      final challenge = buildRandomId('challenge');
      channel.send({
        'v': protocolVersion,
        'host': settings().id,
        'challenge': challenge,
      });
      if (!await incoming.moveNext().timeout(const Duration(seconds: 8))) {
        return;
      }
      final hello = incoming.current;
      final id = hello['device'] as String;
      final peerName = hello['name'] as String;
      final platform = hello['platform'] as String;
      final known = settings().peers[id];
      if (hello['pair'] != null &&
          (hello['pair'] != _code || DateTime.now().isAfter(_codeExpiresAt))) {
        channel.send({'error': 'expired'});
        return;
      }
      if (hello['pair'] != null && _pending == null) {
        final request = (
          name: peerName,
          platform: platform,
          decision: Completer<bool>(),
        );
        _pending = request;
        changed();
        try {
          // 配对连接只用于领取凭据。等待电脑确认时继续读，手机退出即撤下请求。
          final allowed = await Future.any([
            request.decision.future,
            incoming.moveNext().then((_) => false),
          ]).timeout(const Duration(minutes: 1), onTimeout: () => false);
          if (!allowed || !_connections.containsKey(channel)) {
            channel.send({'error': 'denied'});
            return;
          }
          final token = buildRandomId('device', length: 40);
          final now = DateTime.now();
          await authorize(
            PairedDevice(
              id,
              peerName,
              token,
              platform: platform,
              pairedAt: now,
              lastSeenAt: now,
            ),
          );
          disconnect(id);
          refreshCode();
          final announced = await _announcedAddresses();
          if (!_connections.containsKey(channel)) {
            return;
          }
          channel.send({
            'name': name(),
            'platform': Platform.operatingSystem,
            'token': token,
            if (announced.isNotEmpty) 'addresses': announced,
          });
          return;
        } finally {
          _pending = null;
          changed();
        }
      } else if (known == null ||
          hello['proof'] != deviceProof(known.token, challenge)) {
        channel.send({'error': 'denied'});
        return;
      }
      final announced = await _announcedAddresses();
      if (!_connections.containsKey(channel)) {
        return;
      }
      _connections[channel] = (id: id, since: DateTime.now());
      unawaited(_syncActivity());
      channel.send({
        'name': name(),
        'platform': Platform.operatingSystem,
        if (announced.isNotEmpty) 'addresses': announced,
      });
      peer = (id: id, name: peerName, platform: platform);
      seen(id, peerName, platform);
      changed();
      while (await incoming.moveNext() && _connections[channel]?.id == id) {
        final message = incoming.current;
        unawaited(_dispatch(channel, id, message, subscriptions));
      }
    } finally {
      if (_connections.remove(channel) != null) {
        unawaited(_syncActivity());
      }
      if (peer != null) {
        seen(peer.id, peer.name, peer.platform);
      }
      for (final subscription in subscriptions.values) {
        unawaited(subscription.cancel());
      }
      changed();
      unawaited(channel.close());
      await incoming.cancel();
    }
  }

  Future<List<String>> _announcedAddresses() async {
    final provider = addresses;
    if (provider == null) {
      return const [];
    }
    try {
      return [for (final uri in await provider()) uri.toString()];
    } catch (error) {
      _log.warning('Reading host addresses failed: ${error.runtimeType}');
      return const [];
    }
  }

  Future<void> _dispatch(
    RemoteTransport channel,
    String device,
    Params message,
    Map<int, StreamSubscription<Object?>> subscriptions,
  ) async {
    final id = message['id'];
    if (id is! int) {
      return;
    }
    void fail(Object error, StackTrace stack) {
      _log.error('RPC failed: ${error.runtimeType}', stackTrace: stack);
      if (_connections.containsKey(channel)) {
        channel.send({'id': id, 'error': 'remote.request_failed'});
      }
    }

    try {
      if (message['op'] == 'cancel') {
        await subscriptions.remove(id)?.cancel();
        return;
      }
      final name = message['name'] as String;
      final args = message['args'] as Params;
      if (message.containsKey('attachments')) {
        args['attachments'] = message['attachments'];
      }
      switch (message['op']) {
        case 'watch':
          unawaited(subscriptions.remove(id)?.cancel());
          subscriptions[id] = router.streams[name]!(args).listen(
            (data) {
              if (_connections.containsKey(channel)) {
                try {
                  channel.send({'id': id, 'data': data});
                } catch (error, stack) {
                  fail(error, stack);
                }
              }
            },
            onError: fail,
            onDone: () {
              subscriptions.remove(id);
              if (_connections.containsKey(channel)) {
                channel.send({'id': id, 'done': true});
              }
            },
          );
        case 'read':
          final bytes = await router.readers[name]!(args);
          if (_connections.containsKey(channel)) {
            channel.send({'id': id}, [bytes]);
          }
        case 'call':
          final method = router.calls[name]!;
          final Object? data;
          if (method.command) {
            final key = (device, message['commandId'] as String);
            final result = _receipts.putIfAbsent(key, () => method.run(args));
            if (_receipts.length > 256) {
              _receipts.remove(_receipts.keys.first);
            }
            try {
              data = await result;
            } catch (_) {
              if (identical(_receipts[key], result)) {
                _receipts.remove(key);
              }
              rethrow;
            }
          } else {
            data = await method.run(args);
          }
          if (_connections.containsKey(channel)) {
            channel.send({'id': id, 'data': data});
          }
        default:
          throw const FormatException('remote.invalid_operation');
      }
    } catch (error, stack) {
      fail(error, stack);
    }
  }

  // 告诉手机这是电脑主动断开，手机不再自动重连，直到用户重试或回到前台。
  void disconnect(String device, {bool revoked = false}) {
    for (final channel in _connections.keys.toList()) {
      if (_connections[channel]?.id == device) {
        _connections.remove(channel);
        channel.send({'disconnect': true, if (revoked) 'revoked': true});
        unawaited(channel.close());
      }
    }
    unawaited(_syncActivity());
    changed();
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    decide(false);
    for (final channel in _connections.keys) {
      unawaited(channel.close());
    }
    _connections.clear();
    await _syncActivity();
    await server?.close(force: true);
  }
}
