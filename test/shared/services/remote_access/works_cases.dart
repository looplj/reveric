// 职责: 通过回环 WebSocket 验证远程书架、创建、阅读投影和图片租约。
// 关联文件:
//   lib/shared/services/remote_access/works.dart
//   lib/shared/services/remote_access/library.dart
//   lib/shared/services/remote_access/work_images.dart
//   lib/shared/providers/remote_access_providers.dart

import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/entity_graph/providers.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/production/library_asset.dart';
import 'package:reveric/shared/providers/map_studio_providers.dart';
import 'package:reveric/shared/services/map_image_store.dart';
import 'package:reveric/shared/models/screenplay_element.dart';
import 'package:reveric/shared/providers/asset_resources.dart';
import 'package:reveric/shared/providers/async_read.dart';
import 'package:reveric/shared/providers/maps_providers.dart';
import 'package:reveric/shared/providers/novel_collection_providers.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/production_canvas.dart';
import 'package:reveric/shared/providers/remote_production.dart';
import 'package:reveric/shared/providers/remote_reading.dart';
import 'package:reveric/shared/providers/storyboard.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/remote_access/production.dart';
import 'package:reveric/shared/services/remote_access/subscriptions.dart';
import 'package:reveric/shared/providers/relation_providers.dart';
import 'package:reveric/shared/services/entity_relations_service.dart';
import 'package:reveric/shared/providers/remote_access_providers.dart';
import 'package:reveric/shared/providers/screenplay_providers.dart';
import 'package:reveric/shared/providers/work_resume.dart';
import 'package:reveric/shared/providers/workspace_capabilities.dart';
import 'package:reveric/shared/services/initialization/collection_seeds.dart';
import 'package:reveric/shared/services/novel_write.dart';
import 'package:reveric/shared/services/remote_access/client.dart';
import 'package:reveric/shared/services/remote_access/host.dart';
import 'package:reveric/shared/services/remote_access/pairing.dart';
import 'package:reveric/shared/services/remote_access/playback.dart';
import 'package:reveric/shared/services/remote_access/rpc.dart';
import 'package:reveric/shared/services/remote_access/works.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/utils/storage_paths.dart';

const _source = (sourceId: 'pc');

class _Connected extends RemoteAccess {
  _Connected(this.client);
  final RemoteConnection client;
  @override
  RemoteState build() =>
      RemoteState(clients: {'pc': client}, online: const {'pc'});
}

