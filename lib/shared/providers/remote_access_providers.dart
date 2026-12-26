// 职责: 在应用容器中管理局域网主机和已配对设备，将连接状态、配对请求与客户端按来源提供给业务。
// 关联文件:
//   lib/main.dart
//   lib/shared/services/remote_access/host.dart
//   lib/shared/services/remote_access/client.dart
//   lib/shared/services/remote_access/identity.dart
//   lib/shared/services/remote_access/routes.dart
//   lib/mobile/providers/tab_providers.dart

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/work_ref.dart';
import '../services/remote_access/client.dart';
import '../services/remote_access/discovery.dart';
import '../services/remote_access/host.dart';
import '../services/remote_access/identity.dart';
import '../services/remote_access/pairing.dart';
import '../services/remote_access/routes.dart';
import '../services/remote_access/rpc.dart';
import '../utils/storage_paths.dart';

// 配对信息和连接随应用容器存活。页面只监听设备列表、选中来源或在线状态。
final remoteAccessProvider = NotifierProvider<RemoteAccess, RemoteState>(
  RemoteAccess.new,
);
final remoteStartupProvider = FutureProvider<void>((ref) {
  return ref.watch(remoteAccessProvider.notifier).restore();
});

final remoteClientProvider = Provider.autoDispose
    .family<RemoteClient, SourceRef>((ref, source) {
      final client = ref.watch(
        remoteAccessProvider.select((s) => s.clients[source.sourceId]),
      );
      if (client == null) {
        throw StateError('workspace.source_unavailable');
      }
      return client;
    });

final remoteOnlineProvider = Provider.autoDispose.family<bool, SourceRef>((
  ref,
  source,
) {
  return ref.watch(
    remoteAccessProvider.select((s) => s.online.contains(source.sourceId)),
  );
});

final class RemoteState {
  const RemoteState({
    this.name = '',
    this.peers = const {},
    this.clients = const {},
    this.online = const {},
    this.links = const {},
    this.since = const {},
    this.activeAddresses = const {},
    this.addresses = const [],
    this.hostEnabled = false,
    this.writeFailed = false,
    this.pending,
    this.invitation,
    this.invitationExpiresAt,
  });

  final String name;
  // 电脑上是已配对的手机，手机上是已配对的电脑。
  final Map<String, PairedDevice> peers;
  final Map<String, RemoteClient> clients;
  final Set<String> online;
  // 仅手机端：每台电脑的连接状态。
  final Map<String, RemoteLink> links;
  // 当前连接开始的时间，按对端设备 id。
  final Map<String, DateTime> since;
  // 仅手机端：当前实际连上的地址，按电脑设备 id。
  final Map<String, Uri> activeAddresses;
  final List<Uri> addresses;
  final bool hostEnabled;
  final bool writeFailed;
  final ({String name, String platform})? pending;
  final PairingInvitation? invitation;
  final DateTime? invitationExpiresAt;
}

class RemoteAccess extends Notifier<RemoteState> {
  static const _activityChannel = MethodChannel('reveric/remote_activity');

  final _discovery = RemoteDiscovery();
  final _clients = <String, RemoteConnection>{};
  final _router = RemoteRouter();
  late RemoteSettings _settings;
  PairingAttempt? _pairing;
  String _name = '';
  late final _file = File(
    p.join(RevericPaths.supportRoot, 'remote_access.json'),
  );
  Future<void> _writes = Future.value();
  bool _writeFailed = false;
  late final _host = RemoteHost(
    router: _router,
    settings: () => _settings,
    name: () => _name,
    authorize: (device) => _save((settings) => settings.withPeer(device)),
    seen: (id, name, platform) => _updatePeer(
      id,
      (peer) => peer.copyWith(
        name: name,
        platform: platform,
        lastSeenAt: DateTime.now(),
      ),
    ),
    changed: _publish,
    addresses: _currentAddresses,
    setActivity: Platform.isMacOS
        ? (active) => _activityChannel.invokeMethod<void>('setActive', active)
        : null,
  );
  bool _registered = false;
  List<Uri> _addresses = const [];
  bool _active = true;

  @override
  RemoteState build() {
    ref.onDispose(close);
    return const RemoteState();
  }

  Future<void> restore() async {
    _settings = await RemoteSettings.load(_file);
    _name = _settings.name ?? await defaultDeviceName();
    if (!ref.mounted) {
      return;
    }
    if (Platform.isIOS || Platform.isAndroid) {
      for (final peer in _settings.peers.values) {
        _connect(peer);
      }
    } else if (_settings.hostEnabled) {
      await _start();
    }
    _publish();
  }

  void _publish() {
    if (!ref.mounted) {
      return;
    }
    state = RemoteState(
      name: _name,
      peers: _settings.peers,
      clients: {..._clients},
      online: {
        ..._host.online,
        for (final client in _clients.values)
          if (client.online) client.host.id,
      },
      links: {
        for (final client in _clients.values) client.host.id: client.link,
      },
      since: {
        ..._host.since,
        for (final client in _clients.values) client.host.id: ?client.since,
      },
      activeAddresses: {
        for (final client in _clients.values)
          client.host.id: ?client.activeAddress,
      },
      addresses: _addresses,
      hostEnabled: _host.port != null,
      writeFailed: _writeFailed,
      pending: _host.pending,
      invitation: _addresses.isEmpty ? null : _host.invitation(_addresses),
      invitationExpiresAt: _host.codeExpiresAt,
    );
    if (_clients.isNotEmpty) {
      _updateDiscovery();
    }
  }

