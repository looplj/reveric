// 职责: 在真实回环套接字验证配对、主机活动、断线重连、订阅、命令去重和媒体双向分块。
// 关联文件:
//   lib/shared/services/remote_access/client.dart
//   lib/shared/services/remote_access/host.dart
//   lib/shared/services/remote_access/transport.dart
//   lib/shared/services/remote_access/subscriptions.dart

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_zxing/core.dart' show BarcodeFormat, BarcodeReader;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:reveric/shared/services/remote_access/client.dart';
import 'package:reveric/shared/services/remote_access/host.dart';
import 'package:reveric/shared/services/remote_access/pairing.dart';
import 'package:reveric/shared/services/remote_access/rpc.dart';
import 'package:reveric/shared/services/remote_access/subscriptions.dart';
import 'package:reveric/shared/services/remote_access/transport.dart';

void main() {
  late RemoteHost host;
  late RemoteRouter router;
  late RemoteSettings settings;
  late Uri address;
  late StreamController<void> changed;
  late RemoteConnection client;
  late List<(String, String, String)> seen;
  late List<bool> activity;
  const phone = PairedDevice('phone', 'Test', 'secret', platform: 'android');
  final count = RemoteMethod<int>(
    'count',
    (value) => value,
    (value) => value as int,
  );
  setUp(() async {
    changed = StreamController<void>.broadcast();
    seen = [];
    activity = [];
    settings = RemoteSettings('desktop', hostEnabled: true).withPeer(phone);
    router = RemoteRouter();
    host = RemoteHost(
      router: router,
      settings: () => settings,
      name: () => 'Desk',
      authorize: (device) async {
        settings = settings.withPeer(device);
      },
      seen: (id, name, platform) => seen.add((id, name, platform)),
      changed: () => changed.add(null),
      setActivity: (active) async => activity.add(active),
    );
    await host.start(address: InternetAddress.loopbackIPv4);
    address = Uri.parse('ws://127.0.0.1:${host.port}/remote');
    client = RemoteConnection(
      'phone',
      PairedDevice(
        'desktop',
        'Test',
        'secret',
        platform: 'macos',
        addresses: [address],
      ),
      () => changed.add(null),
      name: 'Pixel',
    );
  });
  tearDown(() async {
    client.close();
    await host.stop();
    if (host.online.isNotEmpty) {
      await changed.stream.firstWhere((_) => host.online.isEmpty);
    }
  });

  test(
    'device identity is not written before use, then survives restart and revocation',
    () async {
      final dir = await Directory.systemTemp.createTemp('remote-device-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/remote_access.json');
      final initial = await RemoteSettings.load(file);
      expect(initial.hostEnabled, isFalse);
      expect(initial.name, isNull);
      expect(await file.exists(), isFalse);
      final seenAt = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      await initial
          .withPeer(phone.copyWith(lastSeenAt: seenAt))
          .withHostEnabled(true)
          .withName('Studio')
          .save(file);
      final restored = await RemoteSettings.load(file);
      expect(restored.hostEnabled, isTrue);
      expect(restored.id, initial.id);
      expect(restored.name, 'Studio');
      expect(restored.peers[phone.id]?.token, phone.token);
      expect(restored.peers[phone.id]?.platform, 'android');
      expect(restored.peers[phone.id]?.lastSeenAt, seenAt);
      await restored.withoutPeer(phone.id).save(file);
      expect((await RemoteSettings.load(file)).peers, isEmpty);
    },
  );

  test(
    'pairing requires approval and revoked devices cannot reconnect',
    () async {
      final image = await QrPainter(
        data: host.invitation([address]).encode(),
        version: QrVersions.auto,
        gapless: true,
      ).toImageData(512);
      const reader = BarcodeReader(formats: {BarcodeFormat.qrCode});
      final scan = await reader.read(image!.buffer.asUint8List());
      final invite = PairingInvitation.parse(scan!.text);
      expect(invite.name, 'Desk');
      final request = pairDevice(invite, 'new', 'Pixel');
      await changed.stream.firstWhere((_) => host.pending != null);
      expect(host.pending, (name: 'Pixel', platform: Platform.operatingSystem));
      expect(settings.peers.containsKey('new'), isFalse);
      host.decide(false);
      await expectLater(request, throwsA(isA<AccessDenied>()));
      final second = pairDevice(invite, 'new', 'Pixel');
      await changed.stream.firstWhere((_) => host.pending != null);
      expect(activity, isEmpty);
      host.decide(true);
      final device = await second;
      expect(device.token, settings.peers['new']!.token);
      expect(
        (device.name, device.platform),
        ('Desk', Platform.operatingSystem),
      );
      expect(settings.peers['new']!.pairedAt, isNotNull);
      expect(host.invitation([address]).code, isNot(invite.code));
      await expectLater(
        pairDevice(invite, 'other', 'Other'),
        throwsA(isA<InvitationExpired>()),
      );
      client = RemoteConnection(
        'new',
        device,
        () => changed.add(null),
        name: 'Pixel 9',
      );
      expect(activity, isEmpty);
      await client.connect();
      expect(client.online, isTrue);
      expect(activity, [true]);
      expect(seen.last, ('new', 'Pixel 9', Platform.operatingSystem));
      settings = settings.withoutPeer('new');
      host.disconnect('new', revoked: true);
      await changed.stream.firstWhere((_) => !client.online);
      expect(client.link, RemoteLink.denied);
      await client.connect();
      expect(client.denied, isTrue);
      expect(client.online, isFalse);
      expect(activity, [true, false]);
    },
  );

  test('host stays active until the last authenticated peer leaves', () async {
    settings = settings.withPeer(
      const PairedDevice('tablet', 'Tablet', 'secret', platform: 'ios'),
    );
    final tablet = RemoteConnection(
      'tablet',
      client.host,
      () {},
      name: 'Tablet',
    );
    addTearDown(tablet.close);
    await client.connect();
    await tablet.connect();
    expect(host.online, {'phone', 'tablet'});
    expect(activity, [true]);

    host.disconnect('phone');
    await changed.stream.firstWhere((_) => !client.online);
    expect(host.online, {'tablet'});
    expect(activity, [true]);

    final offline = changed.stream.firstWhere((_) => host.online.isEmpty);
    tablet.close();
    await offline;
    expect(activity, [true, false]);

    await client.connect();
    expect(activity, [true, false, true]);
    await host.stop();
    expect(activity, [true, false, true, false]);
  });

  test(
    'cancelling pairing releases the pending request on both ends',
    () async {
      final attempt = PairingAttempt();
      final invite = host.invitation([address, address]);
      final cancelled = expectLater(
        pairDevice(invite, 'new', 'Pixel', attempt: attempt),
        throwsA(isA<PairingCancelled>()),
      );
      await changed.stream.firstWhere((_) => host.pending != null);
      final cleared = changed.stream.firstWhere((_) => host.pending == null);
      attempt.cancel();
      await cleared.timeout(const Duration(seconds: 5));
      await cancelled;
      expect(settings.peers.containsKey('new'), isFalse);
      final next = pairDevice(invite, 'other', 'Tablet');
      await changed.stream.firstWhere((_) => host.pending?.name == 'Tablet');
      host.decide(true);
      final paired = await next;
      expect(settings.peers['other']!.token, paired.token);
    },
  );

  test('a failed command can be retried and its success is cached', () async {
    var calls = 0;
    router.handle(count, (_) {
      if (++calls == 1) {
        throw StateError('temporary failure');
      }
      return calls;
    }, command: true);
    await client.connect();
    Future<int> send() => client.call(count, {}, commandId: 'retry');
    await expectLater(send(), throwsStateError);
    expect(await send(), 2);
    expect(await send(), 2);
    expect(calls, 2);
  });

  test(
    'subscription forwards a refresh error and the following update',
    () async {
      final updates = StreamController<int>();
      final provider = StreamProvider<int>((_) => updates.stream);
      final container = ProviderContainer.test();
      router.stream(count, (_) => watchProvider(container, provider));
      await client.connect();
      final received = expectLater(
        client.watch(count, {}),
        emitsInOrder([1, emitsError(isA<StateError>()), 2]),
      );
      updates
        ..add(1)
        ..addError(StateError('Refresh failed'))
        ..add(2);
      await received;
      await updates.close();
    },
  );

  test(
    'a timed-out WebSocket upgrade closes the pending TCP connection',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final failed = expectLater(
        WebSocketTransport.connect(address.replace(port: server.port)),
        throwsA(isA<TimeoutException>()),
      );
      // 只接受 TCP 连接，不回复 Upgrade。
      final socket = await server.first;
      addTearDown(socket.destroy);
      final closed = socket.drain<void>();
      await failed;
      await closed.timeout(const Duration(seconds: 2));
    },
  );

  test('manual entry pairs with only the IP and the 6-digit code', () async {
    expect(
      PairingInvitation.manual(
        InternetAddress('192.168.1.8'),
        '123456',
      ).addresses,
      [Uri.parse('ws://192.168.1.8:$remotePort/remote')],
    );
    final code = host.invitation([address]).code;
    expect(code, matches(RegExp(r'^\d{6}$')));
    final wrong = code == '000000' ? '000001' : '000000';
    await expectLater(
      pairDevice(
        PairingInvitation(null, null, wrong, [address]),
        'new',
        'Pixel',
      ),
      throwsA(isA<InvitationExpired>()),
    );
    final request = pairDevice(
      PairingInvitation(null, null, code, [address]),
      'new',
      'Pixel',
    );
    await changed.stream.firstWhere((_) => host.pending != null);
    host.decide(true);
    final device = await request;
    expect((device.id, device.name), ('desktop', 'Desk'));
    expect(settings.peers['new']!.token, device.token);
  });

  test(
    'disconnect cancels the host stream, reconnect restores subscriptions only',
    () async {
      var subscribed = 0;
      var cancelled = 0;
      router.stream(count, (_) {
        final controller = StreamController<int>();
        controller.onListen = () => controller.add(++subscribed);
        controller.onCancel = () {
          cancelled++;
          changed.add(null);
        };
        return controller.stream;
      });
      final pending = Completer<int>();
      var sent = 0;
      router.handle(count, (_) {
        sent++;
        changed.add(null);
        return pending.future;
      }, command: true);
      await client.connect();
      final values = StreamIterator(client.watch(count, {}));
      expect(await values.moveNext(), isTrue);
      expect(values.current, 1);
      final send = expectLater(
        client.call(count, {}, commandId: 'id'),
        throwsStateError,
      );
      await changed.stream.firstWhere((_) => sent == 1);
      expect(client.since, isNotNull);
      expect(host.since.keys, ['phone']);
      host.disconnect('phone');
      await send;
      expect(client.link, RemoteLink.disconnected);
      expect(client.host.lastSeenAt, isNotNull);
      await client.connect();
      expect(client.link, RemoteLink.online);
      expect(await values.moveNext(), isTrue);
      expect(values.current, 2);
      expect(cancelled, 1);
      expect(sent, 1);
      final retry = client.call(count, {}, commandId: 'id');
      pending.complete(7);
      expect(await retry, 7);
      expect(await client.call(count, {}, commandId: 'id'), 7);
      expect(sent, 1);
      await values.cancel();
      await changed.stream.firstWhere((_) => cancelled == 2);
    },
  );

  test('media crosses chunk boundaries in both directions', () async {
    final image = Uint8List(768 * 1024 + 9)..last = 7;
    List<Uint8List>? received;
    router.handle(count, (args) {
      received = args['attachments'] as List<Uint8List>;
      return received!.length;
    }, command: true);
    router.binary('file', (_) async => received!.last);
    await client.connect();
    expect(
      await client.call(
        count,
        {},
        commandId: 'send',
        attachments: [Uint8List(0), image],
      ),
      2,
    );
    expect(received!.first, isEmpty);
    expect(await client.read('file', {}), orderedEquals(image));
  });

  test(
    'pairing and reconnect learn server addresses and preserve custom endpoint',
    () async {
      final announced = <Uri>[
        Uri.parse('ws://192.168.254.254:42761/remote'),
        Uri.parse('ws://100.64.254.254:42761/remote'),
      ];
      final multiHost = RemoteHost(
        router: router,
        settings: () => settings,
        name: () => 'Desk',
        authorize: (device) async {
          settings = settings.withPeer(device);
        },
        seen: (id, name, platform) => seen.add((id, name, platform)),
        changed: () => changed.add(null),
        addresses: () async => announced,
      );
      await multiHost.start(address: InternetAddress.loopbackIPv4);
      addTearDown(multiHost.stop);
      final loopback = Uri.parse('ws://127.0.0.1:${multiHost.port}/remote');

      final code = multiHost.invitation([loopback]).code;
      final pairing = pairDevice(
        PairingInvitation(null, null, code, [loopback]),
        'new',
        'Pixel',
      );
      await changed.stream.firstWhere((_) => multiHost.pending != null);
      multiHost.decide(true);
      final paired = await pairing;
      expect(paired.addresses, [...announced, loopback]);

      // 服务端网络变化后，重连握手自动同步最新地址列表并更新 activeAddress。
      announced
        ..clear()
        ..addAll([
          Uri.parse('ws://192.168.254.10:42761/remote'),
          Uri.parse('ws://100.64.254.254:42761/remote'),
          loopback,
        ]);
      final conn = RemoteConnection(
        'new',
        paired,
        () => changed.add(null),
        name: 'Pixel',
        staggerDelay: const Duration(milliseconds: 50),
      );
      addTearDown(conn.close);
      await conn.connect();
      expect(conn.online, isTrue);
      expect(conn.activeAddress, loopback);
      expect(conn.host.addresses, announced);
    },
  );

  test(
    'staggered reconnect falls back past a hanging address and closes it',
    () async {
      final blackhole = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(blackhole.close);
      final accepted = Completer<Socket>();
      final sub = blackhole.listen((socket) {
        if (!accepted.isCompleted) {
          accepted.complete(socket);
        } else {
          socket.destroy();
        }
      });
      addTearDown(sub.cancel);

      final hanging = Uri.parse('ws://127.0.0.1:${blackhole.port}/remote');
      final conn = RemoteConnection(
        'phone',
        PairedDevice(
          'desktop',
          'Desk',
          'secret',
          platform: 'macos',
          addresses: [hanging, address],
        ),
        () => changed.add(null),
        name: 'Pixel',
        staggerDelay: const Duration(milliseconds: 100),
      );
      addTearDown(conn.close);

      final watch = Stopwatch()..start();
      await conn.connect();
      watch.stop();

      expect(conn.online, isTrue);
      expect(conn.activeAddress, address);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));

      final socket = await accepted.future.timeout(const Duration(seconds: 2));
      addTearDown(socket.destroy);
      await socket.drain<void>().timeout(const Duration(seconds: 2));
    },
  );

  test(
    'access denied stops immediately instead of falling through to other addresses',
    () async {
      final blackhole = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(blackhole.close);
      final hanging = Uri.parse('ws://127.0.0.1:${blackhole.port}/remote');

      settings = settings.withoutPeer('phone');
      final conn = RemoteConnection(
        'phone',
        PairedDevice(
          'desktop',
          'Desk',
          'secret',
          platform: 'macos',
          addresses: [address, hanging],
        ),
        () => changed.add(null),
        name: 'Pixel',
        staggerDelay: const Duration(milliseconds: 100),
      );
      addTearDown(conn.close);

      await conn.connect();
      expect(conn.denied, isTrue);
      expect(conn.link, RemoteLink.denied);
      expect(conn.online, isFalse);
    },
  );

  test('invitation and paired device accept wss domains and order LAN first', () {
    final lan = Uri.parse('ws://192.168.3.205:42761/remote');
    final tailscale = Uri.parse('ws://100.70.199.113:42761/remote');
    final wss = Uri.parse('wss://desk.tail591fff.ts.net/remote');
    final discovered = Uri.parse('ws://192.168.3.99:42761/remote');

    final invite = PairingInvitation.parse(
      PairingInvitation('desk', 'Desk', '123456', [tailscale, wss, lan]).encode(),
    );
    expect(invite.addresses, [tailscale, wss, lan]);

    final restored = PairedDevice.fromJson(
      PairedDevice(
        'desk',
        'Desk',
        'token',
        platform: 'macos',
        addresses: [lan, tailscale, wss],
      ).toJson(),
    );
    expect(restored.addresses, [lan, tailscale, wss]);

    expect(
      orderRemoteAddresses(
        [tailscale, wss, lan, lan],
        discovered: discovered,
      ),
      [discovered, lan, tailscale, wss],
    );
  });
}
