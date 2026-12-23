// 职责: 按已登记的图片 ID 和版本读取作品图片和地图，为移动文件预览提供临时租约。
// 关联文件:
//   lib/shared/providers/asset_resources.dart
//   lib/shared/providers/production_media.dart
//   lib/shared/providers/map_studio_providers.dart
//   lib/shared/services/remote_access/works.dart
//   lib/shared/services/remote_access/rpc.dart

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../logger/app_logger.dart';
import '../../models/production/library_asset.dart';
import '../../models/work_ref.dart';
import '../../providers/async_read.dart';
import '../../providers/map_studio_providers.dart';
import '../../providers/novel_providers.dart';
import '../../providers/production_media.dart';
import '../../utils/storage_paths.dart';
import '../production/asset_queries.dart';
import '../production/asset_resources.dart';
import 'rpc.dart';
import 'subscriptions.dart';

final _log = AppLogger.forModule('RemoteWorkImages');

const _image = 'reading.image';
const _map = 'reading.mapImage';

RemoteMethod<LibraryAsset?> _asset(String name, SourceRef source) =>
    RemoteMethod<LibraryAsset?>(
      name,
      (item) => item == null || item.type != 'image'
          ? null
          : {
              'id': item.id,
              'version': item.resource.version,
              'name': item.name,
              'workId': item.novelId,
              'purpose': item.purpose,
              'favorite': item.favorite,
              'library': item.inLibrary,
              'created': item.createdAt.millisecondsSinceEpoch,
            },
      (value) {
        if (value == null) {
          return null;
        }
        final row = value as Params;
        return LibraryAsset(
          resource: (
            asset: (source: source, assetId: row['id'] as String),
            version: row['version'] as String,
          ),
          novelId: row['workId'],
          name: row['name'],
          type: 'image',
          purpose: row['purpose'],
          content: null,
          favorite: row['favorite'],
          inLibrary: row['library'],
          createdAt: DateTime.fromMillisecondsSinceEpoch(row['created']),
        );
      },
    );

void registerWorkImages(RemoteRouter router, ProviderContainer container) {
  router.stream(
    _asset('reading.asset', localSource),
    (args) => watchProvider(
      container,
      libraryAssetProvider(localAssetRef(args['assetId'])),
    ),
  );
  router.stream(
    _asset('reading.latestImage', localSource),
    (args) => container
        .read(assetQueriesProvider(localSource))
        .watchLatestImage(localWorkRef(args['workId'])),
  );
  router.binary(_map, (args) async {
    final image = await container.readFuture(
      mapImageBytesProvider((
        target: (
          work: localWorkRef(args['workId']),
          mapId: args['mapId'] as String,
        ),
        version: args['version'] as int,
      )).future,
    );
    return image ?? Uint8List(0);
  });
  router.binary(_image, (args) async {
    final row = await container
        .read(appDatabaseProvider)
        .imageAssetDao
        .getAsset(args['assetId']);
    if (row == null || row.path == null) {
      throw StateError('asset.unavailable');
    }
    final item = libraryAssetFromRow(row, localSource);
    if (item.resource.version != args['version'] ||
        (args['workId'] != null &&
            !item.visibleIn(localWorkRef(args['workId'])))) {
      throw StateError('asset.unavailable');
    }
    final library = container.read(mediaLibraryServiceProvider);
    final path = library.resolve(row);
    await RevericPaths.requireNoLinks(library.root, path);
    return File(path).readAsBytes();
  });
}

Future<Uint8List?> readRemoteMap(
  RemoteClient client,
  MapRef target,
  int version,
) async {
  final bytes = await client.read(_map, {
    'workId': target.work.workId,
    'mapId': target.mapId,
    'version': version,
  });
  return bytes.isEmpty ? null : bytes;
}

final class RemoteImageQueries implements AssetQueries {
  const RemoteImageQueries(this.client);
  final RemoteClient client;

  @override
  Stream<LibraryAsset?> watchAsset(AssetRef asset) => client.watch(
    _asset('reading.asset', asset.source),
    {'assetId': asset.assetId},
  );

  @override
  Stream<LibraryAsset?> watchLatestImage(WorkRef work) => client.watch(
    _asset('reading.latestImage', work.source),
    {'workId': work.workId},
  );

  @override
  Stream<List<LibraryAsset>> watchPage(
    SourceRef source,
    AssetQueryFilter filter, {
    required int limit,
  }) => throw StateError('workspace.source_unavailable');

  @override
  Stream<int> watchCount(SourceRef source, AssetQueryFilter filter) =>
      throw StateError('workspace.source_unavailable');

  @override
  Stream<Map<String, Set<String>>> watchLibraryWorkTypes(SourceRef source) =>
      throw StateError('workspace.source_unavailable');

  @override
  Stream<List<LibraryAsset>> watchAvailable(
    SourceRef source, {
    WorkRef? work,
    bool inLibraryOnly = false,
    String? type,
  }) => throw StateError('workspace.source_unavailable');
}

final class RemoteImageResources implements AssetResources {
  const RemoteImageResources(this.client);
  final RemoteClient client;

  @override
  AssetReadHandle open(
    AssetResourceRef resource, {
    WorkRef? work,
    bool thumbnail = false,
  }) {
    Directory? temporary;
    Future<File> load() async {
      final bytes = await client.read(_image, {
        'assetId': resource.asset.assetId,
        'version': resource.version,
        'workId': ?work?.workId,
      });
      final dir = temporary = await Directory.systemTemp.createTemp(
        'reveric_image_',
      );
      return File(p.join(dir.path, 'image')).writeAsBytes(bytes);
    }

    final file = load();
    return AssetReadHandle(
      file,
      release: () async {
        // 取消可能早于写盘完成，等待读取结束再清理当前租约创建的临时副本。
        try {
          await file;
        } catch (error) {
          _log.warning('Image unavailable on release: ${error.runtimeType}');
        }
        try {
          await temporary?.delete(recursive: true);
        } on FileSystemException catch (error, stack) {
          _log.error(
            'Temporary image cleanup failed',
            error: error,
            stackTrace: stack,
          );
        }
      },
    );
  }
}
