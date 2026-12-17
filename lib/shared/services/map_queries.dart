// 职责: 读取作品内的地点层级、地图、标点、指定版本的底图和历史图片。
// 关联文件:
//   lib/shared/providers/maps_providers.dart
//   lib/shared/services/maps_service.dart
//   lib/shared/services/map_image_store.dart
//   lib/shared/models/work_ref.dart
//   lib/shared/services/image_library_service.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md
import 'dart:io';
import 'dart:typed_data';

import '../database/app_database.dart' show AssetRow;
import '../database/novel_content_database.dart';
import '../models/asset_purpose.dart';
import '../models/map_studio_models.dart';
import '../models/work_ref.dart';
import 'map_image_store.dart';
import 'novel_content.dart';

abstract interface class MapQueries {
  Stream<List<Location>> watchLocations(WorkRef work);
  Future<List<Location>> getLocations(WorkRef work);
  Future<Location?> getLocationById(LocationRef target);
  Future<List<Location>> getChildLocations(LocationRef target);
  Future<List<String>> getAncestorIds(LocationRef target);
  Future<List<String>> getDescendantIds(LocationRef target);
  Future<List<Location>> getFullPath(LocationRef target);
  Stream<List<NovelMap>> watchMaps(WorkRef work);
  Future<List<NovelMap>> getMaps(WorkRef work);
  Future<NovelMap?> getMapById(MapRef target);
  Future<NovelMap?> getMapByLocationId(LocationRef target);
  Stream<List<MapLocation>> watchMapLocations(MapRef target);
  Future<List<MapLocation>> getMapLocations(MapRef target);
  Future<Uint8List?> getMapImage(MapRef target, {required int version});
  Future<({AssetRow asset, Uint8List bytes})> getHistoryImage(
    WorkRef work, {
    required String assetId,
  });
  Future<({NovelMap map, List<Location> locations})> getGenerationInput(
    MapRef target,
  );
}

final class LocalMapQueries implements MapQueries {
  const LocalMapQueries(this._content);
  final NovelContentService _content;

  NovelContentService _checked(WorkRef work) {
    if (work.source != localSource || work.workId != _content.novelId) {
      throw StateError('map.work_mismatch');
    }
    return _content;
  }

  @override
  Stream<List<Location>> watchLocations(WorkRef work) =>
      _checked(work).locationsService.watchLocations();

  @override
  Future<List<Location>> getLocations(WorkRef work) =>
      _checked(work).locationsService.getLocations();

  @override
  Future<Location?> getLocationById(LocationRef target) =>
      _checked(target.work).locationsService.getLocationById(target.locationId);

  @override
  Future<List<Location>> getChildLocations(LocationRef target) => _checked(
    target.work,
  ).locationsService.getChildLocations(target.locationId);

  @override
  Future<List<String>> getAncestorIds(LocationRef target) =>
      _checked(target.work).locationsService.getAncestorIds(target.locationId);

  @override
  Future<List<String>> getDescendantIds(LocationRef target) => _checked(
    target.work,
  ).locationsService.getDescendantIds(target.locationId);

  @override
  Future<List<Location>> getFullPath(LocationRef target) =>
      _checked(target.work).locationsService.getFullPath(target.locationId);

  @override
  Stream<List<NovelMap>> watchMaps(WorkRef work) =>
      _checked(work).mapsService.watchMaps();

  @override
  Future<List<NovelMap>> getMaps(WorkRef work) =>
      _checked(work).mapsService.getMaps();

  @override
  Future<NovelMap?> getMapById(MapRef target) =>
      _checked(target.work).mapsService.getMapById(target.mapId);

  @override
  Future<NovelMap?> getMapByLocationId(LocationRef target) =>
      _checked(target.work).mapsService.getMapByLocationId(target.locationId);

  @override
  Stream<List<MapLocation>> watchMapLocations(MapRef target) =>
      _checked(target.work).mapLocationsService.watchMapLocations(target.mapId);

  @override
  Future<List<MapLocation>> getMapLocations(MapRef target) =>
      _checked(target.work).mapLocationsService.getMapLocations(target.mapId);

  @override
  Future<Uint8List?> getMapImage(MapRef target, {required int version}) async {
    final map = await getMapById(target);
    if (map == null) {
      throw StateError('map.unavailable');
    }
    final settings = MapStudioSettings.fromMap(map.settings);
    if (settings.version != version || !settings.hasImage) {
      return null;
    }
    return MapImageStore().read(settings.image!);
  }

  @override
  Future<({AssetRow asset, Uint8List bytes})> getHistoryImage(
    WorkRef work, {
    required String assetId,
  }) async {
    final library = _checked(work).imageLibraryService;
    if (library == null) {
      throw StateError('map.image_library_unavailable');
    }
    final asset = await library.getAsset(assetId);
    if (asset == null ||
        asset.novelId != work.workId ||
        asset.purpose != AssetPurpose.map.value) {
      throw StateError('map.image_unavailable');
    }
    final path = library.resolve(asset.path);
    if (path == null || path.isEmpty) {
      throw StateError('map.image_unavailable');
    }
    return (asset: asset, bytes: await File(path).readAsBytes());
  }

  @override
  Future<({NovelMap map, List<Location> locations})> getGenerationInput(
    MapRef target,
  ) {
    final content = _checked(target.work);
    return content.database.transaction(() async {
      final map = await content.mapsService.getMapById(target.mapId);
      if (map == null) {
        throw StateError('map.unavailable');
      }
      final locations = await content.locationsService.getLocations();
      if (!locations.any((location) => location.id == map.locationId)) {
        throw StateError('location.unavailable');
      }
      return (map: map, locations: locations);
    });
  }
}
