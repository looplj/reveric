// 职责: 从移动端文件选择器导入制片素材，并清理 Android 选择器的缓存副本。
// 关联文件:
//   lib/mobile/features/production/workspace_page.dart
//   lib/mobile/features/editing/page.dart
//   lib/shared/services/production/library_service.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md
//   .agents/rules/error-handling.md

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../shared/database/app_database.dart' show AssetRow;
import '../../shared/logger/app_logger.dart';
import '../../shared/models/asset_purpose.dart';
import '../../shared/services/production/ffmpeg_runner.dart';
import '../../shared/services/production/library_service.dart';
import '../../shared/services/production/media_file.dart';

final _log = AppLogger.forModule('MobileProductionMediaImport');
final _pickerDirectoryName = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-3[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

Future<AssetRow?> importMobileProductionMedia({
  required MediaLibraryService library,
  required String novelId,
  required AssetPurpose purpose,
  required MediaCancellation cancellation,
}) => withMobileProductionMedia(
  extensions: productionMediaFormats.keys
      .map((extension) => extension.substring(1))
      .toList(),
  use: (files) async {
    if (files.isEmpty || cancellation.cancelled) {
      return null;
    }
    final picked = files.single;
    final asset = await library.importFile(
      picked.file,
      name: picked.name,
      novelId: novelId,
      purpose: purpose,
      addToLibrary: true,
      cancellation: cancellation,
    );
    _log.info('stage=commit result=imported files=1 type=${asset.type}');
    return asset;
  },
);

Future<T> withMobileProductionMedia<T>({
  required List<String> extensions,
  required Future<T> Function(List<({File file, String name})>) use,
  String? label,
  bool multiple = false,
}) async {
  _log.info('stage=select platform=${Platform.operatingSystem} result=started');
  final formats = extensions
      .map((ext) => productionMediaFormats['.$ext'])
      .nonNulls;
  final groups = [
    XTypeGroup(
      label: label,
      extensions: extensions,
      mimeTypes: formats.map((format) => format.$2).toSet().toList(),
      uniformTypeIdentifiers: {
        for (final format in formats)
          switch (format.$1) {
            'image' => 'public.image',
            'video' => 'public.movie',
            _ => 'public.audio',
          },
      }.toList(),
    ),
  ];
  final List<XFile> selected;
  if (multiple) {
    selected = await openFiles(acceptedTypeGroups: groups);
  } else {
    final file = await openFile(acceptedTypeGroups: groups);
    selected = [?file];
  }
  if (selected.isEmpty) {
    _log.info('stage=select result=cancelled');
    return use(const []);
  }
  // Android 的 file_selector 先把选中的 URI 复制到 App cache。
  final cache = defaultTargetPlatform == TargetPlatform.android
      ? await getApplicationCacheDirectory()
      : null;
  final files = [
    for (final file in selected) (file: File(file.path), name: file.name),
  ];
  final owned = cache == null
      ? const <String>{}
      : {
          for (final item in files)
            if (p.isWithin(cache.path, item.file.path)) item.file.path,
        };
  try {
    if (cache != null && files.any((item) => !owned.contains(item.file.path))) {
      throw StateError('Media picker did not return a cached file');
    }
    _log.info(
      'stage=select result=selected files=${files.length} cached=${cache != null}',
    );
    return await use(files);
  } finally {
    if (cache != null) {
      for (final path in owned) {
        await _deletePickerCopy(File(path), cache);
      }
    }
  }
}

Future<void> _deletePickerCopy(File picked, Directory cache) async {
  try {
    await picked.delete();
    _log.info('stage=cleanup result=removed files=1');
    // file_selector_android derives a UUID v3 directory from the selected URI.
    final directory = picked.parent;
    if (p.equals(directory.parent.path, cache.path) &&
        _pickerDirectoryName.hasMatch(p.basename(directory.path)) &&
        await FileSystemEntity.type(directory.path, followLinks: false) ==
            FileSystemEntityType.directory &&
        await directory.list(followLinks: false).isEmpty) {
      // A concurrent picker can still add a file after the empty check.
      await directory.delete();
    }
  } on FileSystemException catch (error, stack) {
    _log.error(
      'stage=cleanup result=failed',
      error: FileSystemException(error.message, null, error.osError),
      stackTrace: stack,
    );
  }
}
