// 职责: 按已登记的 ID 和版本读取作品素材、地图和缩略图，音视频按播放区间读取。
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
import '../../models/production/asset_content.dart';
import '../../models/production/library_asset.dart';
import '../../models/work_ref.dart';
import '../../providers/async_read.dart';
import '../../providers/map_studio_providers.dart';
import '../../providers/novel_providers.dart';
import '../../providers/production_media.dart';
import '../../utils/storage_paths.dart';
import '../production/asset_queries.dart';
import '../production/asset_resources.dart';
import 'playback.dart';
import 'rpc.dart';
import 'subscriptions.dart';

final _log = AppLogger.forModule('RemoteWorkImages');

const _image = 'reading.image';
const _track = 'asset.playback';
const _map = 'reading.mapImage';

RemoteMethod<LibraryAsset?> _asset(String name, SourceRef source) =>
    RemoteMethod<LibraryAsset?>(
      name,
      (item) => item == null
          ? null
          : {
              'id': item.id,
              'version': item.resource.version,
              'type': item.type,
              if (item.content case final content?)
                'content': content.toJson()..remove('generation'),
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
          type: row['type'],
          purpose: row['purpose'],
          content: row['content'] == null
              ? null
              : AssetContent.fromJson(row['content']),
          favorite: row['favorite'],
          inLibrary: row['library'],
          createdAt: DateTime.fromMillisecondsSinceEpoch(row['created']),
        );
      },
    );

RemoteMethod<List<LibraryAsset>> _items(String name, SourceRef source) {
  final item = _asset(name, source);
  return RemoteMethod(
    name,
    (rows) => rows.map(item.encode).toList(),
    (v) => [for (final row in v as List) item.decode(row)!],
  );
}

final _count = RemoteMethod<int>('asset.count', (v) => v, (v) => v as int);
final _workTypes = RemoteMethod<Map<String, Set<String>>>(
  'asset.workTypes',
  (v) => v.map((id, types) => MapEntry(id, types.toList())),
  (v) => (v as Params).map(
    (id, types) => MapEntry(id, (types as List).cast<String>().toSet()),
  ),
);

Params _filter(AssetQueryFilter f) => {
  'workId': f.novelId,
  'includeShared': f.includeShared,
  'sharedOnly': f.sharedOnly,
  'type': f.type,
  'allowedTypes': f.allowedTypes?.toList(),
  'library': f.inLibraryOnly,
  'favorite': f.favoriteOnly,
  'search': f.searchQuery,
  'ids': f.searchMatchIds,
};
AssetQueryFilter _decode(Params a) => AssetQueryFilter(
  novelId: a['workId'],
  includeShared: a['includeShared'],
  sharedOnly: a['sharedOnly'],
  type: a['type'],
  allowedTypes: (a['allowedTypes'] as List?)?.cast<String>().toSet(),
  inLibraryOnly: a['library'],
  favoriteOnly: a['favorite'],
  searchQuery: a['search'],
  searchMatchIds: (a['ids'] as List).cast<String>(),
);

Future<RemoteMediaProxy> openAssetPlayback(
  RemoteClient client,
  AssetResourceRef resource,
  WorkRef work,
) => RemoteMediaProxy.open(client, _track, {
  'assetId': resource.asset.assetId,
  'workId': work.workId,
  'version': resource.version,
});

void registerWorkImages(RemoteRouter router, ProviderContainer container) {
  AssetQueries queries() => container.read(assetQueriesProvider(localSource));
  router.stream(
    _items('asset.page', localSource),
    (args) =>
        queries().watchPage(localSource, _decode(args), limit: args['limit']),
  );
  router.stream(
    _count,
    (args) => queries().watchCount(localSource, _decode(args)),
  );
  router.stream(
    _workTypes,
    (_) => queries().watchLibraryWorkTypes(localSource),
  );
  router.stream(
    _items('asset.available', localSource),
    (args) => queries().watchAvailable(
      localSource,
      work: args['workId'] == null ? null : localWorkRef(args['workId']),
      inLibraryOnly: args['library'],
      type: args['type'],
    ),
  );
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
  Future<({LibraryAsset item, String stored, File file})> lookup(
    Params args,
  ) async {
    final row = await container
        .read(appDatabaseProvider)
        .assetDao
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
    return (item: item, stored: row.path!, file: File(path));
  }

  router.binary(_image, (args) async {
    final (:item, :stored, :file) = await lookup(args);
    if (item.type == 'video' && args['thumbnail'] == true) {
      final thumb = await container
          .read(mediaLibraryServiceProvider)
          .videoThumbnail(stored, version: item.resource.version);
      return thumb.readAsBytes();
    }
    if (item.type != 'image') {
      throw StateError('asset.not_image');
    }
    return file.readAsBytes();
  });
  registerPlayback(router, _track, (args) async {
    final media = await lookup(args);
    final mime = media.item.mimeType;
    if ((media.item.type != 'video' && media.item.type != 'audio') ||
        mime == null ||
        mime.isEmpty) {
      throw StateError('asset.not_playable');
    }
    return (file: media.file, mime: mime);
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
  }) => client.watch(_items('asset.page', source), {
    ..._filter(filter),
    'limit': limit,
  });

  @override
  Stream<int> watchCount(SourceRef source, AssetQueryFilter filter) =>
      client.watch(_count, _filter(filter));

  @override
  Stream<Map<String, Set<String>>> watchLibraryWorkTypes(SourceRef source) =>
      client.watch(_workTypes, const {});

  @override
  Stream<List<LibraryAsset>> watchAvailable(
    SourceRef source, {
    WorkRef? work,
    bool inLibraryOnly = false,
    String? type,
  }) => client.watch(_items('asset.available', source), {
    'workId': work?.workId,
    'library': inLibraryOnly,
    'type': type,
  });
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
        'thumbnail': thumbnail,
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
