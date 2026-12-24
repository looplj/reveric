// 职责: 按来源、素材版本和用途托管可释放的读取句柄，预览随素材更新换版。
// 关联文件:
//   lib/shared/providers/production_media.dart
//   lib/shared/services/production/asset_resources.dart
//   lib/shared/widgets/production/asset_thumbnail.dart
//   lib/desktop/features/asset/media_preview.dart
//   lib/mobile/widgets/production_media_preview.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logger/app_logger.dart';
import '../models/production/library_asset.dart';
import '../models/production/media.dart';
import '../models/work_ref.dart';
import '../services/remote_access/work_images.dart';
import 'remote_access_providers.dart';
import '../services/production/asset_resources.dart';
import 'production_media.dart';

final _log = AppLogger.forModule('AssetResources');

final assetResourcesProvider = Provider.autoDispose
    .family<AssetResources, SourceRef>((ref, source) {
      if (source != localSource) {
        return RemoteImageResources(ref.watch(remoteClientProvider(source)));
      }
      return LocalAssetResources(ref.watch(mediaLibraryServiceProvider));
    }, dependencies: const []);

/// 仅在预览音视频时打开回环地址。退出页面后即使 stat 迟到，也要释放刚绑定的端口。
final remotePlaybackUriProvider = FutureProvider.autoDispose
    .family<Uri, ({WorkRef work, AssetResourceRef resource})>((ref, key) async {
      final proxy = await openAssetPlayback(
        ref.watch(remoteClientProvider(key.work.source)),
        key.resource,
        key.work,
      );
      if (!ref.mounted) {
        await proxy.close();
        throw const MediaException(MediaFailure.cancelled);
      }
      ref.onDispose(() => unawaited(proxy.close()));
      return proxy.uri;
    }, retry: (_, _) => null);

typedef AssetFile = ({
  File file,
  AssetResourceRef resource,
  AssetReadHandle handle,
});
typedef AssetPreview = ({LibraryAsset asset, AssetFile media});

typedef _ReadKey = ({AssetResourceRef resource, WorkRef? work, bool thumbnail});

final _readProvider = FutureProvider.autoDispose.family<AssetFile, _ReadKey>(
  (ref, key) async {
    final resource = key.resource;
    final resources = ref.watch(assetResourcesProvider(resource.asset.source));
    final handle = resources.open(
      resource,
      work: key.work,
      thumbnail: key.thumbnail,
    );
    ref.onDispose(() => unawaited(handle.release()));
    try {
      final file = await handle.file;
      return (file: file, resource: resource, handle: handle);
    } catch (error, stack) {
      if (ref.mounted) {
        _log.error(
          'Read asset failed id=${resource.asset.assetId} thumbnail=${key.thumbnail}',
          error: error,
          stackTrace: stack,
        );
      }
      await handle.release();
      rethrow;
    }
  },
  dependencies: [assetResourcesProvider],
  retry: (_, _) => null,
);

/// 已有登记快照时，按版本和作品共享同一读取句柄。
final workAssetFileProvider = Provider.autoDispose
    .family<AsyncValue<AssetFile>, ({WorkRef work, AssetResourceRef resource})>(
      (ref, key) => ref.watch(
        _readProvider((
          resource: key.resource,
          work: key.work,
          thumbnail: false,
        )),
      ),
      dependencies: [_readProvider],
    );

final assetFileProvider = Provider.autoDispose
    .family<AsyncValue<File>, AssetResourceRef>(
      (ref, resource) => ref
          .watch(
            _readProvider((resource: resource, work: null, thumbnail: false)),
          )
          .whenData((media) => media.file),
      dependencies: [_readProvider],
    );

final assetThumbnailProvider = Provider.autoDispose
    .family<AsyncValue<File>, AssetResourceRef>(
      (ref, resource) => ref
          .watch(
            _readProvider((resource: resource, work: null, thumbnail: true)),
          )
          .whenData((media) => media.file),
      dependencies: [_readProvider],
    );

/// 作品预览只能读取当前作品和共享素材，素材库全局预览不限制作品。
AsyncValue<T> _preview<T>(
  Ref ref,
  ({AssetRef asset, WorkRef? work}) key,
  AsyncValue<T> Function(LibraryAsset) open,
) {
  final current = ref.watch(libraryAssetProvider(key.asset));
  if (current.hasError) {
    return AsyncError(current.error!, current.stackTrace!);
  }
  if (!current.hasValue) {
    return const AsyncLoading();
  }
  final asset = current.value;
  final work = key.work;
  if (asset == null ||
      asset.ref != key.asset ||
      (work != null && !asset.visibleIn(work))) {
    return AsyncError(
      const MediaException(MediaFailure.invalid_media),
      StackTrace.current,
    );
  }
  return open(asset);
}

final assetPreviewProvider = Provider.autoDispose
    .family<AsyncValue<AssetPreview>, ({AssetRef asset, WorkRef? work})>(
      (ref, key) => _preview(
        ref,
        key,
        (asset) => ref
            .watch(
              _readProvider((
                resource: asset.resource,
                work: key.work,
                thumbnail: false,
              )),
            )
            .whenData((media) => (asset: asset, media: media)),
      ),
      dependencies: [libraryAssetProvider, _readProvider],
    );

/// 播放器统一接收可打开的地址，文件资源随预览持有，流媒体随订阅释放。
typedef PlayableAsset = ({LibraryAsset asset, String path, AssetFile? media});

final playableAssetProvider = Provider.autoDispose
    .family<AsyncValue<PlayableAsset>, ({AssetRef asset, WorkRef work})>(
      (ref, key) => _preview<PlayableAsset>(ref, key, (asset) {
        final request = (work: key.work, resource: asset.resource);
        if (asset.ref.source != localSource &&
            (asset.type == 'video' || asset.type == 'audio')) {
          return ref
              .watch(remotePlaybackUriProvider(request))
              .whenData(
                (uri) => (asset: asset, path: uri.toString(), media: null),
              );
        }
        return ref
            .watch(workAssetFileProvider(request))
            .whenData(
              (file) => (asset: asset, path: file.file.path, media: file),
            );
      }),
      dependencies: [
        libraryAssetProvider,
        workAssetFileProvider,
        remotePlaybackUriProvider,
      ],
    );
