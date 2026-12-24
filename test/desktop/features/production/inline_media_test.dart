// 职责: 验证画布媒体的内联播放、转录入口、弹窗快捷键和视频文件导出。
// 关联文件:
//   lib/shared/widgets/production/inline_media.dart
//   lib/shared/widgets/production/transcription_action.dart
//   lib/shared/services/production/playback_service.dart
//   test/desktop/director/harness.dart

import 'package:reveric/desktop/features/production/platform.dart';
import 'package:reveric/shared/widgets/production/platform_adapter.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:video_player/video_player.dart';
import 'package:reveric/shared/widgets/production/inline_media.dart';
import 'package:reveric/desktop/features/asset/media_preview.dart';
import 'package:reveric/shared/widgets/production/board.dart';
import 'package:reveric/shared/widgets/production/node_bar.dart';
import 'package:reveric/shared/widgets/production/support.dart';
import 'package:reveric/shared/providers/production_canvas.dart';
import 'package:reveric/shared/widgets/production/board_source.dart';
import 'package:reveric/shared/widgets/production/node_card.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/production/builtin_voices.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/services/production/asset_queries.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/providers/settings_navigation.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/playback_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/app_background.dart';
import 'package:reveric/third/flow/vyuh_node_flow.dart' as flow;
import '../../director/harness.dart';

Widget _desktopProductionApp(Widget child) => directorTestApp(
  ProductionPlatformScope(adapter: desktopProductionPlatform, child: child),
);

