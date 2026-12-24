// 职责: 验证素材读取的版本与归属校验、迟到结果隔离和双端预览释放。
// 关联文件:
//   lib/shared/services/production/asset_resources.dart
//   lib/shared/providers/asset_resources.dart
//   lib/desktop/features/asset/media_preview.dart
//   lib/mobile/widgets/production_media_preview.dart
//   lib/shared/widgets/production/asset_thumbnail.dart

import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/desktop/features/production/platform.dart';
import 'package:reveric/mobile/features/production/platform.dart';
import 'package:reveric/mobile/features/production/asset_library_page.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart'
    show
        CanvasNode,
        canvasNodeRefTypeAsset,
        canvasNodeTypeMedia,
        notDeletedSentinel;
import 'package:reveric/shared/widgets/production/board_source.dart';
import 'package:reveric/shared/widgets/production/node_card.dart';
import 'package:reveric/shared/widgets/production/inline_media.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/asset_resources.dart';
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/services/production/asset_queries.dart';
import 'package:reveric/shared/services/production/asset_resources.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/playback_service.dart';
import 'package:reveric/shared/widgets/production/asset_thumbnail.dart';
import 'package:reveric/shared/widgets/production/platform_adapter.dart';
import 'package:video_player/video_player.dart';

import '../../desktop/director/harness.dart';

const _asset = (source: localSource, assetId: 'sound');
const _work = (source: localSource, workId: 'work');
const _path = 'file_workspaces/work/audio/sound.wav';

Future<void> _insertAudio(AppDatabase db) => db.assetDao.insertAsset(
  AssetsCompanion.insert(
    id: _asset.assetId,
    novelId: Value(_work.workId),
    name: const Value('Sound'),
    type: 'audio',
    path: const Value(_path),
    purpose: 'upload',
    content: const Value(AudioAssetContent(mimeType: 'audio/wav')),
    sha256: const Value('first'),
  ),
);

Future<void> _replaceAudio(AppDatabase db) async {
  await (db.update(db.assets)..where((a) => a.id.equals(_asset.assetId))).write(
    const AssetsCompanion(sha256: Value('second')),
  );
}

