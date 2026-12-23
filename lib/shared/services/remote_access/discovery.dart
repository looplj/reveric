// 职责: 枚举本机局域网与 Tailscale 直连地址，发布局域网服务并解析已配对电脑变更后的地址。
// 关联文件:
//   lib/shared/providers/remote_access_providers.dart
//   lib/shared/services/remote_access/pairing.dart
//   lib/shared/services/remote_access/client.dart

import 'dart:async';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';

import '../../logger/app_logger.dart';

const _type = '_reveric._tcp';
final _log = AppLogger.forModule('RemoteDiscovery');

// 虚拟机、容器、VPN 和代理会创建自己的网卡，手机在同一 Wi-Fi 下连不上这些地址。
final _virtualInterface = RegExp(
  r'^(bridge|utun|vmnet|vboxnet|docker|br-|veth|virbr|tailscale|zt|vethernet|vmware|virtualbox)',
  caseSensitive: false,
);
final _tailscaleInterface = RegExp(r'^tailscale', caseSensitive: false);

/// 私有局域网 IPv4（10/8、172.16/12、192.168/16）。
bool isPrivateLanIp(InternetAddress address) {
  if (address.type != InternetAddressType.IPv4) {
    return false;
  }
  final [a, b, ...] = address.rawAddress;
  return a == 10 || (a == 172 && b >= 16 && b < 32) || (a == 192 && b == 168);
}

/// Tailscale IPv4 位于 CGNAT 网段（100.64.0.0/10）。
bool isTailscaleIpv4(InternetAddress address) {
  if (address.type != InternetAddressType.IPv4) {
    return false;
  }
  final [a, b, ...] = address.rawAddress;
  return a == 100 && b >= 64 && b < 128;
}

/// Tailscale IPv6 ULA 前缀（fd7a:115c:a1e0::/48），用于在 macOS 上将 Tailscale 与其他 utun 网卡区分开。
bool isTailscaleIpv6(InternetAddress address) {
  if (address.type != InternetAddressType.IPv6) {
    return false;
  }
  final raw = address.rawAddress;
  return raw.length == 16 &&
      raw[0] == 0xfd &&
      raw[1] == 0x7a &&
      raw[2] == 0x11 &&
      raw[3] == 0x5c &&
      raw[4] == 0xa1 &&
      raw[5] == 0xe0;
}

/// Linux/Windows 按网卡名识别 Tailscale；macOS 按同网卡上的 Tailscale IPv6 前缀识别，避免误判代理或其他 VPN。
bool isTailscaleInterface(String name, Iterable<InternetAddress> addresses) {
  return _tailscaleInterface.hasMatch(name) || addresses.any(isTailscaleIpv6);
}

/// 只保留私有网段（10/8、172.16/12、192.168/16）上的实体网卡地址。
bool isLanAddress(String interface, InternetAddress address) {
  if (_virtualInterface.hasMatch(interface)) {
    return false;
  }
  return isPrivateLanIp(address);
}

/// 判断连接地址是否指向局域网私有 IPv4，用于客户端连接时优先尝试局域网。
bool isLanUri(Uri uri) {
  final ip = InternetAddress.tryParse(uri.host);
  return ip != null && isPrivateLanIp(ip);
}

/// 从网卡列表提取可用于远程连接的直连地址：局域网在前，Tailscale 在后，去重。
List<Uri> remoteAddressesFromInterfaces(
  Iterable<({String name, List<InternetAddress> addresses})> interfaces,
  int port,
) {
  final lan = <Uri>[];
  final tailscale = <Uri>[];
  final seen = <Uri>{};
  Uri toUri(InternetAddress address) =>
      Uri(scheme: 'ws', host: address.address, port: port, path: '/remote');

  for (final network in interfaces) {
    final isTailscale = isTailscaleInterface(network.name, network.addresses);
    for (final address in network.addresses) {
      if (isLanAddress(network.name, address)) {
        final uri = toUri(address);
        if (seen.add(uri)) {
          lan.add(uri);
        }
      } else if (isTailscale && isTailscaleIpv4(address)) {
        final uri = toUri(address);
        if (seen.add(uri)) {
          tailscale.add(uri);
        }
      }
    }
  }
  return [...lan, ...tailscale];
}

Future<List<Uri>> remoteAddresses(int port) async {
  final interfaces = await NetworkInterface.list(type: InternetAddressType.any);
  return remoteAddressesFromInterfaces([
    for (final network in interfaces)
      (name: network.name, addresses: network.addresses),
  ], port);
}

final class RemoteDiscovery {
  BonsoirBroadcast? _registration;
  BonsoirDiscovery? _discovery;
  StreamSubscription<BonsoirDiscoveryEvent>? _events;

  Future<void> publish(String id, int port) async {
    try {
      final registration = _registration = BonsoirBroadcast(
        service: BonsoirService(name: id, type: _type, port: port),
        printLogs: false,
      );
      await registration.initialize();
      if (registration != _registration) {
        await registration.stop();
        return;
      }
      await registration.start();
    } catch (error) {
      _log.warning('NSD registration failed: ${error.runtimeType}');
    }
  }

  Future<void> browse(void Function(String, Uri) found) async {
    if (_discovery != null) {
      return;
    }
    BonsoirDiscovery? discovery;
    try {
      discovery = _discovery = BonsoirDiscovery(type: _type, printLogs: false);
      await discovery.initialize();
      if (discovery != _discovery) {
        await discovery.stop();
        return;
      }
      final resolver = discovery.serviceResolver;
      _events = discovery.eventStream!.listen((event) {
        final service = event.service;
        if (service == null || event is BonsoirDiscoveryServiceLostEvent) {
          return;
        }
        if (event is BonsoirDiscoveryServiceFoundEvent &&
            service.hostAddresses.isEmpty) {
          unawaited(service.resolve(resolver).catchError(_report));
          return;
        }
        for (final address in service.hostAddresses) {
          if (InternetAddress.tryParse(address)?.type ==
              InternetAddressType.IPv4) {
            found(
              service.name,
              Uri(
                scheme: 'ws',
                host: address,
                port: service.port,
                path: '/remote',
              ),
            );
            break;
          }
        }
      }, onError: _report);
      await discovery.start();
    } catch (error) {
      _report(error);
      if (discovery != null && discovery == _discovery) {
        await stop();
      }
    }
  }

  void _report(Object error) {
    _log.warning('NSD lookup failed: ${error.runtimeType}');
  }

  Future<void> stop() async {
    final registration = _registration;
    final discovery = _discovery;
    final events = _events;
    _registration = null;
    _discovery = null;
    _events = null;
    try {
      await events?.cancel();
      if (registration != null && registration.isReady) {
        await registration.stop();
      }
      if (discovery != null && discovery.isReady) {
        await discovery.stop();
      }
    } catch (error) {
      _log.warning('NSD stop failed: ${error.runtimeType}');
    }
  }
}
