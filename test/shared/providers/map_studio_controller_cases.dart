// 职责: 验证地图生成自动采用、历史恢复、上层参考图和离页后的目标归属。
// 关联文件:
//   lib/shared/providers/map_studio_controller.dart
//   lib/shared/services/image_library_service.dart
// 遵循的 Rules:
//   .agents/rules/testing.md
import 'dart:async';
import 'dart:io';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/image/choices.dart';
import 'package:reveric/shared/models/plugin/provider.dart';
import 'package:reveric/shared/models/plugin/provider_registry.dart';
import 'package:reveric/shared/models/asset_purpose.dart';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/generate_map_orchestrator.dart';
import 'package:reveric/shared/providers/map_studio_controller.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/models/map_studio_models.dart';
import 'package:reveric/shared/providers/map_studio_providers.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/services/ai/image.dart';
import 'package:reveric/shared/services/image_library_service.dart';
import 'package:reveric/shared/services/maps_service.dart';
import 'package:reveric/shared/services/map_place_name_reader.dart';
import 'package:reveric/shared/utils/storage_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'unlisted 88API map models use default or explicit custom parameters',
    () async {
      final database = NovelContentDatabase.forTest(NativeDatabase.memory());
      addTearDown(database.close);
      const model = 'gateway-custom-image';
      final provider = aiProviderBuiltinById(
        'api88',
      )!.copyWith(imageModels: [model]);
      final requests = <CustomImageParameters>[];
      final locations = LocationsService(database);
      final maps = MapsService(database);
      final owner = await locations.createLocation(
        name: 'World',
        type: locationTypeWorld,
      );
      final mapId = await maps.createMap(name: 'Map', locationId: owner);
      final orchestrator = GenerateMapOrchestrator(
        input: (
          map: (await maps.getMapById(mapId))!,
          locations: await locations.getLocations(),
        ),
        imageChoices: ImageModelChoices(provider, model),
        imageGenerateCallback:
            (prompt, {model, options, size, quality, complexity}) async {
              expect(options?.aspectRatio, isNull);
              expect(options?.resolution, isNull);
              requests.add((quality: quality, size: size));
              return const AiImageGenerationResult(
                imageBase64:
                    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
              );
            },
        imageEditCallback: null,
        placeNameReader: null,
        onProgress: (_, _) {},
        isCancelled: () => false,
      );

      for (final parameters in [
        defaultCustomImageParameters,
        (quality: 'hd', size: '1152x864'),
      ]) {
        await orchestrator.generate(
          request: MapGenerationRequest(
            styleId: null,
            resolutionId: '2K',
            quality: 'medium',
            customImageParameters: parameters,
            includeLocations: false,
          ),
        );
      }
      expect(requests, [
        defaultCustomImageParameters,
        (quality: 'hd', size: '1152x864'),
      ]);
    },
  );

  test(
    'generation applies automatically and previous images remain restorable',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'map_auto_apply_',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => directory.path,
      );
      await RevericPaths.initialize();
      final database = NovelContentDatabase.forTest(NativeDatabase.memory());
      final appDatabase = AppDatabase.forTest(NativeDatabase.memory());
      final library = buildImageLibraryService(appDatabase);
      final work = localWorkRef('novel-test');
      await appDatabase.novelDao.create(
        id: work.workId,
        title: 'Map',
        description: '',
        contentDatabasePath: 'test-map',
      );
      var imageCalls = 0;
      final started = Completer<void>();
      final release = Completer<void>();
      final reader = _PlaceReader();
      final imageProvider = aiProviderBuiltinById('openai')!.copyWith(
        id: 'map-plugin',
        type: 'plugin:map.test',
        enabled: true,
        apiKey: 'test',
        imageModels: ['map'],
      );
      aiProviderTypeConfigs['plugin:map.test'] = const AiProviderTypeConfig(
        displayName: 'Map test',
        modelIdSource: ModelIdSource.registered,
        providerModelKinds: {AiModelKind.image},
      );
      addTearDown(() => aiProviderTypeConfigs.remove('plugin:map.test'));
      pluginProviderModels.replace(
        imageProvider,
        parsePluginProviderModels([
          {
            'kind': 'image',
            'id': 'map',
            'capabilities': {
              'ratios': ['7:5'],
              'resolutions': ['custom'],
              'sizes': {
                'custom': {'7:5': '1400x1000'},
              },
              'minReferences': 0,
              'maxReferences': 1,
              'unlimitedReferences': false,
              'referenceTransport': 'file',
              'complexityLevels': ['fine'],
            },
            'requestDefaults': {
              'quality': 'studio',
              'complexity': 'fine',
              'workflow': {'node': 'map'},
            },
          },
        ]),
      );
      addTearDown(() => pluginProviderModels.remove(imageProvider.id));
      Future<AiImageGenerationResult> imageCallback(
        String prompt, {
        String? model,
        String? size,
        String? quality,
        String? complexity,
        ImageInvocationOptions? options,
        List<String>? imageData,
      }) async {
        expect(model, 'map');
        expect(size, '1400x1000');
        expect(quality, 'studio');
        expect(complexity, 'fine');
        expect(options?.aspectRatio, '7:5');
        expect(options?.resolution, 'custom');
        expect(options?.defaults?['workflow'], {'node': 'map'});
        expect(imageData?.length, imageCalls == 0 ? isNull : 1);
        imageCalls++;
        if (imageCalls == 3) {
          started.complete();
          await release.future;
        }
        return const AiImageGenerationResult(
          imageBase64:
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        );
      }

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDatabase),
          novelContentDatabaseProvider('test-map').overrideWithValue(database),
          imageLibraryServiceProvider.overrideWithValue(library),
          mapStudioImageModelSelectionProvider.overrideWithValue(
            MapStudioImageModelSelection(config: imageProvider, model: 'map'),
          ),
          aiSettingsProvider.overrideWithValue(
            AiSettings(providers: [imageProvider]),
          ),
          mapPlaceNameReaderProvider.overrideWithValue(reader),
          mapImageEditCallbackProvider(
            modelId: 'map-plugin::map',
          ).overrideWithValue(imageCallback),
          mapImageGenerateCallbackProvider(
            modelId: 'map-plugin::map',
          ).overrideWithValue(imageCallback),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
        await appDatabase.close();
        messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        await directory.delete(recursive: true);
      });
      final locations = LocationsService(database);
      final world = await locations.createLocation(
        name: 'World',
        type: locationTypeWorld,
      );
      final otherWorld = await locations.createLocation(
        name: 'Other',
        type: locationTypeWorld,
      );
      await locations.createLocation(name: 'Other city', parentId: otherWorld);
      final maps = MapsService(database);
      final mapId = await maps.createMap(name: 'Map', locationId: world);
      final provider = mapStudioControllerProvider((work: work, mapId: mapId));
      final subscription = container.listen(provider, (_, _) {});
      addTearDown(subscription.close);
      final controller = container.read(provider.notifier);
      MapGenerationRequest request({bool edit = false, String? parentId}) =>
          MapGenerationRequest(
            modelId: 'map-plugin::map',
            referenceCurrentImage: edit,
            parentReferenceMapId: parentId,
            styleId: 'parchment',
            resolutionId: 'custom',
            ratioId: '7:5',
            quality: 'studio',
            includeLocations: true,
          );
      Future<void> generate({bool edit = false}) =>
          controller.generate(request(edit: edit), sourceMapName: 'Map');

      await generate();
      expect(
        imageCalls,
        0,
        reason: 'Other worlds do not satisfy the location requirement',
      );
      expect(container.read(provider).errorMessage, isNotNull);

      final cityId = await locations.createLocation(
        name: 'City',
        parentId: world,
      );
      await generate();
      expect(imageCalls, 1);
      expect(reader.calls, 1);
      expect(container.read(provider).phase, MapStudioPhase.viewing);
      expect(container.read(provider).errorMessage, isNull);
      final first = MapStudioSettings.fromMap(
        (await maps.getMapById(mapId))!.settings,
      );
      expect(first.hasImage, isTrue);
      expect(first.version, 1);
      expect(first.model, 'map');

      await generate(edit: true);
      final second = MapStudioSettings.fromMap(
        (await maps.getMapById(mapId))!.settings,
      );
      expect(second.version, 2);
      expect(second.image, isNot(first.image));
      final assets = await appDatabase.imageAssetDao
          .watchAssets(novelId: 'novel-test', purpose: AssetPurpose.map.value)
          .first;
      expect(assets, hasLength(2));
      expect(assets.every((asset) => asset.model == 'map'), isTrue);
      expect(reader.calls, 2);
      final oldAsset = assets.singleWhere((asset) => asset.path == first.image);
      final foreignAsset = await library.importMapImage(
        await File(library.resolve(oldAsset.path)!).readAsBytes(),
        novelId: 'other-work',
      );
      await controller.previewAsset(foreignAsset.id, sourceMapName: 'Map');
      expect(container.read(provider).draft, isNull);
      expect(container.read(provider).errorMessage, isNotNull);
      await controller.previewAsset(oldAsset.id, sourceMapName: 'Map');
      expect(container.read(provider).phase, MapStudioPhase.review);
      expect(
        MapStudioSettings.fromMap(
          (await maps.getMapById(mapId))!.settings,
        ).image,
        second.image,
      );
      await controller.adopt();
      expect(
        MapStudioSettings.fromMap(
          (await maps.getMapById(mapId))!.settings,
        ).image,
        first.image,
      );
      expect(container.read(provider).phase, MapStudioPhase.viewing);
      expect(container.read(mapGenerationActivityProvider(work)).value, 0);
      expect(
        reader.calls,
        2,
        reason: 'Adopting history must reuse the paid result',
      );
      final positions = await MapLocationsService(
        database,
      ).getMapLocations(mapId);
      expect(positions.single.locationId, cityId);
      expect(positions.single.x, 0.25);
      expect(positions.single.y, 0.75);

      // Destroy the controller, then restore from the database using a stale list row.
      container.invalidate(provider);
      final restored = container.read(provider.notifier);
      await restored.previewAsset(oldAsset.id, sourceMapName: 'Map');
      expect(container.read(provider).requiresPlaceRecognition, isFalse);
      await restored.adopt();
      expect(reader.calls, 2);

      // Rename after preview: adoption must recheck, not trust the preview's cache.
      await restored.previewAsset(oldAsset.id, sourceMapName: 'Map');
      await locations.updateLocation(
        id: cityId,
        name: const Optional.present('New city'),
      );
      await restored.adopt();
      expect(reader.calls, 3);
      final saved = await library.mapRecognition(oldAsset.id);
      expect(saved!.places.single.name, 'New city');
      expect(
        (await appDatabase.imageAssetDao.getAsset(
          oldAsset.id,
        ))!.metadataJson!['style_id'],
        'parchment',
      );
      await restored.previewAsset(oldAsset.id, sourceMapName: 'Map');
      await restored.adopt();
      expect(reader.calls, 3, reason: 'Updated results must also be persisted');

      final legacy = await library.importMapImage(
        await File(library.resolve(oldAsset.path)!).readAsBytes(),
        novelId: 'novel-test',
      );
      reader.fail = true;
      await restored.previewAsset(legacy.id, sourceMapName: 'Map');
      expect(container.read(provider).requiresPlaceRecognition, isTrue);
      await restored.adopt();
      expect(reader.calls, 4);
      expect(
        await library.mapRecognition(legacy.id),
        isNull,
        reason: 'A failed request must not become a reusable empty result',
      );
      reader.fail = false;
      reader.noMatches = true;
      await restored.previewAsset(legacy.id, sourceMapName: 'Map');
      await restored.adopt();
      expect(reader.calls, 5);
      expect((await library.mapRecognition(legacy.id))!.result.unresolved, [
        'New city',
      ]);
      await restored.previewAsset(legacy.id, sourceMapName: 'Map');
      await restored.adopt();
      expect(
        reader.calls,
        5,
        reason: 'A successful no-match result must not be charged again',
      );

      // 离开制图页面后，上层参考图仍可读取，结果只归发起本次生成的子图。
      final original = (await maps.getMapById(mapId))!.settings;
      await locations.createLocation(name: 'Main street', parentId: cityId);
      final childMapId = await maps.createMap(
        name: 'City map',
        locationId: cityId,
      );
      final background = mapStudioControllerProvider((
        work: work,
        mapId: childMapId,
      ));
      final sameId = (source: (sourceId: 'remote'), workId: work.workId);
      final foreign = mapStudioControllerProvider((
        work: sameId,
        mapId: childMapId,
      ));
      final foreignSubscription = container.listen(foreign, (_, _) {});
      addTearDown(foreignSubscription.close);
      final page = container.listen(background, (_, _) {});
      final pending = container
          .read(background.notifier)
          .generate(request(parentId: mapId), sourceMapName: 'City map');
      page.close();
      await Future.any([started.future, pending]);
      expect(started.isCompleted, isTrue);
      await container.pump();
      expect(container.read(mapGenerationActivityProvider(work)).value, 1);
      expect(container.read(mapGenerationActivityProvider(sameId)).value, 0);
      expect(container.read(foreign).phase, MapStudioPhase.viewing);
      await container
          .read(foreign.notifier)
          .generate(request(), sourceMapName: 'City map');
      expect(container.read(foreign).errorMessage, isNotNull);
      expect(imageCalls, 3);
      release.complete();
      await pending;
      expect(imageCalls, 3);
      expect(container.read(mapGenerationActivityProvider(work)).value, 0);
      expect((await maps.getMapById(mapId))!.settings, original);
      expect(
        MapStudioSettings.fromMap(
          (await maps.getMapById(childMapId))!.settings,
        ).version,
        1,
      );

      // 反向引用子图不属于上层参考图，不能再调用付费图片模型。
      await restored.generate(
        request(parentId: childMapId),
        sourceMapName: 'Map',
      );
      expect(container.read(provider).errorMessage, isNotNull);
      expect(imageCalls, 3);
    },
  );
}

class _PlaceReader extends Fake implements MapPlaceNameReader {
  int calls = 0;
  bool fail = false;
  bool noMatches = false;

  @override
  bool get isConfigured => true;

  @override
  Future<MapPlaceReadResult> readPlacePositions({
    required Uint8List imageBytes,
    required String mimeSubtype,
    required int imageWidth,
    required int imageHeight,
    required List<MapPlaceNameCandidate> candidates,
  }) async {
    calls++;
    if (fail) {
      throw const MapVisionRequestException('test failure');
    }
    return MapPlaceReadResult(
      matches: noMatches
          ? []
          : [
              for (final candidate in candidates)
                MapPlaceMatch(
                  locationId: candidate.locationId,
                  requestedName: candidate.name,
                  matchedName: candidate.name,
                  x: 0.25,
                  y: 0.75,
                ),
            ],
      unresolved: noMatches ? candidates.map((c) => c.name).toList() : [],
    );
  }
}
