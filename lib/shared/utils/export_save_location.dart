// 职责: 为桌面文件导出选择保存位置，确保 Windows 保存面板有可选的文件类型。
// 关联文件:
//   lib/desktop/features/production/platform.dart
//   lib/desktop/features/asset/asset_library_view.dart
//   lib/shared/services/director/storage.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

Future<FileSaveLocation?> getExportSaveLocation({
  required String suggestedName,
}) {
  if (defaultTargetPlatform != TargetPlatform.windows) {
    return getSaveLocation(suggestedName: suggestedName);
  }

  // 即使未设筛选器，Windows 也可能返回索引 0，导致 file_selector_windows
  // 在确认保存时访问空列表。没有可用扩展名时显式提供所有文件类型。
  final suffix = p.extension(suggestedName);
  final extension = suffix.isEmpty ? '' : suffix.substring(1).toLowerCase();
  final group = RegExp(r'^[a-z0-9]+$').hasMatch(extension)
      ? XTypeGroup(label: extension.toUpperCase(), extensions: [extension])
      : const XTypeGroup(label: '*.*');
  return getSaveLocation(
    suggestedName: suggestedName,
    acceptedTypeGroups: [group],
  );
}
