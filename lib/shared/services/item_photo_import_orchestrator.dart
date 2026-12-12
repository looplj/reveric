// 职责: 将选中的图片导入资产库并追加到图鉴条目的照片集。
// 关联文件:
//   lib/shared/services/item_commands.dart
//   lib/shared/services/image_library_service.dart
//   lib/mobile/widgets/compendium_photos.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/file-access.md
import 'image_library_service.dart';
import 'package:reveric/shared/models/asset_purpose.dart';
import '../models/work_ref.dart';
import 'item_commands.dart';

class ItemPhotoImportOrchestrator {
  Future<void> import({
    required ItemCommands commands,
    required ImageLibraryService library,
    required ItemRef target,
    required List<String> paths,
  }) async {
    final novelId = target.work.workId;
    for (final path in paths) {
      final asset = await library.importFile(
        path,
        novelId: novelId,
        purpose: AssetPurpose.photo,
      );
      await commands.addPhotos(target, [asset.id]);
    }
  }
}
