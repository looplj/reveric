// 职责: 验证剪辑区域在桌面各平台的布局、主轨磁吸拖动、自由轨拖动、撤销与保存保护。
// 关联文件:
//   lib/shared/widgets/editing/region.dart
//   lib/shared/providers/editing.dart
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/desktop/features/editing/platform.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/widgets/editing/assets.dart';
import 'package:reveric/shared/widgets/production/support.dart'
    show ProductionFrameChatScope;
import 'package:reveric/shared/widgets/editing/controller.dart';
import 'package:reveric/shared/widgets/editing/preview.dart';
import 'package:reveric/shared/widgets/editing/region.dart';
import 'package:reveric/shared/services/editing/session.dart';
import 'package:reveric/shared/components/reveric_button.dart';
import 'package:reveric/shared/components/reveric_more_menu_button.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import '../../../helpers/test_asset_loader.dart';
import 'package:reveric/shared/models/production/library_asset.dart';
import 'package:reveric/shared/providers/asset_resources.dart';
import 'package:reveric/shared/services/production/asset_resources.dart';
import 'package:reveric/shared/providers/editing.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/providers/production_view.dart';
import 'package:reveric/shared/services/editing/service.dart';
import 'package:reveric/shared/models/editing/document.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/production/builtin_voices.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/services/editing/render_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/playback_service.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/app_background.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:video_player/video_player.dart';
import '../../../shared/production/editing/commands_cases.dart' show fixture;

class UiProjects extends EditingService {
  UiProjects(super.database, super.library) : super(novelId: 'work');
  @override
  Future<void> verify(EditingDocument doc, MediaCancellation token) async {}
}

class _PreviewOutput extends EncodedMedia {
  _PreviewOutput()
    : super(
        File('preview.mp4'),
        const MediaInfo(
          duration: Duration(seconds: 1),
          hasAudio: false,
          hasVideo: true,
        ),
        Directory.systemTemp,
      );

  int releases = 0;
  @override
  Future<void> dispose() async {
    releases++;
  }
}

class _FakeAssetResources implements AssetResources {
  final opens = <AssetResourceRef>[];

  @override
  AssetReadHandle open(
    AssetResourceRef resource, {
    WorkRef? work,
    bool thumbnail = false,
  }) {
    opens.add(resource);
    return AssetReadHandle(
      Future.value(File(resource.asset.assetId)),
      release: () async {},
    );
  }
}

