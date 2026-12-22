// 职责: 让交互编辑与批量命令共用调度引用校验和版本保存。
// 关联文件:
//   lib/shared/services/screenplay/staging.dart
//   lib/shared/services/screenplay/staging_edit.dart
//   lib/shared/database/novel_content_daos/screenplay_dao.dart
//   lib/shared/services/director/prop_library.dart
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show listEquals;
import '../../database/novel_content_database.dart';
import '../../database/novel_content_daos/screenplay_dao.dart';
import '../../models/director/document.dart';
import '../director/prop_library.dart';

Set<String> stagingCatalogIds(List<Json> objects) =>
    objects.map((item) => item['catalog_id']).whereType<String>().toSet();

extension StagingPersistence on ScreenplayDao {
  /// 调用方在同一调度的串行队列中已读取当前版本。复用写入的内容和返回的版本。
  Future<VideoStagingRow> saveDirectorChange(
    VideoStagingRow row,
    DirectorDocument current,
    DirectorDocument next,
    String checkpointId,
  ) async {
    if (next.businessContent == current.businessContent) {
      return row;
    }
    final document = next.toJson();
    final objects = (document['objects'] as List).cast<Json>();
    final before = row.document ?? current.toJson();
    final previous = (before['objects'] as List).cast<Json>();
    await validateAssetChanges(objects, previous: previous);
    final catalogIds = stagingCatalogIds(objects)
      ..removeAll(stagingCatalogIds(previous));
    final savedAt = DateTime.now();
    final version = await saveStaging(
      row.id,
      document,
      title: next.title,
      savedAt: savedAt,
      checkpointId: checkpointId,
      previous: row.copyWith(document: Value(before)),
      catalogIds: catalogIds,
    );
    return row.copyWith(
      title: next.title,
      document: Value(document),
      version: version,
      updatedAt: savedAt,
    );
  }

  Future<void> validateAssetChanges(
    List<Json> objects, {
    List<Json> previous = const [],
  }) async {
    bool hasAsset(Json item) =>
        item['asset_id'] != null || item['local_size_m'] != null;
    if (!objects.any(hasAsset)) {
      return;
    }
    final before = {
      for (final item in previous)
        if (hasAsset(item)) item['id']: item,
    };
    final verified = <(String, num, num, num)>{};
    for (final (index, item) in objects.indexed) {
      final old = before[item['id']];
      if (item['asset_id'] != null && old?['asset_id'] != item['asset_id']) {
        throw const DocumentError('asset_id', 'asset_binding_unavailable');
      }
      if (item['local_size_m'] is! List) {
        continue;
      }
      final geometry = item['geometry_key'] as String;
      final size = (item['local_size_m'] as List).cast<num>();
      // 同一实例沿用原引用时允许继续修改或移除缺失模型，新增实例必须重新校验。
      if (old?['geometry_key'] == geometry &&
          listEquals(old?['local_size_m'] as List?, size)) {
        continue;
      }
      if (!verified.add((geometry, size[0], size[1], size[2]))) {
        continue;
      }
      try {
        await DirectorPropLibrary.verify(geometry, size);
      } on LocalPropUnavailable catch (error) {
        if (error.sizeMismatch) {
          throw DocumentError(
            'objects[$index].local_size_m',
            'local_prop_size_mismatch',
          );
        }
        throw DocumentError(
          'objects[$index].geometry_key',
          'local_prop_unavailable',
        );
      }
    }
  }
}
