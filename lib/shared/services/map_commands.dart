// 职责: 按作品和地图身份校验地点、照片、地图和标点写入，接入 Agent 审阅历史。
// 关联文件:
//   lib/shared/providers/maps_providers.dart
//   lib/shared/services/maps_service.dart
//   lib/shared/services/working_overlay.dart
//   lib/shared/services/generate_map_orchestrator.dart
//   lib/shared/models/work_ref.dart
import '../database/novel_content_database.dart';
import '../database/type_converters.dart';
import '../models/asset_purpose.dart';
import '../models/optional.dart';
import '../models/work_ref.dart';
import 'generate_map_orchestrator.dart';
import 'novel_content.dart';
import 'working_overlay.dart';

abstract interface class MapCommands {
  Future<String> createLocation(
    WorkRef work, {
    required String name,
    String description = '',
    String type = locationTypeGeneric,
    String? parentId,
    List<String> tags = const [],
    Map<String, dynamic>? meta,
  });

  Future<String> createLocationWithDefaultName(
    WorkRef work, {
    required String defaultName,
    String type = locationTypeGeneric,
    String? parentId,
  });

  Future<void> updateLocation(
    LocationRef target, {
    Optional<String> name = const Optional.absent(),
    Optional<String> description = const Optional.absent(),
    Optional<String> type = const Optional.absent(),
    Optional<String?> parentId = const Optional.absent(),
    Optional<List<String>> tags = const Optional.absent(),
    Optional<String> status = const Optional.absent(),
    Optional<Map<String, dynamic>?> meta = const Optional.absent(),
    Optional<List<SubjectPhoto>> photos = const Optional.absent(),
  });

  Future<List<WorkingChange>> saveLocationChanges(
    LocationRef target, {
    required List<WorkingTextChangeRequest> changes,
    required String? sessionId,
    required String? turnId,
    required String toolName,
  });

  Future<void> deleteLocation(LocationRef target);
  Future<void> addPhotos(LocationRef target, List<String> assetIds);
  Future<void> removePhoto(LocationRef target, String assetId);
  Future<void> renamePhoto(LocationRef target, String assetId, String name);

  Future<String> getOrCreateMapForLocation(
    LocationRef target, {
    required String name,
    required String type,
  });

  Future<String> createMap(
    WorkRef work, {
    required String name,
    required String locationId,
    String type = mapTypeWorld,
  });

  Future<void> adoptMap(
    MapRef target, {
    required MapGenerationDraft draft,
    required String? model,
  });

  Future<String> addLocationToMap(
    MapRef target, {
    required String locationId,
    required double x,
    required double y,
  });

  Future<void> updateMapLocation(
    MapRef target, {
    required String id,
    Optional<double> x = const Optional.absent(),
    Optional<double> y = const Optional.absent(),
  });
}

final class LocalMapCommands implements MapCommands {
  const LocalMapCommands(this._content, this._overlay);

  final NovelContentService _content;
  final WorkingOverlayService _overlay;

