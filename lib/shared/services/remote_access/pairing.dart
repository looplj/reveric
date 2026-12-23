// 职责: 描述扫码配对邀请、本机名称和已配对设备，在应用私有目录中单独保存，避免随作品备份迁移。
// 关联文件:
//   lib/shared/utils/storage_paths.dart
//   lib/shared/services/remote_access/identity.dart
//   lib/shared/services/remote_access/host.dart
//   lib/shared/providers/remote_access_providers.dart

import 'dart:convert';
import 'dart:io';

import 'package:uuid/uuid.dart';

import '../../logger/app_logger.dart';
import 'rpc.dart';
import 'transport.dart';

final _log = AppLogger.forModule('RemoteAccess');

const remotePort = 42761;

/// 校验远程访问 WebSocket 地址：支持 ws/wss、IP 或域名，路径固定为 `/remote`。
bool isValidRemoteAddress(Uri uri) {
  return (uri.scheme == 'ws' || uri.scheme == 'wss') &&
      uri.hasAuthority &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      uri.path == '/remote';
}

/// 解析地址列表字段，忽略非法条目并去重。
List<Uri> parseRemoteAddresses(Object? raw) {
  if (raw is! List) {
    return const [];
  }
  final result = <Uri>[];
  final seen = <Uri>{};
  for (final item in raw) {
    if (item is! String) {
      continue;
    }
    final uri = Uri.tryParse(item);
    if (uri != null && isValidRemoteAddress(uri) && seen.add(uri)) {
      result.add(uri);
    }
  }
  return result;
}

/// 以服务端公布的地址列表为准，若当前连通地址不在其中（例如手动输入的其他 VPN 地址）则保留在末尾。
List<Uri> mergeRemoteAddresses(List<Uri> announced, Uri connected) {
  final result = <Uri>[];
  final seen = <Uri>{};
  for (final uri in announced) {
    if (isValidRemoteAddress(uri) && seen.add(uri)) {
      result.add(uri);
    }
  }
  if (seen.add(connected)) {
    result.add(connected);
  }
  return result;
}

final class PairingInvitation {
  const PairingInvitation(this.id, this.name, this.code, this.addresses);

  /// 手动输入只有 IP 和配对码，电脑的 id 和名称在握手时取得。
  factory PairingInvitation.manual(InternetAddress ip, String code) =>
      PairingInvitation(null, null, code, [
        Uri(scheme: 'ws', host: ip.address, port: remotePort, path: '/remote'),
      ]);

  final String? id;
  final String? name;
  final String code;
  final List<Uri> addresses;

  String encode() => jsonEncode({
    'reveric': protocolVersion,
    'id': id,
    'name': name,
    'code': code,
    'addresses': addresses.map((uri) => uri.toString()).toList(),
  });

  factory PairingInvitation.parse(String raw) {
    final json = jsonDecode(raw) as Params;
    final addresses = (json['addresses'] as List)
        .cast<String>()
        .map(Uri.parse)
        .toList();
    if (json['reveric'] != protocolVersion ||
        addresses.isEmpty ||
        addresses.any((uri) => !isValidRemoteAddress(uri))) {
      throw const FormatException('remote.invalid_invitation');
    }
    return PairingInvitation(
      json['id'] as String,
      json['name'] as String,
      json['code'] as String,
      addresses,
    );
  }
}

// 电脑上保存手机，手机上保存电脑；只有手机记录电脑的直连地址列表。
final class PairedDevice {
  const PairedDevice(
    this.id,
    this.name,
    this.token, {
    required this.platform,
    this.addresses = const [],
    this.pairedAt,
    this.lastSeenAt,
  });

  final String id;
  final String name;
  final String token;
  final String platform;
  final List<Uri> addresses;
  final DateTime? pairedAt;
  final DateTime? lastSeenAt;

  PairedDevice copyWith({
    String? name,
    String? platform,
    List<Uri>? addresses,
    DateTime? lastSeenAt,
  }) => PairedDevice(
    id,
    name ?? this.name,
    token,
    platform: platform ?? this.platform,
    addresses: addresses ?? this.addresses,
    pairedAt: pairedAt,
    lastSeenAt: lastSeenAt ?? this.lastSeenAt,
  );

  Params toJson() => {
    'id': id,
    'name': name,
    'platform': platform,
    'token': token,
    if (addresses.isNotEmpty)
      'addresses': [for (final uri in addresses) uri.toString()],
    'pairedAt': ?pairedAt?.millisecondsSinceEpoch,
    'lastSeenAt': ?lastSeenAt?.millisecondsSinceEpoch,
  };

  factory PairedDevice.fromJson(Params data) => PairedDevice(
    data['id'] as String,
    data['name'] as String,
    data['token'] as String,
    platform: data['platform'] as String,
    addresses: parseRemoteAddresses(data['addresses']),
    pairedAt: _time(data['pairedAt']),
    lastSeenAt: _time(data['lastSeenAt']),
  );
}

DateTime? _time(Object? value) =>
    value == null ? null : DateTime.fromMillisecondsSinceEpoch(value as int);

final class RemoteSettings {
  const RemoteSettings(
    this.id, {
    this.name,
    this.hostEnabled = false,
    this.peers = const {},
  });

  final String id;
  // 只保存用户改过的名称；未改名时每次启动从系统读取默认名称。
  final String? name;
  final bool hostEnabled;
  final Map<String, PairedDevice> peers;

  RemoteSettings _copy({
    String? name,
    bool? hostEnabled,
    Map<String, PairedDevice>? peers,
  }) => RemoteSettings(
    id,
    name: name ?? this.name,
    hostEnabled: hostEnabled ?? this.hostEnabled,
    peers: peers ?? this.peers,
  );

  RemoteSettings withName(String value) => _copy(name: value);
  RemoteSettings withHostEnabled(bool value) => _copy(hostEnabled: value);
  RemoteSettings withPeer(PairedDevice peer) =>
      _copy(peers: {...peers, peer.id: peer});
  RemoteSettings withoutPeer(String key) =>
      _copy(peers: {...peers}..remove(key));

  static Future<RemoteSettings> load(File file) async {
    if (!await file.exists()) {
      return RemoteSettings(const Uuid().v4());
    }
    final data = jsonDecode(await file.readAsString()) as Params;
    final peers = (data['peers'] as List).cast<Params>().map(
      PairedDevice.fromJson,
    );
    return RemoteSettings(
      data['id'] as String,
      name: data['name'] as String?,
      hostEnabled: data['hostEnabled'] as bool,
      peers: {for (final peer in peers) peer.id: peer},
    );
  }

  Future<void> save(File file) async {
    try {
      final next = File('${file.path}.next');
      await next.writeAsString(
        jsonEncode({
          'id': id,
          'name': ?name,
          'hostEnabled': hostEnabled,
          'peers': peers.values.toList(),
        }),
        flush: true,
      );
      await next.rename(file.path);
    } catch (error, stack) {
      _log.error(
        'Writing paired devices failed: ${error.runtimeType}',
        stackTrace: stack,
      );
      rethrow;
    }
  }
}
