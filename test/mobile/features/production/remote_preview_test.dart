// 职责: 验证手机只读工作台选择远程机位和轨道、拖动定位与逐帧预览。
// 关联文件:
//   lib/mobile/features/production/remote_preview.dart
//   lib/mobile/features/director/remote_page.dart
//   lib/mobile/features/editing/remote_page.dart
//   test/desktop/director/harness.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/mobile/features/director/remote_page.dart';
import 'package:reveric/mobile/features/editing/remote_page.dart';
import 'package:reveric/shared/components/reveric_select.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/widgets/production/board_source.dart';
import 'package:reveric/shared/widgets/production/node_card.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/editing/document.dart';
import 'package:reveric/shared/providers/remote_access_providers.dart';
import 'package:reveric/shared/services/remote_access/previews.dart';
import 'package:reveric/shared/services/remote_access/rpc.dart';

import '../../../desktop/director/harness.dart';

const _work = (source: (sourceId: 'pc'), workId: 'work');

class _View extends Fake implements RemoteClient {
  final scene = DirectorDocument.parse(
    File('test/fixtures/director/scene.director.json').readAsStringSync(),
  );
  final reads = <Params>[];
  Completer<void>? pending;
  @override
  Stream<T> watch<T>(RemoteMethod<T> method, Params args) {
    expect(args['workId'], 'work');
    expect(args['canvasId'], 'board');
    final value = method.name == directorDocument.name
        ? scene.toJson()
        : EditingDocument.empty('16:9')
              .copyWith(
                clips: const [
                  EditingClip(
                    id: 'opening',
                    trackId: 'T1',
                    startFrame: 0,
                    durationFrames: 120,
                    content: EditingTextContent(text: 'Scene one'),
                  ),
                ],
              )
              .toJson();
    return Stream.value(
      method.decode({'title': 'Studio', 'version': 3, 'document': value}),
    );
  }

  @override
  Future<Uint8List> read(String name, Params args) async {
    reads.add({...args, 'method': name});
    if (pending != null) {
      await pending!.future;
    }
    return base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
  }
}

void main() {
  setUpAll(initializeDirectorTest);
  setUp(() {
    rootBundle.clear();
    const channel = MethodChannel('reveric/system_ui');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });
  Future<_View> open(WidgetTester tester, Widget child) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(568, 320);
    addTearDown(tester.view.reset);
    final endpoint = _View();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          remoteClientProvider(_work.source).overrideWithValue(endpoint),
        ],
        child: directorTestApp(child),
      ),
    );
    // 解码图片走真实事件循环。这里只等请求发出，定位与轨道在解码时也应可用。
    for (var i = 0; i < 20 && endpoint.reads.isEmpty; i++) {
      await tester.pump();
    }
    return endpoint;
  }

  testWidgets(
    'canvas cards display the project title and request the first frame',
    (tester) async {
      final now = DateTime(2026);
      Widget card(String type, String refType) => SizedBox(
        width: 210,
        height: 150,
        child: ProductionNodeCard(
          source: SnapshotProductionBoardSource(
            target: (work: _work, canvasId: 'board'),
            lookup: (_) => null,
          ),
          selected: false,
          node: CanvasNode(
            id: type,
            type: type,
            refType: refType,
            refId: type,
            canvasId: 'board',
            title: '',
            content: '',
            x: 0,
            y: 0,
            zIndex: 0,
            sortOrder: 0,
            createdAt: now,
            updatedAt: now,
            deletedAt: notDeletedSentinel,
          ),
        ),
      );
      final client = await open(
        tester,
        Center(
          child: Row(
            children: [
              card(canvasNodeTypeStaging, canvasNodeRefTypeStaging),
              card(canvasNodeTypeEditing, canvasNodeRefTypeEditing),
            ],
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Studio'), findsNWidgets(2));
      expect(
        client.reads.map((r) => r['method']),
        unorderedEquals([directorFrame, editingFrame]),
      );
      expect(client.reads.map((r) => r['frame']), everyElement(0));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'selects a live camera and requests only the final scrub position',
    (tester) async {
      final client = await open(
        tester,
        const RemoteDirectorPage(
          target: (work: _work, stagingId: 'scene'),
          canvasId: 'board',
        ),
      );
      expect(client.reads.single['method'], directorFrame);
      final camera = client.scene.cameras.last;
      tester
          .widget<RevericSelect<String>>(find.byType(RevericSelect<String>))
          .onChanged(camera['id']);
      await tester.pump();
      expect(client.reads.last['camera'], camera['id']);
      final slider = tester.widget<Slider>(find.byType(Slider));
      slider.onChanged!(6);
      slider.onChanged!(12);
      await tester.pump();
      expect(client.reads, hasLength(2));
      slider.onChangeEnd!(12);
      await tester.pump();
      expect(client.reads.last['frame'], 12);
      expect(find.text(camera['name']), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
  testWidgets('selects a subtitle track and steps the composite preview', (
    tester,
  ) async {
    final client = await open(
      tester,
      const RemoteEditingPage(
        target: (work: _work, editingId: 'cut'),
        canvasId: 'board',
      ),
    );
    expect(client.reads.single['method'], editingFrame);
    await tester.tap(find.text('T1'));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('Scene one'),
      90,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Scene one'), findsOneWidget);
    final pending = client.pending = Completer<void>();
    await tester.tap(find.byTooltip('Next frame'));
    await tester.pump();
    expect(client.reads.last['frame'], 1);
    expect(client.reads.last['id'], 'cut');
    // 第 1 帧仍在电脑上合成。连续前进两帧后只请求最终位置。
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('Next frame'));
      await tester.pump();
    }
    expect(client.reads.map((r) => r['frame']), [0, 1]);
    pending.complete();
    await tester.pump();
    await tester.pump();
    expect(client.reads.map((r) => r['frame']), [0, 1, 3]);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
