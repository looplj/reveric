// 职责: 为共享剪辑工作台呈现移动顶栏和弹层，并交接系统文件导入与成片分享。
// 关联文件:
//   lib/shared/widgets/editing/host.dart
//   lib/mobile/widgets/sheet.dart
//   lib/mobile/services/production_media_import.dart
//   lib/mobile/services/share_production_media.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/file-access.md

import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../shared/database/app_database.dart' show AssetRow;
import '../../../shared/services/editing/service.dart';
import '../../../shared/services/production/ffmpeg_runner.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/editing/host.dart';
import '../../services/production_media_import.dart';
import '../../services/share_production_media.dart';
import '../../widgets/sheet.dart';

class MobileEditingPlatform extends EditingPlatform {
  const MobileEditingPlatform();

  @override
  Future<AssetRow?> pickImportMedia(
    EditingProjects projects,
    MediaCancellation cancellation,
  ) => importMobileProductionMedia(
    importFile: projects.importMedia,
    cancellation: cancellation,
  );

  @override
  Future<EditingDelivery?> deliverExport(
    BuildContext context,
    File file,
    String name,
    String? srt,
  ) async {
    final staging = await (await getTemporaryDirectory()).createTemp(
      'reveric_editing_share_',
    );
    try {
      // Share Plus uses the on-disk basename for existing files.
      final shareName = mobileProductionShareName(name);
      final video = await file.copy(p.join(staging.path, shareName));
      final companions = <({String path, String name, String mimeType})>[];
      if (srt != null) {
        final subtitleName = p.setExtension(shareName, '.srt');
        final subtitle = File(p.join(staging.path, subtitleName));
        await subtitle.writeAsString(srt);
        companions.add((
          path: subtitle.path,
          name: subtitleName,
          mimeType: 'application/x-subrip',
        ));
      }
      if (!context.mounted) {
        return null;
      }
      final result = await shareMobileProductionMedia(
        video.path,
        name: shareName,
        mimeType: 'video/mp4',
        companions: companions,
      );
      return result.status == ShareResultStatus.success ? (path: null) : null;
    } finally {
      await staging.delete(recursive: true);
    }
  }

  @override
  Future<EditingDelivery?> deliverProject(
    String name,
    Future<void> Function(Directory directory) write,
    MediaCancellation cancellation,
  ) async {
    final root = await (await getTemporaryDirectory()).createTemp(
      'reveric_project_',
    );
    try {
      final folder = Directory(p.join(root.path, 'project'));
      await write(folder);
      if (cancellation.cancelled) {
        return null;
      }
      final target = p.join(root.path, '$name.zip');
      final zip = ZipFileEncoder()..create(target, level: ZipFileEncoder.store);
      try {
        await zip.addDirectory(
          folder,
          includeDirName: true,
          followLinks: false,
          filter: (_, _) => cancellation.cancelled
              ? ZipFileOperation.cancel
              : ZipFileOperation.include,
          level: ZipFileEncoder.store,
        );
      } finally {
        await zip.close();
      }
      if (cancellation.cancelled) {
        return null;
      }
      final shared = await shareMobileProductionMedia(
        target,
        name: '$name.zip',
        mimeType: 'application/zip',
      );
      return shared.status == ShareResultStatus.success ? (path: null) : null;
    } finally {
      await root.delete(recursive: true);
    }
  }

  @override
  Widget toolbar({
    required Widget leading,
    required List<Widget> trailing,
    required double leadingInset,
    required double trailingInset,
    required double? barHeight,
  }) => Builder(
    builder: (context) {
      final colors = RevericTheme.colorsOf(context);
      return Container(
        height: RevericSizes.touchTargetSize,
        padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.sm),
        decoration: BoxDecoration(
          color: colors.surfaceContainer,
          border: Border(bottom: BorderSide(color: colors.borderSubtle)),
        ),
        child: Row(
          children: [
            Expanded(child: leading),
            ...trailing,
          ],
        ),
      );
    },
  );

  @override
  EditingPanelPresenter get presentPanel => _showPanel;

  Future<void> _showPanel(
    BuildContext context,
    Listenable listenable,
    ({String title, Widget body}) Function(BuildContext) builder,
  ) => showMobileSheet<void>(
    context: context,
    builder: (sheet) => ListenableBuilder(
      listenable: listenable,
      builder: (sheet, _) {
        final panel = builder(sheet);
        return MobileSheetScaffold(
          header: MobileSheetHeader.closable(
            title: panel.title,
            onClose: () => Navigator.maybePop(sheet),
          ),
          expand: true,
          child: panel.body,
        );
      },
    ),
  );

  @override
  Future<void> presentExport(BuildContext context, WidgetBuilder body) =>
      showMobileSheet<void>(
        context: context,
        wide: true,
        isDismissible: false,
        enableDrag: false,
        builder: body,
      );
}
