// 职责: 在原生 GPU 宿主通过回环 WebSocket 请求导演台预览，核对机位画面和解码尺寸。
// 关联文件:
//   lib/shared/services/remote_access/previews.dart
//   lib/shared/services/director/renderer.dart
//   test/fixtures/director/animated.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/remote_previews.dart';
import 'package:reveric/shared/services/remote_access/client.dart';
import 'package:reveric/shared/services/remote_access/host.dart';
import 'package:reveric/shared/services/remote_access/pairing.dart';
import 'package:reveric/shared/services/remote_access/previews.dart';
import 'package:reveric/shared/services/remote_access/rpc.dart';

import '../test/fixtures/director/animated.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'desktop renders a remote camera frame through the paired connection',
    (tester) async {
      await tester.runAsync(() async {
        final doc = animatedDirectorDocument();
        final key = PreviewTarget(
          canvas: (work: localWorkRef('work'), canvasId: 'board'),
          id: 'stage',
        );
        final desktop = ProviderContainer(
          overrides: [
            directorPreviewDocumentProvider(key).overrideWith(
              (_) =>
                  Stream.value((document: doc, title: doc.title, version: 1)),
            ),
          ],
        );
        final router = RemoteRouter();
        registerPreviewRoutes(router, desktop);
        final host = RemoteHost(
          router: router,
          settings: () => RemoteSettings('desktop', hostEnabled: true).withPeer(
            const PairedDevice('phone', 'Phone', 'test', platform: 'android'),
          ),
          name: () => 'Desktop',
          authorize: (_) async => fail('already paired'),
          seen: (_, _, _) {},
          changed: () {},
        );
        await host.start(address: InternetAddress.loopbackIPv4);
        final phone = RemoteConnection(
          'phone',
          PairedDevice(
            'desktop',
            'Desktop',
            'test',
            platform: 'macos',
            addresses: [Uri.parse('ws://127.0.0.1:${host.port}/remote')],
          ),
          () {},
          name: 'Phone',
        );
        try {
          await phone.connect();
          expect(phone.online, isTrue);
          final bytes = await phone.read(directorFrame, {
            ...previewArgs(key),
            'version': 1,
            'frame': 24,
            'camera': doc.cameraAt(24),
          });
          final codec = await ui.instantiateImageCodec(bytes);
          try {
            final image = (await codec.getNextFrame()).image;
            expect((image.width, image.height), (doc.width, doc.height));
            image.dispose();
          } finally {
            codec.dispose();
          }
        } finally {
          phone.close();
          await host.stop();
          desktop.dispose();
        }
      });
    },
  );
}
