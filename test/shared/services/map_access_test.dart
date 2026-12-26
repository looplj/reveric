// 职责: 验证按来源隔离地图读写、地点层级、审阅冲突及整图采用的事务边界。
// 关联文件:
//   lib/shared/providers/maps_providers.dart
//   lib/shared/services/map_queries.dart
//   lib/shared/services/map_commands.dart
//   lib/shared/services/maps_service.dart
//   lib/shared/services/working_overlay.dart

import 'dart:async';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart'
    show AppDatabase, AssetsCompanion;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/asset_purpose.dart';
import 'package:reveric/shared/models/map_studio_models.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/maps_providers.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/remote_access_providers.dart';
import 'package:reveric/shared/services/generate_map_orchestrator.dart';
import 'package:reveric/shared/services/location_photo_import_orchestrator.dart';
import 'package:reveric/shared/services/map_commands.dart';
import 'package:reveric/shared/services/map_queries.dart';
import 'package:reveric/shared/services/remote_access/reading.dart';
import 'package:reveric/shared/services/working_overlay.dart';

import '../../helpers/fake_remote_client.dart';
import '../../helpers/novel_write_fixture.dart';

void main() {
  final work = localWorkRef('work');
  const remote = (source: (sourceId: 'remote'), workId: 'work');
  late AppDatabase app;
  late NovelContentDatabase db;
  late ProviderContainer container;
  late MapQueries queries;
  late MapCommands commands;
  late Completer<Location> delayed;

  setUp(() async {
    app = AppDatabase.forTest(NativeDatabase.memory());
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    delayed = Completer<Location>();
    for (final id in ['work', 'other']) {
      await app.novelDao.create(
        id: id,
        title: id,
        description: '',
        contentDatabasePath: 'test',
      );
    }
    container = ProviderContainer.test(
      overrides: [
        appDatabaseProvider.overrideWithValue(app),
        novelContentDatabaseProvider('test').overrideWithValue(db),
        novelWriteServiceProvider.overrideWithValue(
          buildNovelWriteService(app),
        ),
        mapQueriesProvider(
          remote,
        ).overrideWith((ref) async => _DelayedLocations(delayed.future)),
        remoteClientProvider(remote.source).overrideWithValue(
          FakeRemoteClient(
            streams: {
              remoteLocations.name: (_) =>
                  Stream.fromFuture(delayed.future.then((row) => [row])),
            },
          ),
        ),
      ],
    );
    commands = await container
        .read(mapCommandsProvider(work).future)
        .timeout(const Duration(seconds: 5));
    queries = await container.read(mapQueriesProvider(work).future);
  });
  tearDown(() async {
    container.dispose();
    await db.close();
    await app.close();
  });

  Future<void> image(String id, String owner, AssetPurpose purpose) async {
    await app.assetDao.insertAsset(
      AssetsCompanion.insert(
        id: id,
        novelId: Value(owner),
        type: 'image',
        purpose: purpose.value,
        path: Value('images/$id.png'),
        content: const Value(ImageAssetContent(mimeType: 'image/png')),
      ),
    );
  }

  test('late responses cannot replace the same ID in another source', () async {
    final id = await commands.createLocation(work, name: '海港');
    final target = (work: work, locationId: id);
    final original = (await queries.getLocationById(target))!;
    final localList = locationsProvider(work);
    final otherList = locationsProvider(remote);
    container.listen(otherList, (_, _) {});
    final otherResult = container.read(otherList.future);
    final updated = Completer<void>();
    container.listen(localList, (_, next) {
      if (!updated.isCompleted && next.value?.single.name == '新港') {
        updated.complete();
      }
    });
    expect((await container.read(localList.future)).single.id, id);
    await commands.updateLocation(target, name: const Optional.present('新港'));
    await updated.future.timeout(const Duration(seconds: 5));
    delayed.complete(original.copyWith(name: '同 ID 远端'));
    expect((await otherResult).single.name, '同 ID 远端');
    expect(container.read(localList).requireValue.single.name, '新港');
    for (final owner in [remote, localWorkRef('other')]) {
      final foreign = (work: owner, locationId: id);
      expect(() => queries.getLocationById(foreign), throwsStateError);
      expect(() => commands.deleteLocation(foreign), throwsStateError);
      expect(
        () => commands.createLocation(owner, name: '错作品'),
        throwsStateError,
      );
    }
    await expectLater(
      container.read(mapCommandsProvider(remote).future),
      throwsStateError,
    );
  });

  test(
    'cycles, stale edits and foreign photos cannot undo concurrent changes',
    () async {
      final root = await commands.createLocation(
        work,
        name: '港湾',
        type: locationTypeWorld,
      );
      final child = await commands.createLocation(
        work,
        name: '车站',
        parentId: root,
      );
      final target = (work: work, locationId: child);
      await expectLater(
        commands.updateLocation((
          work: work,
          locationId: root,
        ), parentId: Optional.present(child)),
        throwsArgumentError,
      );
      expect(await queries.getAncestorIds(target), [root]);
      await image('photo', 'work', AssetPurpose.photo);
      await image('foreign', 'other', AssetPurpose.photo);
      await expectLater(
        commands.addPhotos(target, ['foreign']),
        throwsArgumentError,
      );
      await Future.wait([
        commands.addPhotos(target, ['photo']),
        commands.updateLocation(
          target,
          description: const Optional.present('外部正文'),
        ),
      ]);
      await commands.renamePhoto(target, 'photo', '北门');
      WorkingTextChangeRequest change(String key, String old, String text) =>
          WorkingTextChangeRequest(
            resourcePath: 'locations/$child/$key',
            resourceType: 'locations',
            resourceId: child,
            field: key,
            oldText: old,
            newText: text,
            summary: 'Edit',
          );
      Future<List<WorkingChange>> stage(
        List<WorkingTextChangeRequest> changes,
      ) => commands.saveLocationChanges(
        target,
        changes: changes,
        sessionId: 'chat',
        turnId: 'turn',
        toolName: 'Write',
      );
      await expectLater(
        stage([change('name', '车站', '新车站'), change('description', '', '旧版本')]),
        throwsA(isA<WorkingOverlayConflictException>()),
      );
      expect(await db.select(db.workingChanges).get(), isEmpty);
      expect((await queries.getLocationById(target))!.name, '车站');
      final result = await stage([change('name', '车站', '新车站')]);
      expect(result.single.sourceTurnId, 'turn');
      expect(result.single.oldText, '车站');
      final after = (await queries.getLocationById(target))!;
      expect(after.name, '新车站');
      expect(after.description, '外部正文');
      expect(after.photos!.single.name, '北门');
      // 泛型表单传入的缺省值和显式清空可能带有更窄的运行时类型。
      await commands.updateLocation(
        target,
        name: const Optional<Never>.absent(),
        parentId: const Optional<Null>.present(null),
      );
      expect((await queries.getLocationById(target))!.parentId, isNull);
      await commands.deleteLocation(target);
      await expectLater(
        LocationPhotoImportOrchestrator().import(
          queries: queries,
          commands: commands,
          target: target,
          library: container.read(imageLibraryServiceProvider),
          paths: ['unreadable.png'],
        ),
        throwsStateError,
      );
      await expectLater(
        commands.addPhotos(target, ['photo']),
        throwsStateError,
      );
      expect(await app.imageAssetDao.getAsset('photo'), isNotNull);
      await expectLater(
        commands.updateLocation(target, name: const Optional.present('迟到')),
        throwsStateError,
      );
    },
  );

  test(
    'adoption commits the version and pins together for the original map',
    () async {
      final root = await commands.createLocation(
        work,
        name: '港湾',
        type: locationTypeWorld,
      );
      final city = await commands.createLocation(
        work,
        name: '港城',
        parentId: root,
      );
      final port = await commands.createLocation(
        work,
        name: '港口',
        parentId: city,
      );
      Future<String> create(String owner) => commands.getOrCreateMapForLocation(
        (work: work, locationId: owner),
        name: '海图',
        type: mapTypeWorld,
      );
      final ids = await Future.wait([create(root), create(root)]);
      expect(ids.toSet(), hasLength(1));
      final target = (work: work, mapId: ids.first);
      final submap = (work: work, mapId: await create(city));
      expect((await queries.getGenerationInput(submap)).map.locationId, city);
      final pin = await commands.addLocationToMap(
        submap,
        locationId: port,
        x: 1,
        y: 2,
      );
      await expectLater(
        commands.updateMapLocation(
          target,
          id: pin,
          x: const Optional.present(99.0),
        ),
        throwsStateError,
      );
      await image('base', 'work', AssetPurpose.map);
      await image('other-image', 'other', AssetPurpose.map);
      await image('photo', 'work', AssetPurpose.photo);
      MapGenerationDraft draft(String id) => MapGenerationDraft(
        places: [
          for (final id in [city, port])
            MapPlaceNameCandidate(locationId: id, name: id),
        ],
        prompt: 'map',
        styleWord: 'ink',
        imageBytes: Uint8List(0),
        imageMimeSubtype: 'png',
        imageWidth: 100,
        imageHeight: 200,
        imageCallsSpent: 0,
        assetId: id,
        readResult: MapPlaceReadResult(
          matches: [
            for (final id in [city, port])
              MapPlaceMatch(
                locationId: id,
                requestedName: id,
                matchedName: id,
                x: 0.25,
                y: 0.75,
              ),
          ],
          unresolved: const [],
        ),
      );
      for (final id in ['other-image', 'photo', 'missing']) {
        await expectLater(
          queries.getHistoryImage(work, assetId: id),
          throwsStateError,
        );
        await expectLater(
          commands.adoptMap(target, draft: draft(id), model: null),
          throwsStateError,
        );
      }
      await commands.adoptMap(target, draft: draft('base'), model: 'model');
      final first = (await queries.getMapById(target))!;
      expect(MapStudioSettings.fromMap(first.settings).version, 1);
      final pins = await queries.getMapLocations(target);
      expect(pins, hasLength(2));
      expect((pins.first.x, pins.first.y), (25.0, 150.0));
      expect((await queries.getMapLocations(submap)).single.x, 1);
      expect((await queries.getMapById(submap))!.settings, isNull);
      await commands.updateLocation((
        work: work,
        locationId: port,
      ), parentId: const Optional.present(null));
      await commands.updateMapLocation(
        target,
        id: pins.first.id,
        x: const Optional.present(5.0),
      );
      await expectLater(
        commands.adoptMap(target, draft: draft('base'), model: null),
        throwsStateError,
      );
      expect((await queries.getMapById(target))!.settings, first.settings);
      expect((await queries.getMapLocations(target)).first.x, 5);
      await commands.deleteLocation((work: work, locationId: root));
      await expectLater(queries.getGenerationInput(target), throwsStateError);
      await expectLater(
        commands.adoptMap(target, draft: draft('base'), model: null),
        throwsStateError,
      );
    },
  );
}

final class _DelayedLocations implements MapQueries {
  const _DelayedLocations(this.result);
  final Future<Location> result;
  @override
  Stream<List<Location>> watchLocations(WorkRef work) async* {
    yield [await result];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