void main() {
  setUpAll(initializeDirectorTest);
  setUp(() => rootBundle.clear());

  test(
    'only current, live assets in the requested source and work can be opened',
    () async {
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      final root = await Directory.systemTemp.createTemp('asset-read-');
      addTearDown(() => root.delete(recursive: true));
      final file = File(p.join(root.path, _path));
      await file.parent.create(recursive: true);
      await file.writeAsBytes([1, 2]);
      await _insertAudio(db);
      final resources = LocalAssetResources(
        MediaLibraryService(db, MediaService(FfmpegRunner()), root),
      );
      final queries = LocalAssetQueries(db);
      final first = (await queries.watchAsset(_asset).first)!.resource;
      final read = resources.open(first, work: _work);
      expect((await read.file).path, file.path);
      await read.release();
      expect(read.retain, throwsStateError);
      const remote = (sourceId: 'elsewhere');
      expect(
        () => resources.open((
          asset: (source: remote, assetId: _asset.assetId),
          version: first.version,
        )),
        throwsStateError,
      );
      final foreign = resources.open(first, work: localWorkRef('other'));
      await expectLater(foreign.file, throwsA(isA<MediaException>()));
      await foreign.release();

      await _replaceAudio(db);
      final next = (await queries.watchAsset(_asset).first)!.resource;
      expect(next, isNot(first));
      expect(AssetFileImage(file, first), isNot(AssetFileImage(file, next)));
      final stale = resources.open(first);
      await expectLater(stale.file, throwsA(isA<MediaException>()));
      await stale.release();
      await db.assetDao.softDeleteAsset(_asset.assetId);
      final removed = resources.open(next);
      await expectLater(removed.file, throwsA(isA<MediaException>()));
      await removed.release();
    },
  );

  test(
    'thumbnail requests share one handle until the last listener leaves and ignore late data',
    () async {
      final resources = _TrackedResources();
      final pending = Completer<File>();
      resources.pending = pending;
      final container = ProviderContainer.test(
        overrides: [
          assetResourcesProvider(localSource).overrideWithValue(resources),
        ],
      );
      const old = (asset: _asset, version: 'before');
      const current = (asset: _asset, version: 'now');
      final first = container.listen(assetThumbnailProvider(old), (_, _) {});
      final second = container.listen(assetThumbnailProvider(old), (_, _) {});
      expect(resources.opened, [old]);
      first.close();
      await container.pump();
      expect(resources.released, isEmpty);
      resources.pending = null;
      final next = container.listen(assetThumbnailProvider(current), (_, _) {});
      second.close();
      await container.pump();
      expect(resources.released, [old]);
      pending.complete(File('stale'));
      await container.pump();
      expect(next.read().requireValue.path, 'now');
      next.close();
      await container.pump();
      expect(resources.released, [old, current]);
    },
  );

  testWidgets(
    'remote library filters by media type and only opens audio on tap',
    (tester) async {
      const source = (sourceId: 'computer');
      const work = (source: source, workId: 'work');
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      await _insertAudio(db);
      final queries = LocalAssetQueries(db, source: source);
      final sound = libraryAssetFromRow(
        (await db.assetDao.getAsset('sound'))!,
        source,
      );
      final playback = _Playback();
      addTearDown(playback.dispose);
      final resources = _TrackedResources();
      const url = 'http://127.0.0.1:9123/sound';
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackServiceProvider.overrideWithValue(playback),
            assetQueriesProvider(source).overrideWithValue(queries),
            assetResourcesProvider(source).overrideWithValue(resources),
            remotePlaybackUriProvider((
              resource: sound.resource,
              work: work,
            )).overrideWith((_) async => Uri.parse(url)),
          ],
          child: directorTestApp(
            const MobileAssetLibraryPage(work: work),
            platform: TargetPlatform.android,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Sound'), findsOneWidget);
      expect(resources.opened, isEmpty);
      expect(playback.paths, isEmpty);
      await tester.tap(find.text('Videos'));
      await tester.pumpAndSettle();
      expect(find.text('No matching media'), findsOneWidget);
      await tester.tap(find.text('Audio'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sound'));
      await tester.pumpAndSettle();
      expect(playback.paths, [url]);
      expect(resources.opened, isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(playback.active.value, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'canvas plays an audio resource inline and releases it when deselected',
    (tester) async {
      const source = (sourceId: 'computer');
      const work = (source: source, workId: 'work');
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      await _insertAudio(db);
      final sound = libraryAssetFromRow(
        (await db.assetDao.getAsset('sound'))!,
        source,
      );
      final playback = _Playback();
      addTearDown(playback.dispose);
      final selected = ValueNotifier((
        active: true,
        catalog: {sound.id: sound},
      ));
      addTearDown(selected.dispose);
      var opened = false;
      const url = 'http://127.0.0.1:9123/sound';
      final now = DateTime(2026);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackServiceProvider.overrideWithValue(playback),
            remotePlaybackUriProvider((
              resource: sound.resource,
              work: work,
            )).overrideWith((ref) async {
              opened = true;
              ref.onDispose(() => opened = false);
              return Uri.parse(url);
            }),
          ],
          child: directorTestApp(
            Center(
              child: SizedBox(
                width: 280,
                height: 90,
                child: ValueListenableBuilder(
                  valueListenable: selected,
                  builder: (_, value, _) => ProductionNodeCard(
                    source: SnapshotProductionBoardSource(
                      target: (work: work, canvasId: 'canvas'),
                      lookup: (id) => value.catalog[id],
                    ),
                    selected: value.active,
                    node: CanvasNode(
                      id: 'node',
                      canvasId: 'canvas',
                      type: canvasNodeTypeMedia,
                      refType: canvasNodeRefTypeAsset,
                      refId: sound.id,
                      title: 'Sound',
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
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(opened, isFalse);
      await tester.tap(find.byTooltip('Play'));
      await tester.pumpAndSettle();
      expect(playback.paths, [url]);
      expect(find.byType(ProductionInlineControls), findsOneWidget);
      expect(opened, isTrue);
      // 素材目录更新后，正在播放的音频版本没变，应继续持有原播放地址。
      selected.value = (active: true, catalog: {...selected.value.catalog});
      await tester.pumpAndSettle();
      expect(opened, isTrue);
      expect(playback.paths, [url]);
      expect(find.byType(ProductionInlineControls), findsOneWidget);
      selected.value = (active: false, catalog: selected.value.catalog);
      await tester.pumpAndSettle();
      expect(playback.active.value, isNull);
      expect(opened, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  for (final platform in const <ProductionPlatformAdapter>[
    desktopProductionPlatform,
    MobileProductionPlatformAdapter(),
  ]) {
    testWidgets(
      '${platform.runtimeType} follows the scoped asset version and waits for playback shutdown before releasing',
      (tester) async {
        if (platform.touch) {
          const channel = MethodChannel('reveric/system_ui');
          final messenger = tester.binding.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(channel, (_) async => null);
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        }
        final db = AppDatabase.forTest(NativeDatabase.memory());
        addTearDown(db.close);
        await _insertAudio(db);
        final resources = _TrackedResources();
        final playback = _Playback();
        addTearDown(playback.dispose);
        late BuildContext origin;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [playbackServiceProvider.overrideWithValue(playback)],
            child: directorTestApp(
              ProviderScope(
                overrides: [
                  assetQueriesProvider(
                    localSource,
                  ).overrideWithValue(LocalAssetQueries(db)),
                  assetResourcesProvider(
                    localSource,
                  ).overrideWithValue(resources),
                ],
                child: Builder(
                  builder: (context) {
                    origin = context;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final closed = platform.previewAsset(
          origin,
          asset: _asset,
          work: _work,
        );
        await tester.pumpAndSettle();
        final first = resources.opened.single;
        expect(playback.paths, [first.version]);
        expect(resources.released, isEmpty);

        await db.assetDao.setFavorite(_asset.assetId, true);
        await tester.pumpAndSettle();
        expect(resources.opened, [first]);
        await _replaceAudio(db);
        await tester.pumpAndSettle();
        final next = resources.opened.last;
        expect(next, isNot(first));
        expect(playback.paths, [first.version, next.version]);
        expect(resources.released, [first]);

        final gate = playback.shutdown = Completer<void>();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await closed;
        expect(resources.released, [first]);
        gate.complete();
        await tester.pumpAndSettle();
        expect(resources.released, [first, next]);
        expect(playback.active.value, isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }
}

class _TrackedResources implements AssetResources {
  final opened = <AssetResourceRef>[];
  final released = <AssetResourceRef>[];
  Completer<File>? pending;

  @override
  AssetReadHandle open(
    AssetResourceRef resource, {
    WorkRef? work,
    bool thumbnail = false,
  }) {
    opened.add(resource);
    return AssetReadHandle(
      pending?.future ?? Future.value(File(resource.version)),
      release: () async => released.add(resource),
    );
  }
}

class _Playback extends PlaybackService {
  final paths = <String>[];
  Completer<void>? shutdown;

  @override
  final player = VideoPlayerController.file(File('unused'));

  @override
  Future<void> open({
    required String owner,
    required String path,
    bool play = false,
  }) async {
    paths.add(path);
    await Future<void>.value();
    player.value = const VideoPlayerValue(
      duration: Duration(seconds: 3),
      isInitialized: true,
    );
    active.value = owner;
  }

  @override
  Future<void> release(String owner) async {
    await shutdown?.future;
    if (active.value == owner) {
      active.value = null;
    }
  }

  @override
  Future<void> dispose() async {
    await player.dispose();
    active.dispose();
  }
}
