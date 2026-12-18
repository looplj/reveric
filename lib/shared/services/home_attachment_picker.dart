// 职责: 首页上传文件选择、类型与大小校验及 Android 缓存副本安全清理。
// 关联文件:
//   lib/shared/services/home_quick_create.dart
//   lib/shared/services/production/media_file.dart
//   lib/shared/widgets/home/start_composer.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
// 遵循的 Rules:
//   .agents/rules/file-access.md
//   .agents/rules/error-handling.md
//   .agents/rules/i18n.md

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../localization/locale_keys.dart';
import '../logger/app_logger.dart';
import 'home_quick_create.dart';

final _log = AppLogger.forModule('HomeAttachmentPicker');

const int homeTextAttachmentMaxBytes = 32 * 1024 * 1024;
const int homeImageAttachmentMaxBytes = 32 * 1024 * 1024;
const int homeVideoAttachmentMaxBytes = 2 * 1024 * 1024 * 1024;
const int homeMaxAttachmentCount = 8;

final RegExp _androidPickerDirectoryName = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

/// 首页一次文件选择的结果：接收的附件列表及（若有）首个被拒文件的提示文案 key。
class HomeAttachmentPickResult {
  const HomeAttachmentPickResult({
    this.accepted = const [],
    this.warningMessageKey,
  });

  final List<HomeStartAttachment> accepted;
  final String? warningMessageKey;
}

XTypeGroup homeUploadTypeGroupForMode(
  HomeCreationMode mode, {
  required String label,
}) {
  final extensions = <String>[];
  final mimeTypes = <String>{};
  final utis = <String>{};
  for (final kind in mode.allowedUploadKinds) {
    extensions.addAll(homeUploadExtensionsForKind(kind));
    mimeTypes.addAll(homeUploadMimeTypesForKind(kind));
    utis.addAll(homeUploadUtisForKind(kind));
  }
  return XTypeGroup(
    label: label,
    extensions: extensions,
    mimeTypes: mimeTypes.toList(),
    uniformTypeIdentifiers: utis.toList(),
  );
}

Future<HomeAttachmentPickResult> pickHomeAttachments({
  required HomeCreationMode mode,
  required List<HomeStartAttachment> existing,
  required String pickerLabel,
}) async {
  final platform = defaultTargetPlatform;
  _log.info('stage=select platform=$platform mode=${mode.name} result=started');
  final List<XFile> selected;
  try {
    selected = await openFiles(
      acceptedTypeGroups: [
        homeUploadTypeGroupForMode(mode, label: pickerLabel),
      ],
    );
  } catch (error, stackTrace) {
    _log.error(
      'stage=select platform=$platform mode=${mode.name} result=failed',
      error: error,
      stackTrace: stackTrace,
    );
    return const HomeAttachmentPickResult(
      warningMessageKey: LocaleKeys.aiAttachmentPickerFailed,
    );
  }
  if (selected.isEmpty) {
    _log.info(
      'stage=select platform=$platform mode=${mode.name} result=cancelled',
    );
    return const HomeAttachmentPickResult();
  }

  final androidCache = platform == TargetPlatform.android
      ? await getApplicationCacheDirectory()
      : null;

  final accepted = <HomeStartAttachment>[];
  final existingPaths = {
    for (final item in existing)
      if (item.file.path.isNotEmpty) item.file.path,
  };
  var totalCount = existing.length;
  String? warningKey;

  Future<void> rejectFile(XFile file, bool owned, String messageKey) async {
    warningKey ??= messageKey;
    if (owned && androidCache != null) {
      await _deleteAndroidPickerCopy(File(file.path), androidCache);
    }
  }

  for (final file in selected) {
    final owned =
        androidCache != null &&
        file.path.isNotEmpty &&
        p.isWithin(androidCache.path, file.path);
    final displayName = file.name.trim().isNotEmpty
        ? file.name.trim()
        : p.basename(file.path);
    final kind = homeUploadKindForName(displayName);

    if (kind == null || !mode.allowedUploadKinds.contains(kind)) {
      await rejectFile(file, owned, LocaleKeys.aiAttachmentUnsupported);
      continue;
    }
    if (file.path.isNotEmpty && existingPaths.contains(file.path)) {
      continue;
    }
    if (totalCount >= homeMaxAttachmentCount) {
      await rejectFile(file, owned, LocaleKeys.aiAttachmentTooMany);
      continue;
    }

    final int byteLength;
    try {
      byteLength = await file.length();
    } catch (error, stackTrace) {
      _log.error(
        'stage=read platform=$platform kind=${kind.name} result=failed',
        error: error,
        stackTrace: stackTrace,
      );
      await rejectFile(file, owned, LocaleKeys.aiAttachmentReadFailed);
      continue;
    }
    if (byteLength <= 0) {
      await rejectFile(file, owned, LocaleKeys.aiAttachmentEmpty);
      continue;
    }
    final maxBytes = switch (kind) {
      HomeUploadKind.text => homeTextAttachmentMaxBytes,
      HomeUploadKind.image => homeImageAttachmentMaxBytes,
      HomeUploadKind.video => homeVideoAttachmentMaxBytes,
    };
    if (byteLength > maxBytes) {
      await rejectFile(file, owned, LocaleKeys.aiAttachmentTooLarge);
      continue;
    }

    accepted.add(
      HomeStartAttachment(
        file: file,
        name: displayName,
        kind: kind,
        ownedCacheCopy: owned,
      ),
    );
    if (file.path.isNotEmpty) {
      existingPaths.add(file.path);
    }
    totalCount++;
  }

  _log.info(
    'stage=select platform=$platform mode=${mode.name} '
    'selected=${selected.length} accepted=${accepted.length} '
    'warning=${warningKey ?? "none"}',
  );
  return HomeAttachmentPickResult(
    accepted: accepted,
    warningMessageKey: warningKey,
  );
}

/// 仅删除本次 Android 选择器复制到 App cache 下的临时副本；普通用户文件绝不删除。
Future<void> disposeHomeAttachments(
  Iterable<HomeStartAttachment> attachments,
) async {
  final owned = attachments
      .where((item) => item.ownedCacheCopy && item.file.path.isNotEmpty)
      .toList();
  if (owned.isEmpty || defaultTargetPlatform != TargetPlatform.android) {
    return;
  }
  final cache = await getApplicationCacheDirectory();
  for (final item in owned) {
    await _deleteAndroidPickerCopy(File(item.file.path), cache);
  }
}

Future<void> _deleteAndroidPickerCopy(File picked, Directory cache) async {
  if (!p.isWithin(cache.path, picked.path)) {
    return;
  }
  try {
    if (await picked.exists()) {
      await picked.delete();
      _log.info('stage=cleanup result=removed files=1');
    }
    final directory = picked.parent;
    if (p.equals(directory.parent.path, cache.path) &&
        _androidPickerDirectoryName.hasMatch(p.basename(directory.path)) &&
        await FileSystemEntity.type(directory.path, followLinks: false) ==
            FileSystemEntityType.directory &&
        await directory.list(followLinks: false).isEmpty) {
      await directory.delete();
    }
  } on FileSystemException catch (error, stackTrace) {
    _log.error(
      'stage=cleanup result=failed',
      error: FileSystemException(error.message, null, error.osError),
      stackTrace: stackTrace,
    );
  }
}
