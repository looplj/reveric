// 职责: 用移动端底部面板选择导演台导出类型并查看、分享成片。
// 关联文件:
//   lib/shared/widgets/screenplay/director_export.dart
//   lib/mobile/widgets/production_media_preview.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/file-access.md

import 'package:material_ui/material_ui.dart';

import '../../../shared/database/app_database.dart' show AssetRow;
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/director/strings.dart';
import '../../../shared/widgets/screenplay/director_export.dart';
import '../../services/share_production_media.dart';
import '../../widgets/production_media_preview.dart';
import '../../widgets/sheet.dart';

class MobileDirectorExport implements DirectorExportPresentation {
  const MobileDirectorExport();

  @override
  Future<bool?> chooseStill(BuildContext context) => showMobileSheet<bool>(
    context: context,
    builder: (sheet) => MobileSheetScaffold(
      header: MobileSheetHeader(title: tr(sheet, 'export')),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const RevericIcon(RevericIcons.image_outlined),
              title: Text(tr(sheet, 'export_still')),
              onTap: () => Navigator.of(sheet).pop(true),
            ),
            ListTile(
              leading: const RevericIcon(RevericIcons.movie_outlined),
              title: Text(tr(sheet, 'export_video')),
              onTap: () => Navigator.of(sheet).pop(false),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Future<void> showExport(
    BuildContext context,
    String title,
    WidgetBuilder body,
  ) => showMobileSheet<void>(
    context: context,
    wide: true,
    isDismissible: false,
    enableDrag: false,
    builder: (sheet) => MobileSheetScaffold(
      header: MobileSheetHeader(title: title),
      expand: true,
      child: Builder(builder: body),
    ),
  );

  @override
  Widget videoPreview(String path) => MobileProductionPlayer(
    source: (path: path, type: 'video', startAt: Duration.zero),
  );

  @override
  Future<void> share(String path, AssetRow asset) {
    final still = asset.type == 'image';
    return shareMobileProductionMedia(
      path,
      name: '${asset.name}.${still ? "png" : "mp4"}',
      mimeType: still ? 'image/png' : 'video/mp4',
    );
  }
}