void main() {
  late AppDatabase assets;
  late NovelContentDatabase db;
  late ProductionCanvasService service;
  late _Playback playback;
  setUpAll(initializeDirectorTest);
  setUp(() {
    rootBundle.clear();
    assets = AppDatabase.forTest(NativeDatabase.memory());
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    service = ProductionCanvasService(
      StoryboardService(db),
      MediaLibraryService(
        assets,
        MediaService(FfmpegRunner()),
        Directory.systemTemp,
      ),
      'work',
    );
    playback = _Playback();
  });
  tearDown(() async {
    await playback.dispose();
    await db.close();
    await assets.close();
  });

  Future<void> mount(
    WidgetTester tester, {
    String path = 'file_workspaces/work/video.mp4',
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [playbackServiceProvider.overrideWithValue(playback)],
        child: _desktopProductionApp(
          Center(
            child: SizedBox(
              width: 320,
              height: 180,
              child: ProductionInlineVideo(
                source: LocalProductionBoardSource(
                  service,
                  target: service.canvasRef('canvas'),
                  readOnly: false,
                ),
                nodeId: 'node',
                filePath: path,
                selected: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<TestGesture> hover(WidgetTester tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byType(ProductionInlineVideo)));
    await tester.pump();
    return mouse;
  }

  for (final type in ['audio', 'video']) {
    testWidgets(
      'standalone $type transcribe opens provider settings when no ASR model is configured',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final root = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('production-transcription-'),
        ))!;
        try {
          final builtin = type == 'audio'
              ? productionBuiltinVoices.first
              : null;
          final assetId = builtin?.assetId ?? 'standalone-asset';
          final path = builtin != null
              ? 'file_workspaces/shared/audio/builtin_voice_${builtin.id}.wav'
              : 'file_workspaces/work/source.mp4';
          await tester.runAsync(() async {
            final file = File('${root.path}/$path');
            await file.parent.create(recursive: true);
            await file.writeAsBytes([1]);
          });
          service = ProductionCanvasService(
            StoryboardService(db),
            MediaLibraryService(assets, _Media(hasAudio: true), root),
            'work',
          );
          await assets.assetDao.insertAsset(
            AssetsCompanion.insert(
              id: assetId,
              type: type,
              novelId: Value(builtin == null ? 'work' : null),
              source: Value(builtin == null ? 'uploaded' : 'bundled'),
              path: Value(path),
              purpose: 'upload',
              inLibrary: const Value(true),
              content: Value(
                type == 'audio'
                    ? const AudioAssetContent(mimeType: 'audio/wav')
                    : const VideoAssetContent(mimeType: 'video/mp4'),
              ),
            ),
          );
          final episode = (await ScreenplayService(
            db,
          ).createInitialStructure()).episodeId;
          final canvas = await service.ensureCanvas(episode);
          final node = (await tester.runAsync(
            () => service.addMedia(canvas.id, assetId),
          ))!;
          expect(node.clipId, isNull);
          final opened = <String>[];
          final navigation = SettingsNavigation()
            ..openSection = (section) async => opened.add(section);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                aiSettingsProvider.overrideWithValue(const AiSettings()),
                settingsNavigationProvider.overrideWithValue(navigation),
              ],
              child: _desktopProductionApp(
                Center(
                  child: ProductionNodeBar(
                    service: service,
                    path: db.filePath,
                    node: node,
                    clip: null,
                    segmentLabels: const {},
                    onPreview: null,
                    onSource: null,
                    onToSegments: null,
                    onCopy: null,
                    onDelete: () {},
                    onOpenDirector: (_) {},
                    onSelectNode: (_) {},
                    onExport: (_) async {},
                  ),
                ),
              ),
            ),
          );
          await tester.runAsync(() => service.library.probePath(path));
          await tester.pumpAndSettle();

          const configHint =
              'Configure a transcription model in AI provider settings';
          final transcribe = find.text('Transcribe');
          expect(transcribe, findsOneWidget);
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: tester.getCenter(transcribe));
          await tester.pumpAndSettle();
          expect(find.text(configHint), findsOneWidget);
          await tester.tap(transcribe);
          await tester.pumpAndSettle();
          expect(opened, ['providers']);
          expect(find.byType(SnackBar), findsNothing);
          await mouse.removePointer();

          await tester.tap(find.byTooltip('More actions'));
          await tester.pumpAndSettle();
          expect(find.text('Delete'), findsOneWidget);
          expect(
            find.text('Remove from library'),
            builtin != null ? findsNothing : findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await tester.runAsync(() => root.delete(recursive: true));
        }
      },
    );
  }

  for (final type in ['image', 'video']) {
    for (final generated in [false, true]) {
      testWidgets(
        '$type generated=$generated opens from double tap and toolbar and supports video actions',
        (tester) async {
          tester.view.physicalSize = const Size(1400, 1000);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final root = (await tester.runAsync(
            () => Directory.systemTemp.createTemp('production-preview-'),
          ))!;
          final path =
              'file_workspaces/work/source.${type == 'image' ? 'png' : 'mp4'}';
          try {
            await tester.runAsync(() async {
              final file = File('${root.path}/$path');
              await file.parent.create(recursive: true);
              await file.writeAsBytes(
                type == 'image'
                    ? base64Decode(
                        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
                      )
                    : [1],
              );
            });
            service = ProductionCanvasService(
              StoryboardService(db),
              MediaLibraryService(assets, _Media(), root),
              'work',
            );
            await assets.assetDao.insertAsset(
              AssetsCompanion.insert(
                id: 'preview-asset',
                type: type,
                name: const Value('断天河｜成片 v1.mp4'),
                purpose: 'upload',
                novelId: const Value('work'),
                path: Value(path),
                content: Value(
                  type == 'image'
                      ? const ImageAssetContent(mimeType: 'image/png')
                      : const VideoAssetContent(mimeType: 'video/mp4'),
                ),
              ),
            );
            final episode = (await ScreenplayService(
              db,
            ).createInitialStructure()).episodeId;
            final canvas = await service.ensureCanvas(episode);
            ProductionClipRow? clip;
            late CanvasNode node;
            if (generated) {
              clip = type == 'image'
                  ? await service.shots.createImage(episode)
                  : await service.shots.createVideo(episode);
              node = await service.shots.ensureClipNode(clip.id);
              await tester.runAsync(
                () => service.adopt(node.id, 'preview-asset'),
              );
              clip = await service.shots.getShot(clip.id);
            } else {
              node = (await tester.runAsync(
                () => service.addMedia(canvas.id, 'preview-asset'),
              ))!;
            }
            final previewApp = ProviderScope(
              overrides: [
                assetQueriesProvider(
                  localSource,
                ).overrideWithValue(LocalAssetQueries(assets)),
                appBackgroundActiveProvider.overrideWithValue(false),
                aiSettingsProvider.overrideWithValue(AiSettings.defaults()),
                mediaLibraryServiceProvider.overrideWithValue(service.library),
                playbackServiceProvider.overrideWithValue(playback),
              ],
              child: _desktopProductionApp(
                Builder(
                  builder: (context) => ProductionBoard(
                    service: service,
                    canvasId: canvas.id,
                    selected: node.id,
                    segments: const [],
                    segmentLabels: const {},
                    sceneLabels: const {},
                    camera: ProductionBoardCamera(),
                    onSelect: (_) {},
                    onClear: () {},
                    onConnect: (_, _, _) {},
                    onOpenDirector: (_) {},
                    bar: ProductionNodeBar(
                      service: service,
                      path: root.path,
                      node: node,
                      clip: clip,
                      segmentLabels: const {},
                      onPreview: () => productionRun(
                        context,
                        () => previewProductionAsset(
                          context,
                          service,
                          'preview-asset',
                          nodeId: node.id,
                        ),
                      ),
                      onSource: null,
                      onToSegments: null,
                      onCopy: null,
                      onDelete: () {},
                      onOpenDirector: (_) {},
                      onSelectNode: (_) {},
                      onExport: (_) async {},
                    ),
                  ),
                ),
              ),
            );
            String? addedPath;
            String? addedCaption;
            await tester.pumpWidget(
              ProductionFrameChatScope(
                episodeId: episode,
                onAdd: (reference, caption, image) async {
                  expect(image.name, endsWith('_frame_1000.png'));
                  addedPath = reference.path;
                  addedCaption = caption;
                },
                child: previewApp,
              ),
            );
            await tester.pumpAndSettle();
            expect(
              find.descendant(
                of: find.byType(ProductionNodeBar),
                matching: find.text('Copy'),
              ),
              type == 'image' ? findsOneWidget : findsNothing,
            );
            Future<void> expectPreview({bool keyboard = false}) async {
              for (
                var i = 0;
                i < 50 && find.byType(MediaPreviewDialog).evaluate().isEmpty;
                i++
              ) {
                await tester.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 10)),
                );
                await tester.pump(const Duration(milliseconds: 20));
              }
              await tester.pumpAndSettle();
              expect(find.byType(MediaPreviewDialog), findsOneWidget);
              expect(
                tester
                    .widget<MediaPreviewDialog>(find.byType(MediaPreviewDialog))
                    .media!
                    .resource
                    .asset,
                (source: localSource, assetId: 'preview-asset'),
              );
              if (type == 'video') {
                expect(playback.player.value.isPlaying, isTrue);
                expect(
                  find.descendant(
                    of: find.byType(MediaPreviewDialog),
                    matching: find.byType(VideoPlayer),
                  ),
                  findsOneWidget,
                );
              }
              if (keyboard) {
                playback.player.value = playback.player.value.copyWith(
                  duration: const Duration(seconds: 12),
                  position: const Duration(seconds: 3),
                );
                await tester.sendKeyEvent(LogicalKeyboardKey.space);
                expect(playback.player.value.isPlaying, isFalse);
                await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
                expect(
                  playback.player.value.position,
                  const Duration(seconds: 8),
                );
                await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
                expect(
                  playback.player.value.position,
                  const Duration(seconds: 12),
                );
                await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
                expect(
                  playback.player.value.position,
                  const Duration(seconds: 7),
                );
                await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
                await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
                expect(playback.player.value.position, Duration.zero);
                expect(playback.player.value.isPlaying, isFalse);
                await tester.sendKeyEvent(LogicalKeyboardKey.space);
                expect(playback.player.value.isPlaying, isTrue);
                await tester.sendKeyEvent(LogicalKeyboardKey.escape);
              } else if (type == 'video') {
                addedPath = null;
                addedCaption = null;
                await tester.tap(find.text('Add to chat'));
                // PNG encoding completes on the engine thread.
                for (var i = 0; i < 50 && addedPath == null; i++) {
                  await tester.pump(const Duration(milliseconds: 20));
                  await tester.runAsync(
                    () =>
                        Future<void>.delayed(const Duration(milliseconds: 10)),
                  );
                }
                await tester.pumpAndSettle();
                expect(
                  addedPath,
                  '/episodes/$episode/production/canvas/nodes/${node.id}',
                );
                expect(addedCaption, '00:01.000 · Approx. frame 31');
              } else {
                await tester.tap(find.byTooltip('Close'));
              }
              await tester.pumpAndSettle();
              expect(find.byType(MediaPreviewDialog), findsNothing);
              expect(playback.active.value, isNull);
            }

            // 用真实双击覆盖画布与卡片内部播放手势的竞争。
            final card = find.byType(ProductionNodeCard);
            await tester.tapAt(tester.getCenter(card));
            await tester.pump(const Duration(milliseconds: 50));
            await tester.tapAt(tester.getCenter(card));
            await expectPreview(keyboard: type == 'video' && !generated);
            await tester.tap(
              find.descendant(
                of: find.byType(ProductionNodeBar),
                matching: find.text(type == 'video' ? 'Play' : 'View'),
              ),
            );
            await expectPreview();
            // 关闭后可重新双击，不残留防重入状态。
            final controller = tester
                .widget<flow.NodeFlowEditor<String, String>>(
                  find.byType(flow.NodeFlowEditor<String, String>),
                )
                .controller;
            controller.events.node!.onDoubleTap!(controller.getNode(node.id)!);
            await expectPreview();
            if (type == 'video' && !generated) {
              final original = FileSelectorPlatform.instance;
              final panel = _SavePanel();
              FileSelectorPlatform.instance = panel;
              addTearDown(() => FileSelectorPlatform.instance = original);
              final output = File('${root.path}/exported.mp4');
              await tester.tap(find.byTooltip('More actions'));
              await tester.pumpAndSettle();
              await tester.runAsync(() async {
                await tester.tap(find.text('Export').hitTestable().last);
                for (
                  var attempt = 0;
                  attempt < 50 && panel.names.isEmpty;
                  attempt++
                ) {
                  await Future<void>.delayed(const Duration(milliseconds: 10));
                }
              });
              expect(panel.names, ['断天河｜成片 v1.mp4']);
              expect(output.existsSync(), isFalse);
              await tester.pumpAndSettle();
              panel.path = output.path;
              await tester.runAsync(() async {
                await tester.tap(
                  find.descendant(
                    of: find.byType(ProductionNodeBar),
                    matching: find.text('Export'),
                  ),
                );
                for (
                  var attempt = 0;
                  attempt < 50 &&
                      (!output.existsSync() || output.lengthSync() == 0);
                  attempt++
                ) {
                  await Future<void>.delayed(const Duration(milliseconds: 10));
                }
              });
              expect(panel.names, ['断天河｜成片 v1.mp4', '断天河｜成片 v1.mp4']);
              expect(output.readAsBytesSync(), [1]);
            }
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
            await tester.runAsync(() => root.delete(recursive: true));
          }
        },
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }
  }

  testWidgets(
    'hover waits 500ms, plays an unselected node and exits to its poster',
    (tester) async {
      await mount(tester);
      final mouse = await hover(tester);
      await tester.pump(const Duration(milliseconds: 499));
      expect(playback.opens, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(playback.opens, ['video.mp4']);
      expect(playback.player.value.isPlaying, isTrue);
      expect(find.byType(VideoPlayer), findsOneWidget);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(playback.active.value, isNull);
      expect(find.byType(ProductionPlayMark), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );

  testWidgets('brief hover and removal cancel the delayed open', (
    tester,
  ) async {
    await mount(tester);
    final mouse = await hover(tester);
    await tester.pump(const Duration(milliseconds: 200));
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(seconds: 1));
    expect(playback.opens, isEmpty);
    await mouse.moveTo(tester.getCenter(find.byType(ProductionInlineVideo)));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    expect(playback.opens, isEmpty);
  });

  testWidgets('exiting while opening releases the pending preview', (
    tester,
  ) async {
    playback.gate = Completer<void>();
    await mount(tester);
    final mouse = await hover(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(playback.opens, ['video.mp4']);
    await mouse.moveTo(Offset.zero);
    playback.gate!.complete();
    await tester.pump();
    expect(playback.active.value, isNull);
    expect(find.byType(VideoPlayer), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('click plays immediately and cancels the hover timer', (
    tester,
  ) async {
    await mount(tester);
    final mouse = await hover(tester);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byType(ProductionPlayMark));
    await tester.pump();
    expect(playback.opens, ['video.mp4']);
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(seconds: 1));
    expect(playback.opens, hasLength(1));
    expect(playback.active.value, productionInlineOwner('node'));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('replacing the video cancels the old hover timer', (
    tester,
  ) async {
    await mount(tester);
    await hover(tester);
    await tester.pump(const Duration(milliseconds: 200));
    await mount(tester, path: 'file_workspaces/work/replacement.mp4');
    await tester.pump(const Duration(seconds: 1));
    expect(playback.opens, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'renders extracted video first frame when idle and falls back cleanly on error',
    (tester) async {
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('inline-thumb-'),
      ))!;
      final media = _Media();
      final localService = ProductionCanvasService(
        StoryboardService(db),
        MediaLibraryService(assets, media, root),
        'work',
      );
      try {
        await tester.runAsync(() async {
          final first = File('${root.path}/file_workspaces/work/video.mp4');
          final broken = File('${root.path}/file_workspaces/work/broken.mp4');
          await first.parent.create(recursive: true);
          await first.writeAsBytes(const [1, 2, 3, 4]);
          await broken.writeAsBytes(const [5, 6, 7, 8]);
        });
        Widget buildInline(String path) => ProviderScope(
          overrides: [playbackServiceProvider.overrideWithValue(playback)],
          child: _desktopProductionApp(
            Center(
              child: SizedBox(
                width: 320,
                height: 180,
                child: ProductionInlineVideo(
                  source: LocalProductionBoardSource(
                    localService,
                    target: localService.canvasRef('canvas'),
                    readOnly: false,
                  ),
                  nodeId: 'node',
                  filePath: path,
                  selected: false,
                ),
              ),
            ),
          ),
        );

        await tester.pumpWidget(buildInline('file_workspaces/work/video.mp4'));
        final decodedImage = find.byWidgetPredicate(
          (widget) => widget is RawImage && widget.image != null,
        );
        for (var i = 0; i < 50 && decodedImage.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
        }
        expect(decodedImage, findsOneWidget);
        expect(media.thumbnailCalls, 1);
        expect(find.byType(ErrorWidget), findsNothing);

        await tester.pumpWidget(buildInline('file_workspaces/work/video.mp4'));
        await tester.pump();
        expect(media.thumbnailCalls, 1);

        media.failThumbnail = true;
        await tester.pumpWidget(buildInline('file_workspaces/work/broken.mp4'));
        final placeholder = find.byWidgetPredicate(
          (widget) =>
              widget is RevericIcon &&
              widget.assetPath == RevericIcons.movie_outlined,
        );
        for (var i = 0; i < 20 && media.thumbnailCalls < 2; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
        }
        expect(media.thumbnailCalls, 2);
        expect(placeholder, findsOneWidget);
        expect(decodedImage, findsNothing);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(() => root.delete(recursive: true));
      }
    },
  );
}

class _Media extends MediaService {
  _Media({this.hasAudio = false}) : super(FfmpegRunner());

  final bool hasAudio;

  int thumbnailCalls = 0;
  bool failThumbnail = false;

  @override
  Future<MediaInfo> probe(
    String path, {
    MediaCancellation? cancellation,
  }) async => MediaInfo(
    duration: const Duration(seconds: 5),
    hasAudio: hasAudio,
    hasVideo: true,
    width: 320,
    height: 180,
  );

  @override
  Future<void> captureThumbnail(
    String input,
    File output, {
    MediaCancellation? cancellation,
  }) async {
    if (cancellation?.cancelled == true) {
      throw const MediaException(MediaFailure.cancelled);
    }
    thumbnailCalls++;
    if (failThumbnail) {
      throw const MediaException(MediaFailure.encoding_failed);
    }
    await output.writeAsBytes(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      ),
    );
  }
}

class _SavePanel extends FileSelectorPlatform {
  final names = <String?>[];
  String? path;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    names.add(options.suggestedName);
    final destination = path;
    return destination == null ? null : FileSaveLocation(destination);
  }
}

class _Playback extends PlaybackService {
  @override
  Future<VideoFrameCapture> captureFrame(String owner) async {
    expect(active.value, owner);
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xff0000ff), ui.BlendMode.src);
    final picture = recorder.endRecording();
    try {
      return (
        image: picture.toImageSync(2, 2),
        timestamp: const Duration(seconds: 1),
        frameNumber: 31,
      );
    } finally {
      picture.dispose();
    }
  }

  final opens = <String>[];
  Completer<void>? gate;
  String? owner;
  @override
  final player = _Player();

  @override
  Future<void> open({
    required String owner,
    required String path,
    bool play = false,
  }) async {
    this.owner = owner;
    opens.add(path.split(Platform.pathSeparator).last);
    await gate?.future;
    if (this.owner != owner) {
      return;
    }
    player.value = VideoPlayerValue(
      duration: const Duration(seconds: 5),
      size: const Size(320, 180),
      isInitialized: true,
      isPlaying: play,
    );
    active.value = owner;
  }

  @override
  Future<void> release(String owner) async {
    if (this.owner == owner) {
      this.owner = null;
      await Future<void>.value();
      active.value = null;
    }
  }

  @override
  Future<void> dispose() async {
    await player.dispose();
    active.dispose();
  }
}

class _Player extends VideoPlayerController {
  _Player() : super.file(File('unused.mp4'));

  @override
  Future<void> pause() async => value = value.copyWith(isPlaying: false);

  @override
  Future<void> play() async => value = value.copyWith(isPlaying: true);

  @override
  Future<void> seekTo(Duration position) async {
    value = value.copyWith(isCompleted: false, position: position);
  }
}
