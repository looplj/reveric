// 职责: 验证远端画布定位、平移缩放、分镜跳转和带回聊天的节点引用。
// 关联文件:
//   lib/mobile/features/production/workspace_page.dart
//   lib/shared/widgets/production/board.dart
//   lib/shared/providers/remote_production.dart
//   test/desktop/director/harness.dart

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/mobile/features/production/workspace_page.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/providers/storyboard.dart';
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/services/production/asset_queries.dart';
import 'package:reveric/shared/widgets/production/asset_picker_grid.dart';
import 'package:reveric/shared/widgets/production/asset_picker.dart';
import 'package:reveric/shared/widgets/production/canvas_controls.dart';
import 'package:reveric/shared/widgets/production/text_node.dart';
import 'package:reveric/shared/models/novel_workspace.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/production/library_asset.dart';
import 'package:reveric/shared/providers/asset_resources.dart';
import 'package:reveric/shared/models/screenplay.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/production_canvas.dart';
import 'package:reveric/shared/widgets/production/board.dart';
import 'package:reveric/shared/widgets/production/node_card.dart';
import 'package:reveric/shared/widgets/production/touch_toolbar.dart';
import 'package:reveric/shared/widgets/canvas/zoom_control.dart';
import 'package:reveric/third/flow/vyuh_node_flow.dart' as flow;
import 'package:reveric/shared/providers/remote_production.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';

import '../../../desktop/director/harness.dart';
import '../../../helpers/novel_fixture.dart';