// 仅测试回环连接使用真实 HTTP，保留 Flutter 的路径插件测试通道。
class _Loopback extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer phone;
  late ProviderContainer desktop;
  late RemoteRouter router;
  late AppDatabase db;
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('reveric_works_');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => root.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await NovelContentDatabase.closeAllCached();
      await root.delete(recursive: true);
    });
    await RevericPaths.initialize();
    db = AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(db.close);
    desktop = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(desktop.dispose);
    router = RemoteRouter();
    registerWorkRoutes(router, desktop);
    registerProductionRoutes(router, desktop);
    final host = RemoteHost(
      router: router,
      settings: () => RemoteSettings('pc', hostEnabled: true).withPeer(
        const PairedDevice('phone', 'Phone', 'token', platform: 'android'),
      ),
      name: () => 'Desktop',
      authorize: (_) async => fail('Already paired'),
      seen: (_, _, _) {},
      changed: () {},
    );
    await host.start(address: InternetAddress.loopbackIPv4);
    addTearDown(host.stop);
    final client = RemoteConnection(
      'phone',
      PairedDevice(
        'pc',
        'Desktop',
        'token',
        platform: 'macos',
        addresses: [Uri.parse('ws://127.0.0.1:${host.port}/remote')],
      ),
      () {},
      name: 'Phone',
    );
    addTearDown(client.close);
    await HttpOverrides.runWithHttpOverrides(client.connect, _Loopback());
    expect(client.online, isTrue);
    phone = ProviderContainer(
      overrides: [
        remoteAccessProvider.overrideWith(() => _Connected(client)),
        appDatabaseProvider.overrideWith(
          (_) => throw StateError('unexpected phone database access'),
        ),
      ],
    );
    addTearDown(phone.dispose);
  });

  test(
    'phone observes the standalone canvas, node connections and live edits',
    () async {
      final id = await phone
          .read(novelCommandsProvider(_source))
          .createCanvas(defaultTitle: 'Board');
      final work = (source: _source, workId: id);
      final service = await desktop.readFuture(
        productionCanvasServiceProvider(localWorkRef(id)).future,
      );
      final canvasId = await phone.readFuture(
        productionEpisodeCanvasProvider((work: work, episodeId: '')).future,
      );
      final target = (work: work, canvasId: canvasId!);
      expect(
        (await phone.readFuture(
          productionCanvasSnapshotProvider(target).future,
        )).nodes,
        isEmpty,
      );
      final note = await service.addText(
        canvasId,
        title: 'Note',
        content: 'First',
      );
      final video = await service.shots.createVideo('');
      final node = await service.shots.ensureClipNode(video.id);
      final prompt = ProductionInput.text(note.id);
      await service.shots.restoreInputs(video.id, [prompt.toJson()]);
      expect(
        await phone.readFuture(productionCanvasEpisodeProvider(target).future),
        isNull,
      );
      final snapshots = StreamIterator(
        watchProvider(phone, productionCanvasSnapshotProvider(target)),
      );
      addTearDown(snapshots.cancel);
      expect(await snapshots.moveNext(), isTrue);
      final first = snapshots.current;
      expect(first.edges.single.sourceNodeId, note.id);
      expect(first.edges.single.targetNodeId, node.id);
      expect(first.clips[video.id]!.inputs.single.sourceNodeId, note.id);
      await service.renameNode(note.id, 'Edited');
      expect(await snapshots.moveNext(), isTrue);
      expect(
        snapshots.current.nodes.singleWhere((n) => n.id == note.id).title,
        'Edited',
      );
      expect(
        await phone.readFuture(
          productionClipTaskFeedbackProvider((
            work: work,
            clipId: video.id,
            adoptedAssetId: null,
          )).future,
        ),
        isNull,
      );
      expect(
        await phone.readFuture(
          productionClipResultsProvider((work: work, clipId: video.id)).future,
        ),
        isEmpty,
      );
    },
  );

  test(
    'episode opens read-only before canvas creation and streams its shots',
    () async {
      const work = (source: _source, workId: 'film');
      const path = 'film.sqlite';
      await db.novelDao.create(
        id: 'film',
        title: 'Film',
        description: '',
        contentKind: contentKindScreenplay,
        contentDatabasePath: path,
      );
      final content = desktop.read(novelContentDatabaseProvider(path));
      final script = ScreenplayService(content, novelId: 'film');
      final season = await script.createInitialStructure();
      final episode = (work: work, episodeId: season.episodeId);
      final screenplayId = (await content.screenplayDao.getRoot())!.id;
      final scene = await script.createScene(
        screenplayId: screenplayId,
        episodeId: season.episodeId,
        title: 'Port',
      );
      final episodes = await phone.readFuture(
        screenplayEpisodesOfScreenplayProvider(work, screenplayId).future,
      );
      final scenes = await phone.readFuture(
        screenplayScenesOfScreenplayProvider(work, screenplayId).future,
      );
      expect(episodes.single.id, season.episodeId);
      expect(scenes[season.episodeId]!.single.id, scene);
      final service = await desktop.readFuture(
        productionCanvasServiceProvider(localWorkRef('film')).future,
      );
      final links = StreamIterator(
        watchProvider(phone, productionEpisodeCanvasProvider(episode)),
      );
      addTearDown(links.cancel);
      expect(await links.moveNext(), isTrue);
      expect(links.current, isNull);
      expect(await content.select(content.canvases).get(), isEmpty);
      final canvas = await service.ensureCanvas(episode.episodeId);
      expect(await links.moveNext(), isTrue);
      expect(links.current, canvas.id);
      final shot = await service.shots.create(scene, values: {'title': 'Dock'});
      expect(
        await phone.readFuture(
          productionCanvasEpisodeProvider((
            work: work,
            canvasId: canvas.id,
          )).future,
        ),
        episode.episodeId,
      );
      expect(
        (await phone.readFuture(
          remoteSceneHeadersProvider(episode).future,
        )).single.title,
        'Port',
      );
      expect(
        (await phone.readFuture(
          remoteStoryboardShotsProvider(episode).future,
        )).single.id,
        shot.id,
      );
    },
  );

  test(
    'paired shelf creates all work types, preserves server collections and hides the content path',
    () async {
      await seedCollections(
        db,
        names: {'all': 'All', 'in_progress': 'Writing', 'finished': 'Finished'},
      );
      final access = phone.read(shelfCapabilitiesProvider(_source));
      expect(access.canOpen && access.canCreate && access.online, isTrue);
      expect(access.canEdit, isFalse);
      expect(
        phone.read(shelfCapabilitiesProvider((sourceId: 'unknown'))).canOpen,
        isFalse,
      );
      final commands = phone.read(novelCommandsProvider(_source));
      final novel = await commands.createNovel(title: 'Book', description: '');
      await expectLater(
        commands.createNovel(title: 'Book', description: ''),
        throwsA(isA<NovelTitleConflictException>()),
      );
      await commands.createNovel(
        title: 'Drama',
        description: '',
        contentKind: contentKindScreenplay,
      );
      await commands.createCanvas(defaultTitle: 'Board');
      final shelf = await phone.readFuture(novelsProvider(_source).future);
      expect(
        shelf.map((row) => row.contentKind),
        unorderedEquals(contentKinds),
      );
      expect(shelf.every((row) => row.contentDatabasePath == null), isTrue);
      final definitions = await phone.readFuture(
        novelCollectionsProvider(_source).future,
      );
      expect(
        definitions.every(
          (c) => c.source == _source && c.unavailableReason == null,
        ),
        isTrue,
      );
      expect(
        (await phone.readFuture(
          collectionCountsProvider(_source, contentKindNovel).future,
        ))['collection:all'],
        1,
      );
      final members = await phone.readFuture(
        collectionWorksProvider(
          _source,
          'collection:all',
          contentKindNovel,
        ).future,
      );
      expect(members.single.id, novel);
      final work = (source: _source, workId: novel);
      expect(
        (await phone.read(novelQueriesProvider(_source)).getWork(work))!.title,
        'Book',
      );
      expect(() => commands.deleteNovel(work), throwsStateError);
      expect((await db.novelDao.get(novel))!.contentDatabasePath, isNotEmpty);
    },
  );

  test(
    'real content providers stream chapters, character photos, episodes and scene text',
    () async {
      const work = (source: _source, workId: 'story');
      const path = 'story.sqlite';
      await db.novelDao.create(
        id: 'story',
        title: 'Story',
        description: '',
        contentDatabasePath: path,
        tags: ['tag'],
      );
      final content = desktop.read(novelContentDatabaseProvider(path));
      await content.chapterDao.insert(
        ChaptersCompanion.insert(
          id: 'c',
          type: nodeTypeChapter,
          siblingOrder: 1,
          content: const Value('Body'),
          wordCount: const Value(1),
        ),
      );
      await content
          .into(content.characterProfiles)
          .insert(
            CharacterProfilesCompanion.insert(
              id: 'cast',
              name: 'A',
              aliases: const Value(['B']),
              photos: const Value([SubjectPhoto(assetId: 'photo')]),
              behaviorTags: const Value([
                CharacterBehaviorTag(tag: 'Curious', context: 'On deck'),
              ]),
            ),
          );
      await content
          .into(content.locations)
          .insert(LocationsCompanion.insert(id: 'port', name: 'Port'));
      final service = ScreenplayService(content, novelId: 'story');
      final season = await service.createInitialStructure();
      final script = (await content.screenplayDao.getRoot())!;
      final scene = await service.createScene(
        screenplayId: script.id,
        episodeId: season.episodeId,
        title: 'Dock',
        locationId: 'port',
        events: const [
          {
            'title': 'Departure',
            'summary': 'A sets sail',
            'state_change': 'At sea',
          },
        ],
      );
      await service.writeElements(
        sceneId: scene,
        elements: [
          const ScreenplayElement(
            type: ScreenplayElementType.action,
            text: 'Sail',
          ),
        ],
      );
      expect((await phone.readFuture(novelProvider(work).future))!.tags, [
        'tag',
      ]);
      expect(
        (await phone.readFuture(
          chapterTreeProvider(work).future,
        )).single.content,
        isEmpty,
      );
      final body = chapterContentByIdProvider((work: work, chapterId: 'c'));
      expect((await phone.readFuture(body.future))!.content, 'Body');
      final character = (await phone.readFuture(
        characterProfilesProvider(work).future,
      )).single;
      expect(character.photos!.single.assetId, 'photo');
      expect(character.behaviorTags.single.tag, 'Curious');
      expect(character.aliases, ['B']);
      expect(
        (await phone.readFuture(locationsProvider(work).future)).single.name,
        'Port',
      );
      final root = await phone.readFuture(screenplayRootProvider(work).future);
      expect(root!.id, script.id);
      final seasons = await phone.readFuture(
        screenplaySeasonsProvider(work, script.id).future,
      );
      final episodes = await phone.readFuture(
        screenplayEpisodesProvider(work, seasons.single.id).future,
      );
      expect(episodes.single.id, season.episodeId);
      final overview = await phone.readFuture(
        screenplayOverviewProvider(
          work,
          script.id,
          seasonId: season.seasonId,
        ).future,
      );
      expect(overview.sceneCount, 1);
      final preview = (await phone.readFuture(
        screenplayEpisodeScriptPreviewProvider(work, season.episodeId).future,
      )).single;
      expect(preview.scene.locationId, 'port');
      expect(preview.elements.last.text, 'Sail');
      final chapters = StreamIterator(
        watchProvider(phone, chapterResumeProvider(work)).distinct(),
      );
      addTearDown(chapters.cancel);
      expect(await chapters.moveNext(), isTrue);
      expect(chapters.current?.id, 'c');
      expect(chapters.current?.excerpt, '“Body”');
      await content.chapterDao.insert(
        ChaptersCompanion.insert(
          id: 'next',
          type: nodeTypeChapter,
          siblingOrder: 2,
          title: const Value('Next'),
          content: const Value('First line.\nLast line.'),
          wordCount: const Value(4),
        ),
      );
      expect(
        await chapters.moveNext().timeout(const Duration(seconds: 5)),
        isTrue,
      );
      expect(chapters.current?.title, 'Next');
      expect(chapters.current?.excerpt, '“Last line.”');
      final resume = await phone.readFuture(
        screenplayResumeProvider(work).future,
      );
      expect(resume?.episodeId, season.episodeId);
      expect(resume?.scene?.id, scene);
      expect(resume?.excerpt, 'Sail');
      await service.replaceCast(sceneId: scene, characterIds: ['cast']);
      final detail = await phone.readFuture(
        remoteSceneDetailsProvider((work: work, sceneId: scene)).future,
      );
      expect(detail?.episodeId, season.episodeId);
      expect(detail?.cast, ['A']);
      expect(detail?.events.single, {
        'title': 'Departure',
        'summary': 'A sets sail',
        'state_change': 'At sea',
      });
      expect(
        await phone.readFuture(
          remoteSceneDetailsProvider((work: work, sceneId: 'missing')).future,
        ),
        isNull,
      );
    },
  );

  test(
    'work references and map images resolve on the desktop by identity',
    () async {
      const work = (source: _source, workId: 'references');
      const path = 'references.sqlite';
      await db.novelDao.create(
        id: work.workId,
        title: 'References',
        description: '',
        contentDatabasePath: path,
      );
      final content = desktop.read(novelContentDatabaseProvider(path));
      await content
          .into(content.items)
          .insert(
            ItemsCompanion.insert(
              id: 'key',
              type: entityTypeItem,
              title: 'Key',
            ),
          );
      await content
          .into(content.documents)
          .insert(
            DocumentsCompanion.insert(
              id: 'lore',
              type: documentTypeLore,
              title: 'World',
            ),
          );
      await content
          .into(content.foreshadowings)
          .insert(ForeshadowingsCompanion.insert(id: 'clue', title: 'Clue'));
      await content
          .into(content.outlines)
          .insert(
            OutlinesCompanion.insert(
              documentId: 'plot',
              title: const Value('Plot'),
            ),
          );
      final relations = EntityRelationsService(content);
      final id = await relations.createRelation(
        sourceType: entityTypeCharacter,
        sourceId: 'person',
        targetType: entityTypeItem,
        targetId: 'key',
        relationType: characterItemOwner,
        proof: 'Found the key',
      );
      final relation = (work: work, relationId: id);
      final changes = StreamIterator(
        watchProvider(phone, relationDetailProvider(relation)),
      );
      addTearDown(changes.cancel);
      expect(await changes.moveNext(), isTrue);
      expect(changes.current?.changeLogs.single.proof, 'Found the key');
      await relations.recordChange(
        id: id,
        proof: 'In the safe',
        reason: 'Hidden',
      );
      expect(await changes.moveNext(), isTrue);
      expect(changes.current?.changeLogs.last.reason, 'Hidden');
      final current = await phone.readFuture(
        relationCurrentProvider(relation).future,
      );
      expect(current?.proof, 'In the safe');
      await expectLater(
        phone.readFuture(relationCommandsProvider(work).future),
        throwsStateError,
      );
      const target = (work: work, mapId: 'map');
      final image = await MapImageStore().saveMap(
        mapId: 'map',
        version: 1,
        bytes: Uint8List.fromList([4, 5]),
        mimeSubtype: 'png',
      );
      await content
          .into(content.novelMaps)
          .insert(
            NovelMapsCompanion.insert(
              id: 'map',
              name: 'Map',
              settings: Value({'studioVersion': 1, 'image': image}),
            ),
          );
      final items = await phone.readFuture(
        itemsProvider((work: work, type: entityTypeItem)).future,
      );
      expect(items.single.title, 'Key');
      final documents = await phone.readFuture(
        documentsProvider((work: work, type: documentTypeLore)).future,
      );
      expect(documents.single.title, 'World');
      expect(
        (await phone.readFuture(outlinesProvider(work).future)).single.title,
        'Plot',
      );
      expect(
        (await phone.readFuture(
          foreshadowingsProvider(work).future,
        )).single.title,
        'Clue',
      );
      expect(
        (await phone.readFuture(
          allRelationsProvider(work).future,
        )).single.targetId,
        'key',
      );
      final outline = await phone.readFuture(
        outlineProvider((work: work, documentId: 'plot')).future,
      );
      expect(outline?.title, 'Plot');
      final map = (await phone.readFuture(mapsProvider(work).future)).single;
      expect(map.settings!['image'], isNot(image));
      expect(
        await phone.readFuture(
          mapImageBytesProvider((target: target, version: 1)).future,
        ),
        [4, 5],
      );
      expect(
        await phone.readFuture(
          mapImageBytesProvider((target: target, version: 2)).future,
        ),
        isNull,
      );
    },
  );

  test(
    'remote video seeks via loopback, reads split ranges and closes with the preview',
    () async {
      const work = (source: _source, workId: 'story');
      const path = 'file_workspaces/story/videos/demo.mp4';
      final original = File(p.join(root.path, path));
      await original.parent.create(recursive: true);
      const size = 900000;
      final bytes = Uint8List.fromList(
        List.generate(size, (index) => index % 251),
      );
      await original.writeAsBytes(bytes);
      await db.assetDao.insertAsset(
        AssetsCompanion.insert(
          id: 'film',
          type: 'video',
          purpose: 'upload',
          novelId: const Value('story'),
          path: const Value(path),
          name: const Value('Movie'),
          inLibrary: const Value(true),
          content: const Value(
            VideoAssetContent(
              mimeType: 'video/mp4',
              width: 1280,
              height: 720,
              durationMs: 4200,
            ),
          ),
        ),
      );
      await db.assetDao.insertAsset(
        AssetsCompanion.insert(
          id: 'music',
          type: 'audio',
          purpose: 'upload',
          path: const Value('file_workspaces/shared/audio/music.wav'),
          content: const Value(AudioAssetContent(mimeType: 'audio/wav')),
        ),
      );
      final queries = phone.read(assetQueriesProvider(_source));
      const filter = AssetQueryFilter(
        novelId: 'story',
        includeShared: true,
        type: 'video',
      );
      final items = await queries.watchPage(_source, filter, limit: 10).first;
      expect(await queries.watchCount(_source, filter).first, 1);
      expect(await queries.watchLibraryWorkTypes(_source).first, {
        'story': {'video'},
      });
      final catalog = phone.listen(productionAssetsProvider(work), (_, _) {});
      final available = await phone.readFuture(
        mediaAssetsProvider(work).future,
      );
      expect(available.map((a) => a.id), unorderedEquals(['film', 'music']));
      final indexed = catalog.read().requireValue;
      expect(indexed['film']?.ref, (source: _source, assetId: 'film'));
      expect(indexed['music']?.ref, (source: _source, assetId: 'music'));
      catalog.close();
      final film = items.single;
      expect(film.fileName, isNull);
      expect(film.type, 'video');
      expect((film.content as VideoAssetContent).width, 1280);
      final provider = remotePlaybackUriProvider((
        work: work,
        resource: film.resource,
      ));
      final lease = phone.listen(provider, (_, _) {});
      final uri = await phone.read(provider.future);
      expect(uri.host, '127.0.0.1');
      final http = HttpOverrides.runWithHttpOverrides(
        () => HttpClient(),
        _Loopback(),
      );
      addTearDown(() => http.close(force: true));
      final head = await (await http.headUrl(uri)).close();
      expect(head.statusCode, 200);
      expect(head.contentLength, size);
      expect(head.headers.contentType?.mimeType, 'video/mp4');
      await head.drain<void>();
      for (final (range, start, end) in [
        ('0-1', 0, 2),
        ('7000-650000', 7000, 650001),
        ('-7', size - 7, size),
        ('899980-', size - 20, size),
      ]) {
        final request = await http.getUrl(uri);
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$range');
        final response = await request.close();
        expect(response.statusCode, 206);
        expect(
          response.headers.value(HttpHeaders.contentRangeHeader),
          'bytes $start-${end - 1}/$size',
        );
        final body = await response.toList();
        expect(
          body.expand((chunk) => chunk),
          orderedEquals(bytes.sublist(start, end)),
        );
      }
      final invalid = await http.getUrl(uri);
      invalid.headers.set(HttpHeaders.rangeHeader, 'bytes=$size-');
      final rejected = await invalid.close();
      expect(rejected.statusCode, 416);
      expect(
        rejected.headers.value(HttpHeaders.contentRangeHeader),
        'bytes */$size',
      );
      await rejected.drain<void>();
      lease.close();
      await phone.pump();
      await expectLater(
        Socket.connect(uri.host, uri.port),
        throwsA(isA<SocketException>()),
      );
    },
  );

  test(
    'playback sends 502 before the first chunk and aborts an interrupted stream',
    () async {
      final file = File(p.join(root.path, 'track.mp4'));
      await file.writeAsBytes(Uint8List(900000));
      var failAt = 0;
      registerPlayback(router, 'interrupted.track', (args) async {
        final offset = args['offset'] as int?;
        if (offset != null && offset >= failAt) {
          throw StateError('media.incomplete_read');
        }
        return (file: file, mime: 'video/mp4');
      });
      final proxy = await RemoteMediaProxy.open(
        phone.read(remoteClientProvider(_source)),
        'interrupted.track',
        {},
      );
      addTearDown(proxy.close);
      final http = HttpOverrides.runWithHttpOverrides(
        () => HttpClient(),
        _Loopback(),
      );
      addTearDown(() => http.close(force: true));
      final request = await http.getUrl(proxy.uri);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-99');
      final rejected = await request.close();
      expect(rejected.statusCode, HttpStatus.badGateway);
      expect(rejected.headers.value(HttpHeaders.contentRangeHeader), isNull);
      expect(rejected.contentLength, 0);
      await rejected.drain<void>();

      failAt = 1;
      final started = await (await http.getUrl(proxy.uri)).close();
      expect(started.statusCode, HttpStatus.ok);
      await expectLater(started.drain<void>(), throwsA(isA<IOException>()));
    },
  );

  test(
    'image bytes travel by registered ID and the phone releases its temporary copy',
    () async {
      const path = 'file_workspaces/story/images/cover.png';
      final original = File(p.join(root.path, path));
      await original.parent.create(recursive: true);
      await original.writeAsBytes([1, 2, 3]);
      await db.assetDao.insertAsset(
        AssetsCompanion.insert(
          id: 'image',
          type: 'image',
          purpose: 'cover',
          content: const Value(ImageAssetContent(mimeType: 'image/png')),
          path: const Value(path),
        ),
      );
      final asset = await phone.readFuture(
        libraryAssetProvider((source: _source, assetId: 'image')).future,
      );
      expect(asset!.ref.source, _source);
      final handle = phone
          .read(assetResourcesProvider(_source))
          .open(asset.resource);
      final file = await handle.file;
      expect(file.path, isNot(original.path));
      expect(await file.readAsBytes(), [1, 2, 3]);
      await handle.release();
      expect(await file.exists(), isFalse);
      expect(await original.exists(), isTrue);
    },
  );
}
