// 职责: 为共享剪辑工作台接入桌面文件面板、导出对话框和顶栏。
// 关联文件:
//   lib/shared/widgets/editing/host.dart
//   lib/shared/widgets/editing/export_dialog.dart
//   lib/shared/widgets/screenplay/chrome.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/file-access.md

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../../../shared/components/reveric_dialog.dart';
import '../../../shared/database/app_database.dart' show AssetRow;
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/services/editing/service.dart';
import '../../../shared/services/production/ffmpeg_runner.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/editing/host.dart';
import '../../../shared/widgets/screenplay/chrome.dart';

class DesktopEditingPlatform extends EditingPlatform {
  const DesktopEditingPlatform();

  @override
  Future<AssetRow?> pickImportMedia(
    EditingProjects projects,
    MediaCancellation cancellation,
  ) async {
    final file = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(
          label: 'Media',
          extensions: [
            'mp4',
            'mov',
            'mkv',
            'webm',
            'png',
            'jpg',
            'jpeg',
            'webp',
            'wav',
            'mp3',
            'm4a',
            'flac',
            'ogg',
            'aac',
          ],
        ),
      ],
    );
    if (file == null) {
      return null;
    }
    return projects.importMedia(File(file.path), file.name, cancellation);
  }

  @override
  Future<EditingDelivery?> deliverExport(
    BuildContext context,
    File file,
    String name,
    String? srt,
  ) async {
    final location = await getSaveLocation(
      suggestedName: name,
      acceptedTypeGroups: [
        const XTypeGroup(label: 'MP4', extensions: ['mp4']),
      ],
    );
    if (location == null) {
      return null;
    }
    final subtitles = srt == null
        ? null
        : File(p.setExtension(location.path, '.srt'));
    // The native save panel confirms replacement of the MP4 only.
    if (subtitles != null && await subtitles.exists()) {
      if (!context.mounted) {
        return null;
      }
      final accepted = await showConfirmDialog(
        context,
        title: context.t(LocaleKeys.editingOverwriteSubtitles),
        message: context.t(
          LocaleKeys.editingOverwriteSubtitlesDetail,
          namedArgs: {'name': p.basename(subtitles.path)},
        ),
        variant: ConfirmDialogVariant.warning,
      );
      if (!accepted) {
        return null;
      }
    }
    await XFile(file.path, mimeType: 'video/mp4').saveTo(location.path);
    if (subtitles != null) {
      await subtitles.writeAsString(srt!);
    }
    return (path: location.path);
  }

  @override
  Future<EditingDelivery?> deliverProject(
    String name,
    Future<void> Function(Directory directory) write,
    MediaCancellation cancellation,
  ) async {
    final parent = await getDirectoryPath(canCreateDirectories: true);
    if (parent == null || cancellation.cancelled) {
      return null;
    }
    final folder = Directory(
      p.join(parent, '$name-${DateTime.now().microsecondsSinceEpoch}'),
    );
    await write(folder);
    return (path: folder.path);
  }

  @override
  Widget toolbar({
    required Widget leading,
    required List<Widget> trailing,
    required double leadingInset,
    required double trailingInset,
    required double? barHeight,
  }) => ScreenplayRegionToolbar(
    leading: leading,
    trailing: trailing,
    leadingInset: leadingInset,
    trailingInset: trailingInset,
    barHeight: barHeight,
  );

  @override
  Future<void> presentExport(BuildContext context, WidgetBuilder body) =>
      showRevericDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: body,
      );
}