  // 用户移除设备、确认配对和连接状态更新可先后触发，按提交顺序更新同一份授权文件。
  Future<void> _save(RemoteSettings Function(RemoteSettings) update) {
    final saved = _writes.then((_) async {
      final next = update(_settings);
      await next.save(_file);
      _settings = next;
      _writeFailed = false;
      _publish();
    });
    _writes = saved.catchError((Object _) {
      _writeFailed = true;
      _publish();
    });
    return saved;
  }

  // 只更新仍在列表中的设备，避免连接断开的回调把刚撤销的设备写回去。
  void _updatePeer(String id, PairedDevice Function(PairedDevice) change) {
    _save((settings) {
      final peer = settings.peers[id];
      return peer == null ? settings : settings.withPeer(change(peer));
    }).ignore();
  }

  Future<void> _start() async {
    if (!_registered) {
      registerRemoteRoutes(_router, ref.container);
      _registered = true;
    }
    try {
      await _host.start(port: remotePort);
      _addresses = await remoteAddresses(_host.port!);
      if (!ref.mounted) {
        await _host.stop();
        return;
      }
      await _discovery.publish(_settings.id, _host.port!);
    } catch (_) {
      await _host.stop();
      rethrow;
    }
  }

  Future<void> enable(bool enabled) async {
    if (enabled) {
      await _start();
      try {
        await _save((settings) => settings.withHostEnabled(true));
      } catch (_) {
        await close();
        rethrow;
      }
    } else {
      await _save((settings) => settings.withHostEnabled(false));
      await close();
    }
    _publish();
  }

  Future<void> rename(String name) async {
    await _save((settings) => settings.withName(name));
    _name = name;
    for (final client in _clients.values) {
      client.name = name;
    }
    _publish();
  }

  Future<PairedDevice> pair(PairingInvitation invitation) async {
    final attempt = _pairing = PairingAttempt();
    final PairedDevice peer;
    try {
      peer = await pairDevice(
        invitation,
        _settings.id,
        _name,
        attempt: attempt,
      );
    } finally {
      if (identical(_pairing, attempt)) {
        _pairing = null;
      }
    }
    await _save((settings) => settings.withPeer(peer));
    _connect(peer);
    _publish();
    return peer;
  }

  void cancelPairing() => _pairing?.cancel();

  void _connect(PairedDevice peer) {
    _clients.remove(peer.id)?.close();
    late final RemoteConnection client;
    client = RemoteConnection(
      _settings.id,
      peer,
      () => _clientChanged(client),
      name: _name,
    );
    _clients[peer.id] = client;
    unawaited(client.connect());
  }

  // 客户端连上或断开后会换一份电脑记录（名称、地址、最近连接时间），需要写回文件。
  void _clientChanged(RemoteConnection client) {
    final peer = client.host;
    if (!identical(_settings.peers[peer.id], peer)) {
      _updatePeer(peer.id, (_) => peer);
    }
    _publish();
  }

  Future<void> remove(String id) async {
    await _save((settings) => settings.withoutPeer(id));
    final client = _clients.remove(id);
    if (client == null) {
      _host.disconnect(id, revoked: true);
    } else {
      client.close();
      _publish();
      _updateDiscovery();
    }
  }

  Future<List<Uri>> _currentAddresses() async {
    final port = _host.port;
    if (port == null) {
      return const [];
    }
    final current = await remoteAddresses(port);
    if (ref.mounted && _host.port == port && !_sameAddresses(_addresses, current)) {
      _addresses = current;
      _publish();
    }
    return current;
  }

  Future<void> refreshAddresses() async {
    final port = _host.port;
    if (port != null) {
      _addresses = await remoteAddresses(port);
      _publish();
    }
  }

  Future<void> refreshInvitation() async {
    _host.refreshCode();
    await refreshAddresses();
  }

  void decide(bool allow) => _host.decide(allow);

  void disconnect(String id) => _host.disconnect(id);

  void reconnect(String id) => unawaited(_clients[id]?.connect());

  void setForeground(bool active) {
    _active = active;
    for (final client in _clients.values) {
      client.setForeground(active);
    }
    _updateDiscovery();
  }

  bool _searching(RemoteConnection client) =>
      !client.online && !client.denied && !client.released;

  void _updateDiscovery() {
    if (!_active || !_clients.values.any(_searching)) {
      unawaited(_discovery.stop());
      return;
    }
    unawaited(
      _discovery.browse((id, address) {
        final client = _clients[id];
        if (client != null && _searching(client)) {
          client.discovered = address;
          unawaited(client.connect());
        }
      }),
    );
  }

  Future<void> close() async {
    cancelPairing();
    for (final client in _clients.values) {
      client.close();
    }
    _clients.clear();
    _addresses = const [];
    await _host.stop();
    await _discovery.stop();
  }
}

bool _sameAddresses(List<Uri> a, List<Uri> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}