void main() {
  setUpAll(initializeDirectorTest);
  setUp(() => rootBundle.clear());

  final now = DateTime(2026);
  final entry = CanvasEntry(
    id: 'board',
    name: 'Board',
    description: '',
    kind: canvasKindProduction,
    sortOrder: 0,
    createdAt: now,
    updatedAt: now,
    deletedAt: notDeletedSentinel,
  );

  testWidgets(
    'a standalone remote board keeps the viewport on a live media update',
    (tester) async {
      const work = (source: (sourceId: 'desktop'), workId: 'canvas');
      const target = (work: work, canvasId: 'board');
      final novel = buildTestNovel(
        id: work.workId,
        contentKind: contentKindCanvas,
        title: 'Storyboard draft',
      );
      LibraryAsset picture(String id, String version) => LibraryAsset(
        resource: (asset: (source: work.source, assetId: id), version: version),
        novelId: work.workId,
        name: 'Coast',
        type: 'image',
        purpose: 'production_upload',
        content: const ImageAssetContent(width: 600, height: 900),
        favorite: false,
        inLibrary: true,
        createdAt: now,
      );
      final asset = picture('picture', 'v1');
      final replacement = picture(asset.id, 'v2');
      final catalog = StreamController<List<LibraryAsset>>();
      addTearDown(catalog.close);
      catalog.add([asset]);
      final photo = CanvasNode(
        id: 'photo',
        canvasId: target.canvasId,
        type: canvasNodeTypeMedia,
        refType: canvasNodeRefTypeAsset,
        refId: asset.id,
        title: 'Coast',
        content: '',
        x: 10,
        y: 20,
        zIndex: 0,
        sortOrder: 0,
        createdAt: now,
        updatedAt: now,
        deletedAt: notDeletedSentinel,
      );
      final updates = StreamController<ProductionCanvasSnapshot>();
      addTearDown(updates.close);
      void publish(CanvasNode node) => updates.add((
        canvas: entry,
        nodes: [node],
        clips: const {},
        edges: const [],
      ));
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      final container = ProviderContainer.test(
        overrides: [
          novelProvider(work).overrideWith((_) => Stream.value(novel)),
          productionEpisodeCanvasProvider((
            work: work,
            episodeId: '',
          )).overrideWith((_) => Stream.value(target.canvasId)),
          productionCanvasSnapshotProvider(
            target,
          ).overrideWith((_) => updates.stream),
          novelsProvider(
            work.source,
          ).overrideWith((_) => Stream.value([novel])),
          assetQueriesProvider(
            work.source,
          ).overrideWithValue(LocalAssetQueries(db, source: work.source)),
          mediaAssetsProvider(work).overrideWith((_) => catalog.stream),
          assetFileProvider(
            replacement.resource,
          ).overrideWith((_) => const AsyncLoading()),
          assetFileProvider(
            asset.resource,
          ).overrideWith((_) => const AsyncLoading()),
        ],
      );
      publish(photo);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: directorTestApp(
            MobileProductionWorkspacePage.canvas(
              novel: novel,
              source: work.source,
            ),
            platform: TargetPlatform.iOS,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(novel.title), findsOneWidget);
      final assets = find.byTooltip('Asset library');
      final fit = find.byTooltip('Fit to View');
      expect(tester.getCenter(assets).dy, closeTo(tester.getCenter(fit).dy, 1));
      expect(
        tester.getCenter(assets).dx,
        greaterThan(tester.getCenter(fit).dx),
      );
      await tester.tap(assets);
      await tester.pumpAndSettle();
      final grid = tester.widget<AssetPickerGrid>(find.byType(AssetPickerGrid));
      expect(grid.source, work.source);
      expect(grid.filter.novelId, work.workId);
      expect(find.byType(ProductionAssetPicker), findsOneWidget);
      expect(find.text('Import'), findsNothing);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(ProductionAssetThumb), findsOneWidget);
      expect(find.byTooltip('Rename'), findsNothing);
      expect(container.read(assetFileProvider(asset.resource).exists), isTrue);
      expect(container.read(appDatabaseProvider.exists), isFalse);
      final board = find.byType(flow.NodeFlowEditor<String, String>);
      final camera = tester
          .widget<flow.NodeFlowEditor<String, String>>(board)
          .controller;
      final card = camera.getNode(photo.id)!;
      expect(card.size.value.aspectRatio, closeTo(2 / 3, .01));
      final nodeCard = find.byType(ProductionNodeCard);
      final previous = tester.widget<ProductionNodeCard>(nodeCard);
      final other = picture('another', 'v1');
      catalog.add([asset, other]);
      await tester.pumpAndSettle();
      expect(tester.widget<ProductionNodeCard>(nodeCard), same(previous));
      catalog.add([replacement, other]);
      await tester.pumpAndSettle();
      expect(container.read(assetFileProvider(asset.resource).exists), isFalse);
      expect(
        container.read(assetFileProvider(replacement.resource).exists),
        isTrue,
      );

      final original = card.position.value;
      await tester.dragFrom(tester.getCenter(board), const Offset(70, 30));
      await tester.pumpAndSettle();
      expect(card.position.value, original);
      final view = camera.viewport;
      publish(photo.copyWith(title: 'Harbor'));
      await tester.pumpAndSettle();
      expect(find.text('Harbor'), findsOneWidget);
      expect(
        tester
            .widget<flow.NodeFlowEditor<String, String>>(board)
            .controller
            .viewport,
        view,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'focuses a distant shot and attaches it to the originating remote chat',
    (tester) async {
      const work = (source: (sourceId: 'computer'), workId: 'story');
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final novel = buildTestNovel(
        id: work.workId,
        contentKind: contentKindScreenplay,
        title: 'On the sea',
      );
      const episode = (work: work, episodeId: 'episode');
      const target = (work: work, canvasId: 'board');
      final note = CanvasNode(
        id: 'note',
        canvasId: 'board',
        type: canvasNodeTypeText,
        title: 'Note',
        content: 'First step',
        x: -1200,
        y: -40,
        zIndex: 0,
        sortOrder: 0,
        createdAt: now,
        updatedAt: now,
        deletedAt: notDeletedSentinel,
      );
      final shot = CanvasNode(
        id: 'shot',
        canvasId: 'board',
        type: canvasNodeTypeVideo,
        refType: canvasNodeRefTypeProductionClip,
        refId: 'video',
        title: '',
        content: '',
        x: 1200,
        y: 50,
        zIndex: 1,
        sortOrder: 0,
        createdAt: now,
        updatedAt: now,
        deletedAt: notDeletedSentinel,
      );
      final clip = ProductionClipRow(
        id: 'video',
        episodeId: 'episode',
        sceneId: 'scene',
        kind: 'video',
        inputs: const [],
        title: 'Sailing',
        prompt: 'In the rain',
        referenceMode: 'reference',
        ratio: '16:9',
        resolution: '1080p',
        errorDismissed: false,
        createdAt: now,
        updatedAt: now,
        deletedAt: notDeletedSentinel,
      );
      const scene = ScreenplaySceneSummary(
        id: 'scene',
        episodeId: 'episode',
        sceneNumber: 1,
        title: 'Dock',
        synopsis: '',
        stage: '',
        pageEighths: 0,
        dialogueLineCount: 0,
        wordCount: 0,
      );
      AiContextReference? attached;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            novelProvider(work).overrideWith((_) => Stream.value(novel)),
            productionCanvasEpisodeProvider(
              target,
            ).overrideWith((_) => Stream.value('episode')),
            productionCanvasSnapshotProvider(target).overrideWith(
              (_) => Stream.value((
                canvas: entry,
                nodes: [note, shot],
                clips: {clip.id: clip},
                edges: const [
                  ProductionConnection(
                    id: 'edge',
                    sourceNodeId: 'note',
                    targetNodeId: 'shot',
                    type: canvasEdgeTypeInput,
                  ),
                ],
              )),
            ),
            remoteSceneHeadersProvider(
              episode,
            ).overrideWith((_) => Stream.value([scene])),
            remoteStoryboardShotsProvider(
              episode,
            ).overrideWith((_) => Stream.value([clip])),
            productionClipTaskFeedbackProvider((
              work: work,
              clipId: clip.id,
              adoptedAssetId: null,
            )).overrideWith((_) => Stream.value(null)),
            productionClipResultsProvider((
              work: work,
              clipId: clip.id,
            )).overrideWith((_) => Stream.value([])),
          ],
          child: directorTestApp(
            Builder(
              builder: (context) => GestureDetector(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MobileProductionWorkspacePage.canvas(
                      novel: novel,
                      source: work.source,
                      canvasId: 'board',
                      nodeId: 'note',
                      onAttachReference: (value) => attached = value,
                    ),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
            platform: TargetPlatform.android,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final board = find.byType(flow.NodeFlowEditor<String, String>);
      flow.NodeFlowController<String, String> camera() =>
          tester.widget<flow.NodeFlowEditor<String, String>>(board).controller;
      Offset point(String id) {
        final controller = camera();
        final node = controller.getNode(id)!;
        return tester.getTopLeft(board) +
            controller.viewport
                .toScreen(
                  flow.GraphPosition(
                    node.position.value + node.size.value.center(Offset.zero),
                  ),
                )
                .offset;
      }

      final container = ProviderScope.containerOf(
        tester.element(board),
        listen: false,
      );
      expect(
        container.read(productionCanvasServiceProvider(work).exists),
        isFalse,
      );
      expect(container.read(appDatabaseProvider.exists), isFalse);
      expect(
        tester.widget<ProductionBoard>(find.byType(ProductionBoard)).readOnly,
        isTrue,
      );
      expect(find.byType(ProductionTouchToolbar), findsOneWidget);
      expect(find.byType(CanvasZoomControl), findsOneWidget);
      expect(find.byTooltip('Add node'), findsNothing);
      expect(find.byTooltip('Rename'), findsNothing);
      final assets = find.byTooltip('Asset library');
      expect(
        find.descendant(
          of: find.byType(ProductionCanvasTools),
          matching: assets,
        ),
        findsOneWidget,
      );
      final fit = find.byTooltip('Fit to View');
      expect(tester.getCenter(assets).dx, closeTo(tester.getCenter(fit).dx, 1));
      expect(
        tester.getCenter(assets).dy,
        greaterThan(tester.getCenter(fit).dy),
      );
      expect(find.byTooltip('Import'), findsNothing);
      expect(find.byType(ProductionTextNode), findsOneWidget);
      expect(camera().getConnection('edge')!.targetNodeId, 'shot');
      expect(camera().selectedNodeIds, contains('note'));
      expect(tester.getRect(board).contains(point('note')), isTrue);
      final scale = camera().currentZoom;
      final x = point('note').dx;
      await tester.dragFrom(const Offset(355, 180), const Offset(-80, 0));
      await tester.pumpAndSettle();
      expect(point('note').dx, lessThan(x));
      await tester.tap(find.byTooltip('Fit to View'));
      await tester.pumpAndSettle();
      expect(camera().currentZoom, lessThan(scale));
      expect(tester.getRect(board).contains(point('shot')), isTrue);
      await tester.tap(find.byTooltip('Storyboard'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('1.1  Sailing'));
      await tester.pumpAndSettle();
      expect(camera().selectedNodeIds, contains('shot'));
      expect(tester.getRect(board).contains(point('shot')), isTrue);
      expect(find.byType(ProductionNodeCard), findsWidgets);
      expect(find.byType(ProductionAdoptedFrame), findsOneWidget);
      expect(find.text('In the rain'), findsOneWidget);
      await tester.tapAt(point('shot'));
      await tester.pumpAndSettle();
      expect(find.byType(SelectableText), findsNothing);
      expect(find.text('Not adopted'), findsOneWidget);
      expect(find.text('View source'), findsOneWidget);
      // 与本机共用横向工具栏，窄屏上先滚到历史按钮。
      final history = find.text('History 0');
      await tester.ensureVisible(history);
      await tester.pumpAndSettle();
      await tester.tap(history);
      await tester.pumpAndSettle();
      expect(find.byType(SelectableText), findsOneWidget);
      Navigator.of(tester.element(find.byType(SelectableText))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add to chat'));
      await tester.pumpAndSettle();
      expect(find.text('Open'), findsOneWidget);
      expect(attached?.itemId, 'shot');
      expect(attached?.label, 'Sailing');
      expect(attached?.path, '/episodes/episode/production/canvas/nodes/shot');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