final _transparentPng = Uint8List.fromList(const [
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

class _PreviewRenderer extends Fake implements EditingRenderer {
  final outputs = <_PreviewOutput>[];
  final stillRequests = <(String path, int timestampUs)>[];

  @override
  Future<Uint8List> sourceFrame(
    File input,
    MediaCancellation cancellation, {
    required int timestampUs,
  }) async {
    stillRequests.add((input.path, timestampUs));
    return _transparentPng;
  }

  @override
  Future<EncodedMedia> render(
    EditingDocument document, {
    required MediaCancellation cancellation,
    required EditingProgress progress,
    String resolution = '720p',
    String subtitles = EditingSubtitles.burn,
    EditingWatermarkCorner? watermark,
    bool preview = false,
  }) async {
    final output = _PreviewOutput();
    outputs.add(output);
    return output;
  }
}

class _PreviewPlayback extends PlaybackService {
  int opens = 0;
  final _video = _PreviewVideo();

  @override
  Future<VideoFrameCapture> captureFrame(String owner) async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(16, 9);
    picture.dispose();
    return (
      image: image,
      timestamp: const Duration(seconds: 4),
      frameNumber: 97,
    );
  }

  @override
  VideoPlayerController get player =>
      active.value == null ? super.player : _video;

  @override
  Future<void> open({
    required String owner,
    required String path,
    bool play = false,
  }) async {
    opens++;
    active.value = owner;
  }

  @override
  Future<void> release(String owner) async {
    if (active.value == owner) {
      active.value = null;
    }
  }

  @override
  Future<void> dispose() async {
    await super.dispose();
    await _video.dispose();
  }
}

class _PreviewVideo extends VideoPlayerController {
  _PreviewVideo() : super.file(File('preview.mp4'));

  @override
  Future<void> seekTo(Duration position) async {}

  @override
  Future<void> play() async {
    value = value.copyWith(isPlaying: true);
  }

  @override
  Future<void> pause() async {
    value = value.copyWith(isPlaying: false);
  }
}

void main() {
  setUp(() => rootBundle.clear());
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    for (final name in ['Roboto', 'Georgia', 'Menlo', 'Ahem']) {
      await (FontLoader(name)
            ..addFont(rootBundle.load('assets/fonts/LXGWWenKai-Regular.ttf')))
          .load();
    }
  });

  testWidgets(
    'chat uses the displayed frame at a cut and playback reopens after losing its player',
    (tester) async {
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final runner = FfmpegRunner();
      final projects = UiProjects(
        db,
        MediaLibraryService(app, MediaService(runner), Directory.systemTemp),
      );
      final session = EditingSession(projects, 'editing')..document = fixture();
      final controller = EditingController(session);
      final playback = _PreviewPlayback();
      final renderer = _PreviewRenderer();
      String? caption;
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [playbackServiceProvider.overrideWithValue(playback)],
            child: EasyLocalization(
              supportedLocales: const [Locale('en')],
              path: 'assets/translations',
              assetLoader: const TestMergingAssetLoader(),
              startLocale: const Locale('en'),
              saveLocale: false,
              child: Builder(
                builder: (context) => MaterialApp(
                  localizationsDelegates: context.revericLocalizationDelegates,
                  supportedLocales: context.supportedLocales,
                  locale: context.locale,
                  home: RevericTheme(
                    data: RevericThemeData.reveric,
                    child: Scaffold(
                      body: ProductionFrameChatScope(
                        episodeId: 'episode',
                        onAdd: (reference, text, file) async {
                          expect(reference.itemId, session.editingId);
                          caption = text;
                        },
                        child: EditingPreview(
                          controller: controller,
                          renderer: renderer,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final play = find.byTooltip('Play');
        await tester.tap(play);
        await tester.pumpAndSettle();
        expect(playback.opens, 1);
        expect(controller.playhead.value, 0);
        final add = tester.widget<RevericButton>(
          find.widgetWithText(RevericButton, 'Add to chat'),
        );
        await tester.runAsync(() async {
          await (add.onPressed! as Future<void> Function())();
        });
        await tester.pumpAndSettle();
        expect(playback.player.value.isPlaying, isFalse);
        expect(caption, '00:04.00');
        expect(controller.playhead.value, 96);

        playback.active.value = null;
        await tester.tap(play);
        await tester.pumpAndSettle();
        expect(playback.opens, 2);
        expect(renderer.outputs.map((output) => output.releases), [1, 0]);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(playback.active.value, isNull);
        expect(renderer.outputs.map((output) => output.releases), [1, 1]);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          controller.dispose();
          session.dispose();
          await playback.dispose();
          await db.close();
          await app.close();
        });
      }
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  testWidgets(
    're-enabling still preview after playback does not request the pre-playback frame',
    (tester) async {
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final runner = FfmpegRunner();
      final projects = UiProjects(
        db,
        MediaLibraryService(app, MediaService(runner), Directory.systemTemp),
      );
      final session = EditingSession(projects, 'editing')..document = fixture();
      final controller = EditingController(session);
      final resource = (
        asset: (source: localSource, assetId: 'media/video.mp4'),
        version: 'v1',
      );
      controller.sources = {
        'media/video.mp4': LibraryAsset(
          resource: resource,
          novelId: 'work',
          name: 'video.mp4',
          fileName: 'video.mp4',
          type: 'video',
          purpose: 'general',
          content: null,
          favorite: false,
          inLibrary: true,
          createdAt: DateTime(2026),
        ),
      };
      final playback = _PreviewPlayback();
      final renderer = _PreviewRenderer();
      final resources = _FakeAssetResources();
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackServiceProvider.overrideWithValue(playback),
              assetResourcesProvider(localSource).overrideWithValue(resources),
            ],
            child: EasyLocalization(
              supportedLocales: const [Locale('en')],
              path: 'assets/translations',
              assetLoader: const TestMergingAssetLoader(),
              startLocale: const Locale('en'),
              saveLocale: false,
              child: Builder(
                builder: (context) => MaterialApp(
                  localizationsDelegates: context.revericLocalizationDelegates,
                  supportedLocales: context.supportedLocales,
                  locale: context.locale,
                  home: RevericTheme(
                    data: RevericThemeData.reveric,
                    child: Scaffold(
                      body: EditingPreview(
                        controller: controller,
                        renderer: renderer,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump();
        expect(resources.opens, [resource]);
        expect(renderer.stillRequests, [('media/video.mp4', 0)]);

        // Enter playback (enabled -> false) and advance playhead to clip m2 (frame 96, sourceInUs: 1000000).
        await tester.tap(find.byTooltip('Play'));
        await tester.pumpAndSettle();
        controller.playhead.value = 96;

        // Lose active player (enabled -> true): immediately on this frame, stale pre-playback request must NOT re-open or re-request frame 0.
        resources.opens.clear();
        renderer.stillRequests.clear();
        playback.active.value = null;
        await tester.pump();
        expect(resources.opens, isEmpty);
        expect(renderer.stillRequests, isEmpty);

        // After debounce, still frame is requested for the new playhead (m2 at 1000000us).
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump();
        expect(renderer.stillRequests, [('media/video.mp4', 1000000)]);
        expect(resources.opens, [resource]);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          controller.dispose();
          session.dispose();
          await playback.dispose();
          await db.close();
          await app.close();
        });
      }
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    testWidgets(
      '$platform editing layout, magnetic reorder, free drag, undo and narrow viewport',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1200, 800);
        addTearDown(() {
          debugDefaultTargetPlatformOverride = null;
          tester.view.reset();
        });
        final db = NovelContentDatabase.forTest(NativeDatabase.memory());
        final app = AppDatabase.forTest(NativeDatabase.memory());
        await app.novelDao.create(
          id: 'work',
          title: 'Screenplay',
          description: '',
          contentKind: 'screenplay',
          contentDatabasePath: 'test',
        );
        final projects = UiProjects(
          db,
          MediaLibraryService(
            app,
            MediaService(FfmpegRunner()),
            Directory.systemTemp,
          ),
        );
        final renderer = EditingRenderService(projects, FfmpegRunner());
        await db.customStatement(
          "INSERT INTO screenplay_episodes(id,screenplay_id,season_id,episode_number,title,created_at,updated_at) VALUES('episode','script','season',1,'First Dawn',100,200)",
        );
        final initialDoc = fixture();
        await db.editingDao.create(
          'editing',
          'Independent',
          initialDoc.copyWith(
            clips: [
              ...initialDoc.clips,
              const EditingClip(
                id: 'short_v',
                trackId: 'V2',
                startFrame: 0,
                durationFrames: 8,
                content: EditingVideoContent(
                  source: EditingSource(
                    assetId: 'media/video.mp4',
                    mediaType: 'video',
                    durationUs: 10000000,
                    hasAudio: true,
                  ),
                  opacity: 0.5,
                ),
              ),
              const EditingClip(
                id: 'still_img',
                trackId: 'V2',
                startFrame: 24,
                durationFrames: 30,
                content: EditingVideoContent(
                  source: EditingSource(
                    assetId: 'media/still.png',
                    mediaType: 'image',
                    durationUs: 0,
                  ),
                ),
              ),
              const EditingClip(
                id: 'short_title',
                trackId: 'T1',
                startFrame: 0,
                durationFrames: 8,
                content: EditingTextContent(text: '标题', style: 'title'),
              ),
            ],
          ),
        );
        Future<void> Function()? flush;
        final boundary = GlobalKey();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(app),
              appBackgroundActiveProvider.overrideWithValue(false),
              novelContentDatabaseProvider('test').overrideWithValue(db),
              localEditingServiceProvider(
                localWorkRef('work'),
              ).overrideWithValue(AsyncData(projects)),
              editingRendererProvider((
                work: localWorkRef('work'),
                editingId: 'editing',
              )).overrideWithValue(AsyncData(renderer)),
            ],
            child: EasyLocalization(
              supportedLocales: const [Locale('en')],
              path: 'assets/translations',
              assetLoader: const TestMergingAssetLoader(),
              startLocale: const Locale('en'),
              fallbackLocale: const Locale('en'),
              child: Builder(
                builder: (context) => MaterialApp(
                  localizationsDelegates: context.revericLocalizationDelegates,
                  supportedLocales: context.supportedLocales,
                  locale: context.locale,
                  theme: RevericThemeData.reveric.toThemeData(
                    fontFamily: 'Roboto',
                  ),
                  home: RevericTheme(
                    data: RevericThemeData.reveric,
                    child: Scaffold(
                      backgroundColor: RevericThemeData.reveric.colors.canvas,
                      body: RepaintBoundary(
                        key: boundary,
                        child: ProductionFrameChatScope(
                          episodeId: 'episode',
                          onAdd: (_, _, _) async {},
                          child: EditingRegion(
                            platform: const DesktopEditingPlatform(),
                            work: localWorkRef('work'),
                            episodeId: 'episode',
                            editingId: 'editing',
                            onClose: () {},
                            registerFlush: (f) => flush = f,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final back = find.byTooltip('Back to canvas');
        expect(back, findsOneWidget);
        void checkFrameAction(Finder action) {
          final preview = find.byType(EditingPreview);
          final clock = find.descendant(
            of: preview,
            matching: find.textContaining(' / ', findRichText: true),
          );
          final play = tester.getCenter(find.byTooltip('Play'));
          expect(play.dx, closeTo(tester.getCenter(preview).dx, 1));
          expect(tester.getTopLeft(action).dx, greaterThan(play.dx));
          expect(
            tester.getTopRight(action).dx,
            lessThan(tester.getTopLeft(clock).dx),
          );
        }

        checkFrameAction(find.widgetWithText(RevericButton, 'Add to chat'));
        final titleTop = tester.getTopLeft(back).dy;
        // 剪辑名不在页内顶栏重复，交给工作区面包屑显示。
        expect(
          ProviderScope.containerOf(
            tester.element(find.byType(EditingRegion)),
          ).read(productionSubpageProvider(localWorkRef('work'))),
          (label: 'Editing · Independent', stagingId: null),
        );
        // 资产在页面打开后登记或软删除，时间线名称应随共享资产流刷新。
        final sourceId = fixture().mainClips.first.media!.source.assetId;
        await app.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: sourceId,
            type: 'video',
            purpose: 'general',
            path: const Value('file_workspaces/work/current.mp4'),
            content: const Value(VideoAssetContent(mimeType: 'video/mp4')),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('current.mp4'), findsWidgets);
        await app.assetDao.softDeleteAsset(sourceId);
        await tester.pumpAndSettle();
        expect(find.text('current.mp4'), findsNothing);
        // 内容库路径是 test，主库没有可反查的作品记录；筛选必须使用显式作品 ID。
        for (final owner in <String?>['work', 'other', null]) {
          final name = 'library-${owner ?? 'shared'}';
          await app.assetDao.insertAsset(
            AssetsCompanion.insert(
              id: name,
              type: 'video',
              purpose: 'editing_upload',
              novelId: Value(owner),
              name: Value(name),
              path: Value(
                'file_workspaces/${owner ?? 'shared'}/videos/$name.mp4',
              ),
              inLibrary: const Value(true),
              content: const Value(VideoAssetContent(mimeType: 'video/mp4')),
            ),
          );
        }
        await tester.tap(find.text('Media'));
        await tester.pumpAndSettle();
        expect(find.text('library-work'), findsOneWidget);
        expect(find.text('library-shared'), findsOneWidget);
        expect(find.text('library-other'), findsNothing);

        final voice = productionBuiltinVoices.first;
        for (final (id, name) in [
          (voice.assetId, voice.defaultName),
          ('legacy_shared_voice', 'Legacy shared voice'),
        ]) {
          await app.assetDao.insertAsset(
            AssetsCompanion.insert(
              id: id,
              type: 'audio',
              purpose: 'production.upload',
              source: const Value('bundled'),
              name: Value(name),
              path: Value('file_workspaces/shared/audio/$id.wav'),
              inLibrary: const Value(true),
              content: const Value(AudioAssetContent(mimeType: 'audio/wav')),
            ),
          );
        }
        final bin = find.byType(EditingAssets);
        await tester.tap(
          find.descendant(of: bin, matching: find.text('Audio')),
        );
        await tester.pumpAndSettle();
        expect(find.text(voice.defaultName), findsOneWidget);
        final legacyRow = find.ancestor(
          of: find.text('Legacy shared voice'),
          matching: find.byType(Draggable<EditingMedia>),
        );
        final more = find.descendant(
          of: bin,
          matching: find.byType(RevericMoreMenuButton),
        );
        expect(more, findsOneWidget);
        expect(find.descendant(of: legacyRow, matching: more), findsOneWidget);

        await tester.tap(find.text('Properties'));
        await tester.pumpAndSettle();
        Future<EditingDocument> saved() async {
          await flush!();
          return (await projects.load('editing')).$1;
        }

        // 锁定后静音/隐藏不可操作，解锁后同一按钮恢复可用。
        for (final (id, label, index, row) in [
          ('T1', 'Hide', 0, 0),
          ('V2', 'Hide', 1, 1),
          ('V1', 'Hide', 2, 2),
          ('A1', 'Mute', 0, 3),
          ('A2', 'Mute', 1, 4),
          ('A3', 'Mute', 2, 5),
        ]) {
          await tester.tap(find.byTooltip('Lock').at(row));
          await tester.pumpAndSettle();
          final locked = (await db.editingDao.get('editing'))!;
          expect(locked.document.track(id).locked, isTrue);
          final toggle = find.byTooltip(label).at(index);
          final button = find.descendant(
            of: toggle,
            matching: find.byType(InkWell),
          );
          expect(tester.widget<InkWell>(button).onTap, isNull);
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(find.byType(SnackBar), findsNothing);
          final unchanged = (await db.editingDao.get('editing'))!;
          expect(unchanged.revision, locked.revision);
          expect(unchanged.document.toJson(), locked.document.toJson());
          await tester.tap(find.byTooltip('Unlock'));
          await tester.pumpAndSettle();
          expect(tester.widget<InkWell>(button).onTap, isNotNull);
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          final changed = (await saved()).track(id);
          expect(label == 'Mute' ? changed.muted : changed.hidden, isTrue);
          await tester.tap(find.byTooltip(label == 'Mute' ? 'Unmute' : 'Show'));
          await tester.pumpAndSettle();
          final restored = (await saved()).track(id);
          expect(label == 'Mute' ? restored.muted : restored.hidden, isFalse);
        }

        // 主轨：把第一段拖到最后，后面的片段前移补齐。
        await tester.drag(
          find.byKey(const ValueKey('m1')),
          const Offset(900, 0),
        );
        await tester.pumpAndSettle();
        expect((await saved()).mainClips.map((c) => c.id), ['m2', 'm3', 'm1']);
        expect((await saved()).mainClips.last.startFrame, 240);
        await tester.tap(find.byTooltip('Undo'));
        await tester.pumpAndSettle();
        expect((await saved()).mainClips.map((c) => c.id), ['m1', 'm2', 'm3']);
        // 自由轨：字幕片段平移，主轨不受影响。
        await tester.drag(
          find.byKey(const ValueKey('sub')),
          const Offset(60, 0),
        );
        await tester.pumpAndSettle();
        final moved = (await saved()).clips.singleWhere((c) => c.id == 'sub');
        expect(moved.startFrame, greaterThan(48));
        expect(moved.trackId, 'T1');
        expect((await saved()).mainClips.first.startFrame, 0);
        await tester.tap(find.byTooltip('Undo'));
        await tester.pumpAndSettle();
        expect(
          (await saved()).clips.singleWhere((c) => c.id == 'sub').startFrame,
          48,
        );
        // 选中字幕，属性里能看到它的文字。
        await tester.tap(find.byKey(const ValueKey('sub')));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(TextField, '开船了'), findsOneWidget);
        if (platform == TargetPlatform.macOS) {
          await tester.runAsync(() async {
            final image =
                await (boundary.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary)
                    .toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await File(
              '/tmp/reveric-editing-workspace.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
        tester.view.physicalSize = const Size(700, 600);
        await app.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: 'media/still.png',
            type: 'image',
            purpose: 'general',
            path: const Value('file_workspaces/work/still.png'),
            content: const Value(ImageAssetContent(mimeType: 'image/png')),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(tester.getTopLeft(back).dy, titleTop);
        checkFrameAction(find.byTooltip('Add to chat'));
        await tester.tap(find.text('Export'));
        await tester.pumpAndSettle();
        expect(
          find.widgetWithText(TextField, 'Episode 1 First Dawn'),
          findsOneWidget,
        );
        await tester.tap(find.byTooltip('Close').last);
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await renderer.dispose();
        await db.close();
        await app.close();
        debugDefaultTargetPlatformOverride = null;
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
}
