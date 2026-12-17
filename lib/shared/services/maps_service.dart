// 职责: 地图相关服务 — 地点、地图与地图地点坐标的 CRUD 操作。
// 关联文件:
//   lib/shared/database/novel_content_database.dart
//   lib/shared/providers/maps_providers.dart
//   lib/shared/models/screenplay.dart
// 遵循的 Rules:
//   .agents/rules/error-handling.md
import 'package:drift/drift.dart';

import '../database/novel_content_database.dart';
import '../logger/app_logger.dart';
import '../models/screenplay.dart';
import '../models/map_studio_models.dart';
import '../models/optional.dart';
import '../utils/random_id.dart';
import '../utils/short_entity_id.dart';
import '../utils/short_entity_id_allocator.dart';
import '../utils/unique_display_name.dart';
import 'entity_relations_service.dart';
import 'production/subject_references.dart';

final _log = AppLogger.forModule('MapsService');

Value<T> _field<T>(Optional<T> input) => switch (input) {
  Present(:final value) => Value(value),
  Absent() => const Value.absent(),
};

Future<T> _mapWrite<T>(
  NovelContentDatabase db,
  String operation,
  Future<T> Function() action,
) async {
  try {
    return await db.transaction(action);
  } catch (error, stackTrace) {
    _log.error('[DB] $operation failed', error: error, stackTrace: stackTrace);
    rethrow;
  }
}

/// 同一父级下的其他地点已经占用了这个名称。
class DuplicateLocationNameException implements Exception {
  const DuplicateLocationNameException(this.name);
  final String name;

  @override
  String toString() => 'Location name already exists: $name';
}

class LocationsService {
  LocationsService(
    this._database, {
    ShortEntityIdBuilder idBuilder = buildShortEntityId,
  }) : _buildEntityId = idBuilder;

  final NovelContentDatabase _database;
  final ShortEntityIdBuilder _buildEntityId;
  late final EntityRelationsService _entityRelationsService =
      EntityRelationsService(_database, idBuilder: _buildEntityId);