  NovelContentService _checked(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _content.novelId) {
      throw StateError('map.work_mismatch');
    }
    return _content;
  }

  @override
  Future<String> createLocation(
    WorkRef work, {
    required String name,
    String description = '',
    String type = locationTypeGeneric,
    String? parentId,
    List<String> tags = const [],
    Map<String, dynamic>? meta,
  }) => _checked(work).locationsService.createLocation(
    name: name,
    description: description,
    type: type,
    parentId: parentId,
    tags: List.unmodifiable(tags),
    meta: meta == null ? null : Map.unmodifiable(meta),
  );

  @override
  Future<String> createLocationWithDefaultName(
    WorkRef work, {
    required String defaultName,
    String type = locationTypeGeneric,
    String? parentId,
  }) => _checked(work).locationsService.createLocationWithDefaultName(
    defaultName: defaultName,
    type: type,
    parentId: parentId,
  );

  /// 图片属于主库，先检查资产归属，再进入作品库事务。
  Future<void> _checkPhotos(WorkRef work, Iterable<String> assetIds) async {
    for (final id in assetIds.toSet()) {
      final library = _content.imageLibraryService;
      if (library == null) {
        throw StateError('map.image_library_unavailable');
      }
      final asset = await library.getAsset(id);
      if (asset == null ||
          (asset.novelId != null && asset.novelId != work.workId)) {
        throw ArgumentError.value(
          id,
          'assetId',
          'Image is unavailable in this work',
        );
      }
    }
  }

  @override
  Future<void> updateLocation(
    LocationRef target, {
    Optional<String> name = const Optional.absent(),
    Optional<String> description = const Optional.absent(),
    Optional<String> type = const Optional.absent(),
    Optional<String?> parentId = const Optional.absent(),
    Optional<List<String>> tags = const Optional.absent(),
    Optional<String> status = const Optional.absent(),
    Optional<Map<String, dynamic>?> meta = const Optional.absent(),
    Optional<List<SubjectPhoto>> photos = const Optional.absent(),
  }) async {
    final service = _checked(target.work).locationsService;
    if (photos case Present(:final value)) {
      photos = Optional.present(List<SubjectPhoto>.unmodifiable(value));
      await _checkPhotos(target.work, value.map((photo) => photo.assetId));
    }
    await service.updateLocation(
      id: target.locationId,
      name: name,
      description: description,
      type: type,
      parentId: parentId,
      tags: tags,
      status: status,
      meta: meta,
      photos: photos,
    );
  }

  @override
  Future<List<WorkingChange>> saveLocationChanges(
    LocationRef target, {
    required List<WorkingTextChangeRequest> changes,
    required String? sessionId,
    required String? turnId,
    required String toolName,
  }) async {
    _checked(target.work);
    final pending = List<WorkingTextChangeRequest>.unmodifiable(changes);
    for (final change in pending) {
      if (change.field == 'photos') {
        final photos = const SubjectPhotoListConverter().fromSql(
          change.newText,
        );
        await _checkPhotos(target.work, photos.map((photo) => photo.assetId));
      }
    }
    return _overlay.saveLocationChanges(
      target.locationId,
      owner: _content,
      changes: pending,
      sessionId: sessionId,
      turnId: turnId,
      toolName: toolName,
    );
  }

  @override
  Future<void> deleteLocation(LocationRef target) =>
      _checked(target.work).locationsService.deleteLocation(target.locationId);

  @override
  Future<void> addPhotos(LocationRef target, List<String> assetIds) async {
    final service = _checked(target.work).locationsService;
    final ids = List<String>.unmodifiable(assetIds);
    await _checkPhotos(target.work, ids);
    await service.addPhotos(id: target.locationId, assetIds: ids);
  }

  @override
  Future<void> removePhoto(LocationRef target, String assetId) async {
    await _checked(
      target.work,
    ).locationsService.removePhoto(id: target.locationId, assetId: assetId);
  }

  @override
  Future<void> renamePhoto(
    LocationRef target,
    String assetId,
    String name,
  ) async {
    await _checked(target.work).locationsService.renamePhoto(
      id: target.locationId,
      assetId: assetId,
      name: name,
    );
  }

  @override
  Future<String> getOrCreateMapForLocation(
    LocationRef target, {
    required String name,
    required String type,
  }) => _checked(target.work).mapsService.getOrCreateMapForLocation(
    locationId: target.locationId,
    name: name,
    type: type,
  );

  @override
  Future<String> createMap(
    WorkRef work, {
    required String name,
    required String locationId,
    String type = mapTypeWorld,
  }) => _checked(
    work,
  ).mapsService.createMap(name: name, locationId: locationId, type: type);

  @override
  Future<void> adoptMap(
    MapRef target, {
    required MapGenerationDraft draft,
    required String? model,
  }) async {
    final content = _checked(target.work);
    final library = content.imageLibraryService;
    if (library == null) {
      throw StateError('map.image_library_unavailable');
    }
    final id = draft.assetId;
    final asset = id == null ? null : await library.getAsset(id);
    if (asset == null ||
        asset.novelId != target.work.workId ||
        asset.purpose != AssetPurpose.map.value ||
        asset.path == null ||
        asset.path!.isEmpty) {
      throw StateError('map.image_unavailable');
    }
    await content.mapsService.adoptMap(
      id: target.mapId,
      image: asset.path!,
      width: draft.imageWidth,
      height: draft.imageHeight,
      style: draft.styleWord,
      model: model,
      places: draft.places,
      matches: draft.readResult.matches,
      pins: content.mapLocationsService,
    );
  }

  @override
  Future<String> addLocationToMap(
    MapRef target, {
    required String locationId,
    required double x,
    required double y,
  }) => _checked(target.work).mapLocationsService.addLocationToMap(
    mapId: target.mapId,
    locationId: locationId,
    x: x,
    y: y,
  );

  @override
  Future<void> updateMapLocation(
    MapRef target, {
    required String id,
    Optional<double> x = const Optional.absent(),
    Optional<double> y = const Optional.absent(),
  }) => _checked(target.work).mapLocationsService.updateMapLocation(
    mapId: target.mapId,
    id: id,
    x: x,
    y: y,
  );
}
