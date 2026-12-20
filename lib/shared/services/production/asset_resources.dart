// 职责: 按来源和版本打开素材或首帧缩略图，持有本设备可读的文件直到最后一个使用者释放。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/production/asset_queries.dart
//   lib/shared/services/production/library_service.dart
//   lib/shared/providers/asset_resources.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md

import 'dart:io';

import '../../models/production/media.dart';
import '../../models/work_ref.dart';
import '../../utils/storage_paths.dart';
import 'asset_queries.dart';
import 'ffmpeg_runner.dart';
import 'library_service.dart';
import 'media_file.dart';

abstract interface class AssetResources {
  /// 同步返回句柄，以便在文件还未就绪时就能取消读取或缩略图抽取。
  AssetReadHandle open(
    AssetResourceRef resource, {
    WorkRef? work,
    bool thumbnail = false,
  });
}

/// [file] 是当前设备上的只读文件。播放、复制、分享可以在界面销毁后继续持有它。
final class AssetReadHandle {
  AssetReadHandle(this.file, {required this._release});

  final Future<File> file;
  final Future<void> Function() _release;
  int _users = 1;
  bool _closed = false;

  /// 每次保留返回一次性的释放动作，播放器须等原生解码器关闭后再调用。
  Future<void> Function() retain() {
    if (_closed) {
      throw StateError('asset.resource_closed');
    }
    _users++;
    var released = false;
    return () async {
      if (!released) {
        released = true;
        await _drop();
      }
    };
  }

  Future<void> release() async {
    if (!_closed) {
      _closed = true;
      await _drop();
    }
  }

  Future<void> _drop() async {
    if (--_users == 0) {
      await _release();
    }
  }
}

final class LocalAssetResources implements AssetResources {
  const LocalAssetResources(this._library, {this.source = localSource});

  final MediaLibraryService _library;
  final SourceRef source;

  @override
  AssetReadHandle open(
    AssetResourceRef resource, {
    WorkRef? work,
    bool thumbnail = false,
  }) {
    if (resource.asset.source != source ||
        (work != null && work.source != source)) {
      throw StateError('asset.source_mismatch');
    }
    final token = MediaCancellation();
    return AssetReadHandle(
      _read(resource, work, thumbnail, token),
      release: token.cancel,
    );
  }

  Future<File> _read(
    AssetResourceRef resource,
    WorkRef? work,
    bool thumbnail,
    MediaCancellation token,
  ) async {
    final row = await _library.database.assetDao.getAsset(
      resource.asset.assetId,
    );
    if (row == null || row.path == null) {
      throw const MediaException(MediaFailure.invalid_media);
    }
    final current = libraryAssetFromRow(row, source);
    if (current.resource != resource ||
        (work != null && !current.visibleIn(work))) {
      throw const MediaException(MediaFailure.invalid_media);
    }
    if (token.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    final file = File(_library.resolve(row));
    await RevericPaths.requireNoLinks(_library.root, file.path);
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file ||
        stat.size == 0 ||
        (work != null && productionMediaFormat(file.path)?.$1 != row.type)) {
      throw const MediaException(MediaFailure.invalid_media);
    }
    if (token.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    if (thumbnail && row.type == 'video') {
      return _library.videoThumbnail(
        row.path!,
        cancellation: token,
        version: resource.version,
      );
    }
    return file;
  }
}