  Future<bool> _idExists(String id) async {
    final row =
        await (_database.selectOnly(_database.locations)
              ..addColumns([_database.locations.id])
              ..where(_database.locations.id.equals(id))
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  Stream<List<Location>> watchLocations() => _database.locationDao.watchAll();

  Future<List<Location>> getLocations() => _database.locationDao.getAll();

  Future<Location?> getLocationById(String id) =>
      _database.locationDao.getById(id);

  Future<List<Location>> getLocationsByType(String type) =>
      (_database.select(_database.locations)
            ..where((table) => table.type.equals(type))
            ..where((table) => table.deletedAt.equals(notDeletedSentinel))
            ..orderBy([(table) => OrderingTerm(expression: table.sortOrder)]))
          .get();

  Future<List<Location>> getChildLocations(String parentId) =>
      (_database.select(_database.locations)
            ..where((table) => table.parentId.equals(parentId))
            ..where((table) => table.deletedAt.equals(notDeletedSentinel))
            ..orderBy([(table) => OrderingTerm(expression: table.sortOrder)]))
          .get();

  Future<List<String>> getAncestorIds(String locationId) async {
    final result = <String>[];
    final visited = <String>{};
    String? currentId = locationId;
    while (currentId != null && visited.add(currentId)) {
      final location = await getLocationById(currentId);
      if (location == null) {
        break;
      }
      currentId = location.parentId;
      if (currentId != null) {
        result.add(currentId);
      }
    }
    return result;
  }

  Future<List<String>> getDescendantIds(String locationId) async {
    final result = <String>[];
    final pending = <String>[locationId];
    final visited = {locationId};
    while (pending.isNotEmpty) {
      final current = pending.removeAt(0);
      final children = await getChildLocations(current);
      for (final child in children) {
        if (!visited.add(child.id)) {
          throw StateError('location.cycle');
        }
        result.add(child.id);
        pending.add(child.id);
      }
    }
    return result;
  }

  Future<List<Location>> getFullPath(String locationId) async {
    final ids = (await getAncestorIds(locationId)).reversed.toList()
      ..add(locationId);
    final result = <Location>[];
    for (final id in ids) {
      final location = await getLocationById(id);
      if (location != null) {
        result.add(location);
      }
    }
    return result;
  }

  // 与 Dart String.trim 的 Unicode 空白范围一致，历史名称无需批量重写。
  static const _nameWhitespace =
      '\u0009\u000a\u000b\u000c\u000d\u0020\u0085\u00a0'
      '\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007'
      '\u2008\u2009\u200a\u2028\u2029\u202f\u205f\u3000\ufeff';

  Future<void> _assertNameAvailable(
    String name, {
    required String? parentId,
    String? exceptId,
  }) async {
    final duplicate = await _database
        .customSelect(
          'SELECT id FROM locations WHERE deleted_at = 0 AND trim(name, ?) = ? '
          '${parentId == null ? 'AND parent_id IS NULL ' : 'AND parent_id = ? '}'
          '${exceptId == null ? '' : 'AND id != ? '}LIMIT 1',
          variables: [
            Variable.withString(_nameWhitespace),
            Variable.withString(name.trim()),
            if (parentId != null) Variable.withString(parentId),
            if (exceptId != null) Variable.withString(exceptId),
          ],
          readsFrom: {_database.locations},
        )
        .getSingleOrNull();
    if (duplicate != null) {
      throw DuplicateLocationNameException(name.trim());
    }
  }

  /// 仅供没有用户输入名称的快速新建入口使用；显式名称继续由 createLocation 拒绝同名。
  Future<String> createLocationWithDefaultName({
    required String defaultName,
    String type = locationTypeGeneric,
    String? parentId,
  }) => _database.transaction(() async {
    final locations = _database.locations;
    final names =
        await (_database.selectOnly(locations)
              ..addColumns([locations.name])
              ..where(
                parentId == null
                    ? locations.parentId.isNull()
                    : locations.parentId.equals(parentId),
              ))
            .get();
    final name = buildUniqueDisplayName(
      baseName: defaultName,
      existingNames: names.map((row) => row.read(_database.locations.name)!),
    );
    return createLocation(name: name, type: type, parentId: parentId);
  });

  Future<String> createLocation({
    required String name,
    String description = '',
    String type = locationTypeGeneric,
    String? parentId,
    List<String> tags = const [],
    Map<String, dynamic>? meta,
  }) async {
    try {
      return await _database.transaction(() async {
        if (parentId != null && await getLocationById(parentId) == null) {
          throw ArgumentError('Parent location not found: $parentId');
        }
        await _assertNameAvailable(name, parentId: parentId);
        final now = DateTime.now();
        final row = await _database
            .customSelect(
              'SELECT COALESCE(MAX(sort_order), -1) AS max_order FROM locations',
            )
            .getSingle();
        return insertWithShortEntityId(
          type: ShortEntityIdType.location,
          tableName: 'locations',
          idExists: _idExists,
          buildId: _buildEntityId,
          insert: (id) => _database
              .into(_database.locations)
              .insert(
                LocationsCompanion.insert(
                  id: id,
                  name: name,
                  description: Value(description),
                  type: Value(type),
                  parentId: Value(parentId),
                  tags: Value(tags.join(',')),
                  meta: Value(meta),
                  sortOrder: Value(row.read<int>('max_order') + 1),
                  createdAt: Value(now),
                  updatedAt: Value(now),
                ),
              ),
        );
      });
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=locations operation=INSERT failed',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  /// 追加已导入图片库的照片；已在列表中的资产跳过。
  Future<List<SubjectPhoto>> addPhotos({
    required String id,
    required List<String> assetIds,
  }) async {
    try {
      return await _database.transaction(() async {
        final entry = await _database.locationDao.getById(id);
        if (entry == null) {
          throw StateError('Location no longer exists');
        }
        final next = [...?entry.photos];
        final existing = next.map((photo) => photo.assetId).toSet();
        for (final assetId in assetIds) {
          if (existing.add(assetId)) {
            next.add(SubjectPhoto(assetId: assetId));
          }
        }
        await updateLocation(id: id, photos: Optional.present(next));
        return next;
      });
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=locations operation=ADD_PHOTOS id=$id count=${assetIds.length}',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  /// 只从地点照片列表移除，不删除图片文件。
  Future<List<SubjectPhoto>> removePhoto({
    required String id,
    required String assetId,
  }) async {
    try {
      return await _database.transaction(() async {
        final entry = await _database.locationDao.getById(id);
        final next = [
          for (final photo in entry?.photos ?? const <SubjectPhoto>[])
            if (photo.assetId != assetId) photo,
        ];
        await updateLocation(id: id, photos: Optional.present(next));
        return next;
      });
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=locations operation=REMOVE_PHOTO id=$id',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<List<SubjectPhoto>> renamePhoto({
    required String id,
    required String assetId,
    required String name,
  }) async {
    try {
      return await _database.transaction(() async {
        final entry = await _database.locationDao.getById(id);
        final photos = entry?.photos ?? const <SubjectPhoto>[];
        bool matches(SubjectPhoto photo) => photo.assetId == assetId;
        if (!photos.any(matches)) {
          throw StateError('Photo no longer exists');
        }
        final next = photos
            .map(
              (photo) =>
                  matches(photo) ? photo.copyWith(name: name.trim()) : photo,
            )
            .toList();
        await updateLocation(id: id, photos: Optional.present(next));
        return next;
      });
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=locations operation=RENAME_PHOTO id=$id',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> updateLocation({
    required String id,
    Optional<String> name = const Optional.absent(),
    Optional<String> description = const Optional.absent(),
    Optional<String> type = const Optional.absent(),
    Optional<String?> parentId = const Optional.absent(),
    Optional<List<String>> tags = const Optional.absent(),
    Optional<String> status = const Optional.absent(),
    Optional<Map<String, dynamic>?> meta = const Optional.absent(),
    Optional<List<SubjectPhoto>> photos = const Optional.absent(),
  }) => _mapWrite(_database, 'table=locations operation=UPDATE id=$id', () async {
    final existing = await getLocationById(id);
    if (existing == null) {
      throw StateError('location.unavailable');
    }
    final nextName = name is Present<String> ? name.value : existing.name;
    final nextParentId = parentId is Present<String?>
        ? parentId.value
        : existing.parentId;
    // 名称和父级都没变时允许保存存量记录，不清洗历史同名数据。
    if (existing.name.trim() != nextName.trim() ||
        existing.parentId != nextParentId) {
      await _assertNameAvailable(
        nextName,
        parentId: nextParentId,
        exceptId: id,
      );
    }
    if (parentId.isPresent && nextParentId != null) {
      if (nextParentId == id ||
          (await getAncestorIds(nextParentId)).contains(id)) {
        throw ArgumentError(
          'Cannot set parent to $nextParentId — it would create a circular reference',
        );
      }
      if (await getLocationById(nextParentId) == null) {
        throw ArgumentError('Parent location not found: $nextParentId');
      }
    }
    await (_database.update(
      _database.locations,
    )..where((table) => table.id.equals(id))).write(
      LocationsCompanion(
        photos: _field(photos),
        name: _field(name),
        description: _field(description),
        type: _field(type),
        parentId: _field(parentId),
        tags: tags is Present<List<String>>
            ? Value(tags.value.join(','))
            : const Value.absent(),
        status: _field(status),
        meta: _field(meta),
        updatedAt: Value(DateTime.now()),
      ),
    );
  });

  Future<List<ScreenplaySceneReference>> getScreenplaySceneReferences(
    String id,
  ) => _database.screenplayDao.getLocationSceneReferences(id);

  Future<void> deleteLocation(
    String id, {
    bool cascadeOrphans = true,
    bool restoreHistory = false,
  }) async {
    try {
      await _database.transaction(() async {
        await requireUnusedProductionSubject(_database, locationId: id);
        if (!restoreHistory) {
          final references = await getScreenplaySceneReferences(id);
          if (references.isNotEmpty) {
            throw ScreenplayServiceException(
              'entity_in_use',
              'Location is still referenced by screenplay scenes.',
              details: references.map((scene) => scene.sceneId).toList(),
            );
          }
        }
        if (cascadeOrphans) {
          final children = await getChildLocations(id);
          for (final child in children) {
            await (_database.update(
              _database.locations,
            )..where((table) => table.id.equals(child.id))).write(
              LocationsCompanion(
                parentId: const Value(null),
                updatedAt: Value(DateTime.now()),
              ),
            );
          }
        }
        final now = DateTime.now();
        final pins = _database.mapLocations;
        final deletionTimes = _database.selectOnly(pins)
          ..addColumns([pins.deletedAt])
          ..where(pins.locationId.equals(id))
          ..orderBy([OrderingTerm.desc(pins.deletedAt)])
          ..limit(1);
        final latest = (await deletionTimes.getSingleOrNull())?.read(
          pins.deletedAt,
        );
        // 同一地点恢复后重建标点，秒级唯一键可能仍占用当前删除时间。
        final deletedAt =
            latest != null &&
                latest.millisecondsSinceEpoch ~/ 1000 >=
                    now.millisecondsSinceEpoch ~/ 1000
            ? latest.add(const Duration(seconds: 1))
            : now;
        await (_database.update(pins)..where(
              (table) =>
                  table.locationId.equals(id) &
                  table.deletedAt.equals(notDeletedSentinel),
            ))
            .write(
              MapLocationsCompanion(
                deletedAt: Value(deletedAt),
                updatedAt: Value(now),
              ),
            );
        await _entityRelationsService.deleteRelationsForEntity(
          entityType: entityTypeLocation,
          entityId: id,
        );
        await _database.locationDao.softDelete(id);
      });
    } catch (error, stackTrace) {
      _log.error(
        '[DB] UPDATE locations and map_locations soft delete locationId=$id failed',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> reorderLocations(List<String> ids) async {
    await _mapWrite(
      _database,
      'table=locations operation=UPDATE sort ids=$ids',
      () async {
        for (var i = 0; i < ids.length; i++) {
          await (_database.update(_database.locations)..where(
                (table) =>
                    table.id.equals(ids[i]) &
                    table.deletedAt.equals(notDeletedSentinel),
              ))
              .write(LocationsCompanion(sortOrder: Value(i)));
        }
      },
    );
  }
}

class MapsService {
  MapsService(this._database);

  final NovelContentDatabase _database;

  Stream<List<NovelMap>> watchMaps() =>
      (_database.select(_database.novelMaps)
            ..where((table) => table.deletedAt.equals(notDeletedSentinel))
            ..orderBy([(table) => OrderingTerm(expression: table.sortOrder)]))
          .watch();

  Future<List<NovelMap>> getMaps() =>
      (_database.select(_database.novelMaps)
            ..where((table) => table.deletedAt.equals(notDeletedSentinel))
            ..orderBy([(table) => OrderingTerm(expression: table.sortOrder)]))
          .get();

  Future<NovelMap?> getMapById(String id) =>
      (_database.select(_database.novelMaps)..where(
            (table) =>
                table.id.equals(id) &
                table.deletedAt.equals(notDeletedSentinel),
          ))
          .getSingleOrNull();

  Future<NovelMap?> getMapByLocationId(String locationId) =>
      (_database.select(_database.novelMaps)
            ..where(
              (table) =>
                  table.locationId.equals(locationId) &
                  table.deletedAt.equals(notDeletedSentinel),
            )
            ..orderBy([(table) => OrderingTerm(expression: table.sortOrder)])
            ..limit(1))
          .getSingleOrNull();

  Future<String> getOrCreateMapForLocation({
    required String locationId,
    required String name,
    required String type,
  }) => _database.transaction(() async {
    if (await _database.locationDao.getById(locationId) == null) {
      throw StateError('location.unavailable');
    }
    final existing = await getMapByLocationId(locationId);
    return existing?.id ??
        createMap(name: name, type: type, locationId: locationId);
  });

  Future<String> createMap({
    required String name,
    String type = mapTypeWorld,
    String? description,
    String? locationId,
    double width = 1000.0,
    double height = 800.0,
    Map<String, dynamic>? settings,
    bool ensureUniqueName = false,
  }) => _mapWrite(
    _database,
    'table=novel_maps operation=INSERT locationId=$locationId',
    () async {
      if (locationId != null &&
          await _database.locationDao.getById(locationId) == null) {
        throw StateError('location.unavailable');
      }
      final table = _database.novelMaps;
      final next = table.sortOrder.max();
      final row = await (_database.selectOnly(
        table,
      )..addColumns([next])).getSingle();
      final now = DateTime.now();
      final id = buildRandomId('map');
      await _database
          .into(_database.novelMaps)
          .insert(
            NovelMapsCompanion.insert(
              id: id,
              name: ensureUniqueName
                  ? buildUniqueDisplayName(
                      baseName: name,
                      existingNames: (await getMaps()).map((map) => map.name),
                    )
                  : name,
              description: Value(description ?? ''),
              type: Value(type),
              locationId: Value(locationId),
              width: Value(width),
              height: Value(height),
              settings: Value(settings),
              sortOrder: Value((row.read(next) ?? -1) + 1),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      return id;
    },
  );

  /// 采用底图、推进版本、替换标点属于一次提交。未匹配项保留原坐标，由设置标记。
  Future<void> adoptMap({
    required String id,
    required String image,
    required int width,
    required int height,
    required String? style,
    required String? model,
    required List<MapPlaceNameCandidate> places,
    required List<MapPlaceMatch> matches,
    required MapLocationsService pins,
  }) => _mapWrite(
    _database,
    'table=novel_maps,map_locations operation=UPDATE id=$id',
    () async {
      if (!identical(pins._database, _database)) {
        throw StateError('map.work_mismatch');
      }
      final map = await getMapById(id);
      if (map == null ||
          map.locationId == null ||
          await _database.locationDao.getById(map.locationId!) == null) {
        throw StateError('map.unavailable');
      }
      final settings = MapStudioSettings.fromMap(map.settings);
      final matched = matches.map((match) => match.locationId).toSet();
      final updated = MapStudioSettings(
        version: settings.version + 1,
        image: image,
        canvasWidth: width,
        canvasHeight: height,
        style: style,
        model: model,
        generatedAt: DateTime.now().toIso8601String(),
        unmatchedLocationIds: [
          for (final place in places)
            if (!matched.contains(place.locationId)) place.locationId,
        ],
        extra: settings.extra,
      );
      await (_database.update(
        _database.novelMaps,
      )..where((table) => table.id.equals(id))).write(
        NovelMapsCompanion(
          width: Value(width.toDouble()),
          height: Value(height.toDouble()),
          settings: Value(updated.toJson()),
          updatedAt: Value(DateTime.now()),
        ),
      );
      final existing = {
        for (final row in await pins.getMapLocations(id))
          row.locationId: row.id,
      };
      for (final match in matches) {
        final x = match.x * width;
        final y = match.y * height;
        final rowId = existing[match.locationId];
        if (rowId == null) {
          await pins.addLocationToMap(
            mapId: id,
            locationId: match.locationId,
            x: x,
            y: y,
          );
        } else {
          await pins.updateMapLocation(
            mapId: id,
            id: rowId,
            x: Optional.present(x),
            y: Optional.present(y),
          );
        }
      }
    },
  );
}

class MapLocationsService {
  MapLocationsService(this._database);
  final NovelContentDatabase _database;

  Stream<List<MapLocation>> watchMapLocations(String mapId) =>
      (_database.select(_database.mapLocations)
            ..where(
              (table) =>
                  table.mapId.equals(mapId) &
                  table.deletedAt.equals(notDeletedSentinel),
            )
            ..orderBy([(table) => OrderingTerm(expression: table.sortOrder)]))
          .watch();

  Future<List<MapLocation>> getMapLocations(String mapId) =>
      (_database.select(_database.mapLocations)
            ..where(
              (table) =>
                  table.mapId.equals(mapId) &
                  table.deletedAt.equals(notDeletedSentinel),
            )
            ..orderBy([(table) => OrderingTerm(expression: table.sortOrder)]))
          .get();

  Future<String> addLocationToMap({
    required String mapId,
    required String locationId,
    double x = 0.0,
    double y = 0.0,
    double? width,
    double? height,
    Map<String, dynamic>? style,
  }) => _mapWrite(
    _database,
    'table=map_locations operation=INSERT mapId=$mapId locationId=$locationId',
    () async {
      await _requireTarget(mapId, locationId);
      final table = _database.mapLocations;
      final next = table.sortOrder.max();
      final row =
          await (_database.selectOnly(table)
                ..addColumns([next])
                ..where(table.mapId.equals(mapId)))
              .getSingle();
      final now = DateTime.now();
      final id = buildRandomId('map_location');
      await _database
          .into(_database.mapLocations)
          .insert(
            MapLocationsCompanion.insert(
              id: id,
              mapId: mapId,
              locationId: locationId,
              x: Value(x),
              y: Value(y),
              width: Value(width),
              height: Value(height),
              style: Value(style),
              sortOrder: Value((row.read(next) ?? -1) + 1),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      return id;
    },
  );

  Future<void> updateMapLocation({
    required String mapId,
    required String id,
    Optional<double> x = const Optional.absent(),
    Optional<double> y = const Optional.absent(),
  }) => _mapWrite(
    _database,
    'table=map_locations operation=UPDATE mapId=$mapId id=$id',
    () async {
      final table = _database.mapLocations;
      final active =
          table.id.equals(id) &
          table.mapId.equals(mapId) &
          table.deletedAt.equals(notDeletedSentinel);
      final row = await (_database.select(
        table,
      )..where((_) => active)).getSingleOrNull();
      if (row == null) {
        throw StateError('map.pin_unavailable');
      }
      await _requireTarget(mapId, row.locationId);
      await (_database.update(table)..where((_) => active)).write(
        MapLocationsCompanion(
          x: _field(x),
          y: _field(y),
          updatedAt: Value(DateTime.now()),
        ),
      );
    },
  );

  /// 同一作品有多棵地点树。识别后若地点已移出原地图，不能把位置写入旧图。
  Future<void> _requireTarget(String mapId, String locationId) async {
    final map =
        await (_database.select(_database.novelMaps)..where(
              (row) =>
                  row.id.equals(mapId) &
                  row.deletedAt.equals(notDeletedSentinel),
            ))
            .getSingleOrNull();
    if (map == null) {
      throw StateError('map.unavailable');
    }
    final visited = <String>{};
    String? current = locationId;
    while (current != null && visited.add(current)) {
      final location = await _database.locationDao.getById(current);
      if (location == null) {
        throw StateError('location.unavailable');
      }
      if (map.locationId == null || current == map.locationId) {
        return;
      }
      current = location.parentId;
    }
    throw StateError('map.location_mismatch');
  }
}
