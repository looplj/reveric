// 职责: 验证移动画布的触控手势、编辑弹层、规格面板与媒体预览。
// 关联文件:
//   lib/shared/widgets/production/region.dart
//   lib/shared/widgets/production/board.dart
//   lib/mobile/features/production/platform.dart
//   lib/mobile/widgets/sheet.dart
//   lib/mobile/widgets/production_media_preview.dart

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/mobile/features/production/platform.dart';
import 'package:reveric/mobile/widgets/production_media_preview.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/video/catalog.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/playback_service.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/app_background.dart';
import 'package:reveric/shared/widgets/md/reveric_markdown_editor.dart';
import 'package:reveric/shared/widgets/production/asset_picker.dart';
import 'package:reveric/shared/widgets/production/edit_session.dart';
import 'package:reveric/shared/widgets/production/history_region.dart';
import 'package:reveric/shared/widgets/production/image_composer.dart';
import 'package:reveric/shared/widgets/production/node_bar.dart';
import 'package:reveric/shared/widgets/production/platform_adapter.dart';
import 'package:reveric/shared/widgets/production/region.dart';
import 'package:reveric/shared/widgets/production/spec_panel.dart';
import 'package:reveric/third/flow/vyuh_node_flow.dart' as flow;
import 'package:video_player/video_player.dart';

import '../../../desktop/director/harness.dart';

