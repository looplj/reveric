// 职责: 逐张导入地点照片，保留成功项并一次性挂到发起操作的地点。
// 关联文件:
//   lib/shared/services/map_commands.dart
//   lib/shared/services/image_library_service.dart
//   lib/shared/widgets/map/location_photos.dart
import '../logger/app_logger.dart';
import '../models/asset_purpose.dart';
import '../models/work_ref.dart';
import 'image_library_service.dart';
import 'map_commands.dart';
import 'map_queries.dart';

final _log = AppLogger.forModule('LocationPhotoImport');

class LocationPhotoImportOrchestrator {
  Future<int> import({
    required MapQueries queries,
    required MapCommands commands,
    required ImageLibraryService library,
    required LocationRef target,
    required List<String> paths,
  }) async {
    if (target.work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    // 选择器返回前地点可能已删除。入库前检查一次，挂接时由命令在事务内再检查。
    if (await queries.getLocationById(target) == null) {
      throw StateError('location.unavailable');
    }
    _log.info(
      'Importing location photos location=${target.locationId} count=${paths.length}',
    );
    final imported = <String>[];
    for (final path in paths) {
      try {
        final asset = await library.importFile(
          path,
          novelId: target.work.workId,
          purpose: AssetPurpose.photo,
        );
        imported.add(asset.id);
      } catch (error, stackTrace) {
        _log.error(
          'Location photo import failed location=${target.locationId}',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    if (imported.isNotEmpty) {
      await commands.addPhotos(target, imported);
    }
    _log.info(
      'Location photos imported location=${target.locationId} '
      'success=${imported.length} failed=${paths.length - imported.length}',
    );
    return imported.length;
  }
}
