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
final assetPreviewProvider = Provider.autoDispose
    .family<AsyncValue<AssetPreview>, ({AssetRef asset, WorkRef? work})>((
      ref,
      key,
    ) {
      final current = ref.watch(libraryAssetProvider(key.asset));
      if (current.hasError) {
        return AsyncError(current.error!, current.stackTrace!);
      }
      if (!current.hasValue) {
        return const AsyncLoading();
      }
      final asset = current.requireValue;
      final work = key.work;
      if (asset == null ||
          asset.ref != key.asset ||
          (work != null && !asset.visibleIn(work))) {
        return AsyncError(
          const MediaException(MediaFailure.invalid_media),
          StackTrace.current,
        );
      }
      return ref
          .watch(
            _readProvider((
              resource: asset.resource,
              work: work,
              thumbnail: false,
            )),
          )
          .whenData((media) => (asset: asset, media: media));
    }, dependencies: [libraryAssetProvider, _readProvider]);