void main() {
  setUpAll(initializeDirectorTest);
  setUp(() => rootBundle.clear());

  for (final size in [const Size(800, 380), const Size(640, 320)]) {
    testWidgets('shared mobile canvas touch and left editing sheets at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final main = AppDatabase.forTest(NativeDatabase.memory());
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final library = MediaLibraryService(
        main,
        MediaService(FfmpegRunner()),
        Directory.systemTemp,
      );
      const id = 'mobile-canvas';
      const path = 'memory:mobile-canvas';
      await ScreenplayService(db).createCanvasStructure();
      await main.novelDao.create(
        id: id,
        title: 'Mobile canvas',
        description: '',
        contentKind: contentKindCanvas,
        contentDatabasePath: path,
      );
      final novel = (await main.novelDao.get(id))!;
      final service = ProductionCanvasService(
        StoryboardService(db, contentKind: contentKindCanvas),
        library,
        id,
      );
      final canvas = await service.ensureCanvas('');
      final notes = await service.addText(
        canvas.id,
        title: 'Scene notes',
        content: 'Opening shot',
      );
      final image = await service.addImage(canvas.id);
      await service.shots.restoreInputs(image.clipId!, [
        ProductionInput.text(notes.id).toJson(),
      ]);
      await service.move(notes.id, 20, 220);
      await service.move(image.id, 384, 220);

      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(main),
              appSettingsDatabaseProvider.overrideWithValue(main),
              novelContentDatabaseProvider(path).overrideWithValue(db),
              mediaLibraryServiceProvider.overrideWithValue(library),
              appBackgroundActiveProvider.overrideWithValue(false),
            ],
            child: directorTestApp(
              ProductionHistoryRegion(
                novel: novel,
                episodeId: '',
                child: ProductionCanvasRegion(
                  platform: const MobileProductionPlatformAdapter(),
                  novel: novel,
                  episodeId: '',
                  registerFlush: (_) {},
                  sceneActions: ProductionSceneActions(
                    openDirector: (_, {canvas}) async {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final board = find.byType(flow.NodeFlowEditor<String, String>);
        final editor = tester.widget<flow.NodeFlowEditor<String, String>>(
          board,
        );
        expect(editor.marqueeSelectionOnDrag, isFalse);

        final before = editor.controller.viewport;
        await tester.dragFrom(
          Offset(size.width - 26, 30),
          const Offset(-38, 24),
        );
        await tester.pumpAndSettle();
        expect(editor.controller.viewport, isNot(before));

        final zoom = editor.controller.currentZoom;
        final left = await tester.startGesture(
          Offset(size.width - 180, 54),
          pointer: 21,
        );
        final right = await tester.startGesture(
          Offset(size.width - 92, 54),
          pointer: 22,
        );
        await left.moveBy(const Offset(-18, 0));
        await right.moveBy(const Offset(18, 0));
        await left.moveBy(const Offset(-13, 0));
        await right.moveBy(const Offset(13, 0));
        await left.up();
        await right.up();
        await tester.pumpAndSettle();
        expect(editor.controller.currentZoom, greaterThan(zoom));
        editor.controller.setViewport(before);
        await tester.pumpAndSettle();

        Offset point(String id) {
          final node = editor.controller.getNode(id)!;
          return tester.getTopLeft(board) +
              editor.controller.viewport
                  .toScreen(
                    flow.GraphPosition(
                      node.position.value + const Offset(12, 12),
                    ),
                  )
                  .offset;
        }

        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        await tester.tapAt(point(image.id));
        await tester.pumpAndSettle();
        expect(find.byType(ProductionImageComposer), findsNothing);
        final menu = find
            .descendant(
              of: find.byType(ProductionNodeBar),
              matching: find.byType(IconButton),
            )
            .last;
        expect(tester.getRect(menu).height, greaterThanOrEqualTo(44));
        expect(menu.hitTestable(), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('production-open-composer')),
        );
        await tester.pumpAndSettle();
        final composer = find.byType(ProductionImageComposer);
        expect(composer, findsOneWidget);
        expect(tester.getTopLeft(composer).dx, 0);
        expect(tester.getTopRight(composer).dx, lessThan(size.width));
        await tester.tap(find.text('View prompt'));
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is SelectableText && widget.data == 'Opening shot',
          ),
          findsOneWidget,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(composer, findsOneWidget);
        expect(await main.select(main.generationTasks).get(), isEmpty);
        tester.view.viewInsets = const FakeViewPadding(bottom: 140);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        tester.view.resetViewInsets();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(composer, findsNothing);

        await tester.dragFrom(point(notes.id), const Offset(30, 22));
        await tester.pumpAndSettle();
        expect((await service.requireNode(notes.id)).x, greaterThan(20));

        await tester.longPressAt(point(notes.id));
        await tester.pumpAndSettle();
        final leftSheet = find.byKey(const ValueKey('mobile-side-sheet'));
        expect(tester.getTopLeft(leftSheet).dx, 0);
        await tester.tapAt(Offset(size.width - 10, 40));
        await tester.pumpAndSettle();

        final bar = find.byType(ProductionNodeBar);
        final view = find.descendant(of: bar, matching: find.text('View'));
        await tester.tap(view);
        await tester.pumpAndSettle();
        final markdown = find.descendant(
          of: leftSheet,
          matching: find.byType(RevericMarkdownEditor),
        );
        expect(markdown, findsOneWidget);
        expect(tester.getTopLeft(leftSheet).dx, 0);
        tester.widget<RevericMarkdownEditor>(markdown).controller.text =
            'Edited in the side sheet';
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(
          (await service.requireNode(notes.id)).content,
          'Edited in the side sheet',
        );

        await tester.tap(find.byTooltip('Asset library'));
        await tester.pumpAndSettle();
        expect(find.byType(ProductionAssetPicker), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await db.close();
          await main.close();
        });
      }
    });
  }

  testWidgets('mobile spec selections update within the same sheet', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 380);
    addTearDown(tester.view.reset);
    final sample = ValueNotifier(false);
    final selectedResolution = ValueNotifier('1080p');
    addTearDown(sample.dispose);
    addTearDown(selectedResolution.dispose);
    await tester.pumpWidget(
      directorTestApp(
        ProductionPlatformScope(
          adapter: const MobileProductionPlatformAdapter(),
          child: Center(
            child: ValueListenableBuilder(
              valueListenable: selectedResolution,
              builder: (context, value, _) => ProductionSpecPill(
                ratios: const ['16:9', '9:16'],
                resolutions: const ['720p', '1080p'],
                ratio: '16:9',
                resolution: value,
                sample: sample,
                sampleResolution: '480p',
                onChanged: ({ratio, resolution}) {
                  if (resolution != null) selectedResolution.value = resolution;
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('16:9 · 1080P'));
    await tester.pumpAndSettle();

    final panel = find.byType(ProductionSpecPanel);
    final accent = RevericTheme.colorsOf(tester.element(panel)).accent;
    Color optionBorder(String label) {
      final text = find.descendant(of: panel, matching: find.text(label));
      final options = tester.widgetList<Material>(
        find.ancestor(of: text, matching: find.byType(Material)),
      );
      final shape = options
          .map((option) => option.shape)
          .whereType<RoundedRectangleBorder>()
          .firstWhere((shape) => shape.side != BorderSide.none);
      return shape.side.color;
    }

    await tester.tap(find.text('Sample'));
    await tester.pumpAndSettle();
    expect(sample.value, isTrue);
    expect(optionBorder('Sample'), accent);
    expect(optionBorder('1080P'), isNot(accent));

    await tester.tap(find.text('720P'));
    await tester.pumpAndSettle();
    expect(selectedResolution.value, '720p');
    expect(sample.value, isFalse);
    expect(optionBorder('720P'), accent);
    expect(optionBorder('Sample'), isNot(accent));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'custom video audio can return to default within the mobile sheet',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 380);
      addTearDown(tester.view.reset);
      final audio = ValueNotifier<bool?>(null);
      addTearDown(audio.dispose);
      await tester.pumpWidget(
        directorTestApp(
          ProductionPlatformScope(
            adapter: const MobileProductionPlatformAdapter(),
            child: Center(
              child: ValueListenableBuilder(
                valueListenable: audio,
                builder: (context, value, _) => ProductionSpecPill(
                  ratios: const ['16:9'],
                  resolutions: const ['720P'],
                  ratio: '16:9',
                  resolution: '720P',
                  audio: value,
                  onAudio: (value) => audio.value = value,
                  onAudioDefault: () => audio.value = null,
                  onChanged: ({ratio, resolution}) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ProductionSpecPill));
      await tester.pumpAndSettle();
      for (final (label, expected) in [
        ('Audio off', false),
        ('Audio on', true),
        ('Default', null),
      ]) {
        final option = find.descendant(
          of: find.byType(ProductionSpecPanel),
          matching: find.text(label),
        );
        await tester.ensureVisible(option);
        await tester.pumpAndSettle();
        await tester.tap(option);
        await tester.pumpAndSettle();
        expect(audio.value, expected);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('all Bach specs remain reachable at 640×320 with large text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 320);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final bach = videoModelsCatalog['Bach-1.0-Pro']!;
    final audio = ValueNotifier(bach.requestDefaults.audio!);
    addTearDown(audio.dispose);
    await tester.pumpWidget(
      directorTestApp(
        ProductionPlatformScope(
          adapter: const MobileProductionPlatformAdapter(),
          child: Center(
            child: ValueListenableBuilder(
              valueListenable: audio,
              builder: (context, value, _) => ProductionSpecPill(
                ratios: bach.capabilities.ratios.toList(),
                resolutions: bach.capabilities.resolutions.toList(),
                ratio: '16:9',
                resolution: '1080p',
                audio: value,
                onAudio: (value) => audio.value = value,
                onChanged: ({ratio, resolution}) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('16:9 · 1080P · '));
    await tester.pumpAndSettle();

    expect(find.byType(ProductionRatioBox), findsNWidgets(7));
    expect(tester.takeException(), isNull);
    final toggle = find.byType(Switch);
    expect(toggle.hitTestable(), findsNothing);
    final scrollable = find.descendant(
      of: find.byType(ProductionSpecPanel),
      matching: find.byType(Scrollable),
    );
    await tester.drag(scrollable, const Offset(0, -160));
    await tester.pumpAndSettle();
    expect(toggle.hitTestable(), findsOneWidget);
    await tester.tap(find.text('Generate audio'));
    await tester.pumpAndSettle();
    expect(audio.value, isFalse);
    expect(tester.widget<Switch>(toggle).value, isFalse);
    await tester.tap(find.text('Generate audio'));
    await tester.pumpAndSettle();
    expect(audio.value, isTrue);
    expect(tester.widget<Switch>(toggle).value, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'portrait canvas opens bottom sheets for composer, menu, text view and asset picker',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 780);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final main = AppDatabase.forTest(NativeDatabase.memory());
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final library = MediaLibraryService(
        main,
        MediaService(FfmpegRunner()),
        Directory.systemTemp,
      );
      const id = 'portrait-mobile-canvas';
      const path = 'memory:portrait-mobile-canvas';
      await ScreenplayService(db).createCanvasStructure();
      await main.novelDao.create(
        id: id,
        title: 'Portrait mobile canvas',
        description: '',
        contentKind: contentKindCanvas,
        contentDatabasePath: path,
      );
      final novel = (await main.novelDao.get(id))!;
      final service = ProductionCanvasService(
        StoryboardService(db, contentKind: contentKindCanvas),
        library,
        id,
      );
      final canvas = await service.ensureCanvas('');
      final notes = await service.addText(
        canvas.id,
        title: 'Portrait notes',
        content: 'Initial note',
      );
      final image = await service.addImage(canvas.id);
      await service.move(notes.id, 40, 120);
      await service.move(image.id, 40, 380);

      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(main),
              appSettingsDatabaseProvider.overrideWithValue(main),
              novelContentDatabaseProvider(path).overrideWithValue(db),
              mediaLibraryServiceProvider.overrideWithValue(library),
              appBackgroundActiveProvider.overrideWithValue(false),
            ],
            child: directorTestApp(
              ProductionHistoryRegion(
                novel: novel,
                episodeId: '',
                child: ProductionCanvasRegion(
                  platform: const MobileProductionPlatformAdapter(),
                  novel: novel,
                  episodeId: '',
                  registerFlush: (_) {},
                  sceneActions: ProductionSceneActions(
                    openDirector: (_, {canvas}) async {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final board = find.byType(flow.NodeFlowEditor<String, String>);
        final editor = tester.widget<flow.NodeFlowEditor<String, String>>(
          board,
        );
        Offset point(String nodeId) {
          final node = editor.controller.getNode(nodeId)!;
          return tester.getTopLeft(board) +
              editor.controller.viewport
                  .toScreen(
                    flow.GraphPosition(
                      node.position.value + const Offset(14, 14),
                    ),
                  )
                  .offset;
        }

        await tester.tapAt(point(image.id));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('production-open-composer')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsOneWidget);
        expect(find.byType(ProductionImageComposer), findsOneWidget);
        expect(
          tester.getSize(find.byType(ProductionImageComposer)).width,
          lessThanOrEqualTo(360),
        );
        tester.view.viewInsets = const FakeViewPadding(bottom: 240);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        tester.view.resetViewInsets();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        await tester.longPressAt(point(notes.id));
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Asset library'));
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsOneWidget);
        expect(find.byType(ProductionAssetPicker), findsOneWidget);
        expect(find.byType(VerticalDivider), findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await db.close();
          await main.close();
        });
      }
    },
  );

  testWidgets(
    'all Bach specs fit cleanly in a portrait bottom sheet at 360x780',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 780);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final bach = videoModelsCatalog['Bach-1.0-Pro']!;
      final audio = ValueNotifier(bach.requestDefaults.audio!);
      addTearDown(audio.dispose);
      await tester.pumpWidget(
        directorTestApp(
          ProductionPlatformScope(
            adapter: const MobileProductionPlatformAdapter(),
            child: Center(
              child: ValueListenableBuilder(
                valueListenable: audio,
                builder: (context, value, _) => ProductionSpecPill(
                  ratios: bach.capabilities.ratios.toList(),
                  resolutions: bach.capabilities.resolutions.toList(),
                  ratio: '16:9',
                  resolution: '1080p',
                  audio: value,
                  onAudio: (value) => audio.value = value,
                  onChanged: ({ratio, resolution}) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('16:9 · 1080P · '));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(ProductionRatioBox), findsNWidgets(7));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  test(
    'mobile preview failure context excludes file names and proxy URLs',
    () async {
      const audio = (
        path: 'assets/audio/voices/warm-male.wav',
        type: 'audio',
        startAt: Duration.zero,
        origin: PreviewOrigin.asset,
      );
      final local = await audio.failureContext();
      expect(
        local,
        contains(
          'type=audio source=asset ext=.wav bytes=${await File(audio.path).length()}',
        ),
      );
      expect(local, isNot(contains('warm-male')));
      final missing = await (
        path: 'missing/private.MP4',
        type: 'video',
        startAt: Duration.zero,
        origin: PreviewOrigin.temporary,
      ).failureContext();
      expect(missing, contains('source=temporary ext=.mp4 bytes=unknown'));
      expect(missing, isNot(contains('private')));
      final remote = await (
        path: 'http://127.0.0.1:9123/private?token=secret',
        type: 'video',
        startAt: Duration.zero,
        origin: PreviewOrigin.proxy,
      ).failureContext();
      expect(remote, endsWith('type=video source=proxy'));
      expect(remote, isNot(contains('secret')));
    },
  );

  const exceedsCapabilities =
      'MediaCodecVideoRenderer error, format=Format(5040, 2160), '
      'format_supported=NO_EXCEEDS_CAPABILITIES';
  const playbackHint = '试试分辨率较低的版本，或在电脑上观看。';
  for (final (reason, error, expected) in [
    (
      'video renderer exceeds device capabilities',
      PlatformException(code: 'VideoError', message: exceedsCapabilities),
      playbackHint,
    ),
    (
      'Media3 reports a decoder limit',
      PlatformException(code: 'VideoError', details: {'errorCode': 4004}),
      playbackHint,
    ),
    (
      'source error',
      PlatformException(code: 'VideoError', message: 'Source error'),
      '暂时无法播放，请稍后重试',
    ),
  ]) {
    testWidgets('mobile preview explains $reason', (tester) async {
      final playback = _PreviewPlayback()..openError = error;
      addTearDown(playback.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [playbackServiceProvider.overrideWithValue(playback)],
          child: directorTestApp(
            const MobileProductionMediaPage(
              source: (
                path: 'http://127.0.0.1:9123/preview',
                type: 'video',
                startAt: Duration.zero,
                origin: PreviewOrigin.proxy,
              ),
            ),
            locale: const Locale('zh', 'CN'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(expected), findsOneWidget);
      expect(find.textContaining('MediaCodec'), findsNothing);
      if (expected != playbackHint) {
        expect(find.text(playbackHint), findsNothing);
      }
    });
  }

  testWidgets('mobile preview opens audio paused and honors video autoplay', (
    tester,
  ) async {
    final playback = _PreviewPlayback();
    addTearDown(playback.dispose);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    late BuildContext previewContext;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [playbackServiceProvider.overrideWithValue(playback)],
        child: directorTestApp(
          Builder(
            builder: (context) {
              previewContext = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    const platform = MobileProductionPlatformAdapter();
    for (final (type, path, autoplay) in [
      ('audio', 'voice.m4a', false),
      ('video', 'scene.mp4', true),
    ]) {
      final closed = platform.previewMedia(
        previewContext,
        path: path,
        name: path,
        type: type,
        resolver: const _PreviewResolver(),
        autoplay: autoplay,
      );
      await tester.pumpAndSettle();
      expect(playback.player.value.isPlaying, autoplay);
      expect(find.byTooltip(autoplay ? 'Pause' : 'Play'), findsOneWidget);
      if (!autoplay) {
        await tester.tap(find.byTooltip('Play'));
        await tester.pumpAndSettle();
        expect(playback.player.value.isPlaying, isTrue);
      } else {
        playback.player.value = const VideoPlayerValue.erroneous(
          exceedsCapabilities,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('lower resolution'), findsOneWidget);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await closed;
      expect(playback.active.value, isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}

class _PreviewResolver implements MediaPathResolver {
  const _PreviewResolver();

  @override
  String resolvePath(String stored) => stored;
}

class _PreviewPlayback extends PlaybackService {
  PlatformException? openError;

  @override
  final player = _PreviewPlayer();

  @override
  Future<void> open({
    required String owner,
    required String path,
    bool play = false,
  }) async {
    if (openError case final error?) {
      throw error;
    }
    player.value = VideoPlayerValue(
      duration: const Duration(seconds: 3),
      size: const Size(160, 90),
      isInitialized: true,
      isPlaying: play,
    );
    active.value = owner;
  }

  @override
  Future<void> release(String owner) async {
    await Future<void>.value();
    if (active.value == owner) active.value = null;
  }

  @override
  Future<void> dispose() async {
    await player.dispose();
    active.dispose();
  }
}

class _PreviewPlayer extends VideoPlayerController {
  _PreviewPlayer() : super.file(File('unused'));

  @override
  Future<void> play() async => value = value.copyWith(isPlaying: true);

  @override
  Future<void> pause() async => value = value.copyWith(isPlaying: false);
}
