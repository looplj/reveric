// 职责: 验证局域网地址筛选和 Bonsoir 发现失败后的重试。
// 关联文件:
//   lib/shared/services/remote_access/discovery.dart

import 'dart:async';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/remote_access/discovery.dart';

class _Platform extends MethodChannelBonsoir {
  final attempts = <_Discovery>[];

  @override
  BonsoirAction<BonsoirDiscoveryEvent> createDiscoveryAction(
    String type, {
    bool printLogs = false,
  }) {
    final action = _Discovery(type, failStart: attempts.isEmpty);
    attempts.add(action);
    return action;
  }
}

class _Discovery extends MethodChannelBonsoirDiscoveryAction {
  _Discovery(String type, {required this.failStart}) : super(type: type);
  final bool failStart;
  final events = StreamController<BonsoirDiscoveryEvent>.broadcast(sync: true);

  @override
  Future<void> initialize() async {}
  @override
  bool get isReady => !events.isClosed;
  @override
  Stream<BonsoirDiscoveryEvent> get eventStream => events.stream;
  @override
  Future<void> stop() => events.close();
  @override
  Future<void> start() async {
    if (failStart) {
      throw StateError('Discovery failed');
    }
    events.add(
      BonsoirDiscoveryServiceFoundEvent(
        service: BonsoirService(
          name: 'desk',
          type: type,
          port: 42761,
          hostAddresses: const ['192.168.1.8'],
        ),
      ),
    );
  }
}

void main() {
  test(
    'failed discovery releases its listener and a retry finds the host',
    () async {
      final original = BonsoirPlatformInterface.instance;
      final platform = _Platform();
      BonsoirPlatformInterface.instance = platform;
      addTearDown(() => BonsoirPlatformInterface.instance = original);
      final discovery = RemoteDiscovery();
      addTearDown(discovery.stop);
      final found = <String, Uri>{};
      void onFound(String id, Uri address) => found[id] = address;

      await discovery.browse(onFound);
      expect(platform.attempts.single.events.hasListener, isFalse);
      await discovery.browse(onFound);
      expect(found, {'desk': Uri.parse('ws://192.168.1.8:42761/remote')});
    },
  );

  test('keeps private addresses on physical interfaces only', () {
    bool lan(String name, String ip) => isLanAddress(name, InternetAddress(ip));

    expect(lan('en0', '192.168.3.205'), isTrue);
    expect(lan('en1', '10.0.0.8'), isTrue);
    expect(lan('Ethernet', '172.20.1.4'), isTrue);

    expect(lan('utun4', '100.70.199.113'), isFalse);
    expect(lan('utun5', '198.18.0.1'), isFalse);
    expect(lan('bridge100', '192.168.139.3'), isFalse);
    expect(lan('vEthernet (WSL)', '172.24.0.1'), isFalse);
    expect(lan('en0', '172.32.0.1'), isFalse);
    expect(lan('en0', '169.254.10.2'), isFalse);
  });

  test(
    'collects LAN before Tailscale IPv4 and ignores proxy and VM interfaces',
    () {
      final uris = remoteAddressesFromInterfaces([
        (
          name: 'utun4',
          addresses: [
            InternetAddress('100.70.199.113'),
            InternetAddress('fd7a:115c:a1e0::1234'),
          ],
        ),
        (
          name: 'utun5',
          addresses: [
            InternetAddress('198.18.0.1'),
            InternetAddress('100.64.1.2'),
          ],
        ),
        (name: 'bridge100', addresses: [InternetAddress('192.168.139.3')]),
        (name: 'lo0', addresses: [InternetAddress('127.0.0.1')]),
        (name: 'en0', addresses: [InternetAddress('192.168.3.205')]),
        (name: 'tailscale0', addresses: [InternetAddress('100.80.1.2')]),
        (name: 'Tailscale', addresses: [InternetAddress('100.80.1.2')]),
      ], 42761);

      expect(uris, [
        Uri.parse('ws://192.168.3.205:42761/remote'),
        Uri.parse('ws://100.70.199.113:42761/remote'),
        Uri.parse('ws://100.80.1.2:42761/remote'),
      ]);
    },
  );
}
