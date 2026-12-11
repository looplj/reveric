// 职责: 提供 NovelWriteService 的测试构造，删除守卫默认为空操作。
// 关联文件:
//   lib/shared/services/novel_write.dart
//   lib/shared/services/image_library_service.dart

import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/services/image_library_service.dart';
import 'package:reveric/shared/services/novel_write.dart';

/// 测试环境的写服务：删除前后的守卫为空操作。
/// 需要真实导入封面文件的用例必须显式传入 [imageLibraryService]。
NovelWriteService buildNovelWriteService(
  AppDatabase database, {
  ImageLibraryService? imageLibraryService,
  Future<void> Function(String novelId, String databasePath)?
  onBeforeDeleteContentDatabase,
  Future<bool> Function(String novelId, Future<bool> Function() delete)?
  aroundDeleteNovel,
  NovelContentDatabase Function(String path)? contentDatabaseFactory,
  Future<void> Function(NovelContentDatabase database)? seedNovelWorkspace,
  Future<void> Function(
    NovelContentDatabase database,
    int? plannedEpisodeCount,
  )?
  seedScreenplayWorkspace,
  Future<void> Function(NovelContentDatabase database)? closeContentDatabase,
}) {
  return NovelWriteService(
    database,
    imageLibraryService:
        imageLibraryService ??
        ImageLibraryService(
          database,
          () => throw StateError(
            'Tests importing covers must pass imageLibraryService.',
          ),
        ),
    onBeforeDeleteContentDatabase:
        onBeforeDeleteContentDatabase ?? (_, _) async {},
    aroundDeleteNovel: aroundDeleteNovel ?? (_, delete) => delete(),
    contentDatabaseFactory: contentDatabaseFactory,
    seedNovelWorkspace: seedNovelWorkspace,
    seedScreenplayWorkspace: seedScreenplayWorkspace,
    closeContentDatabase: closeContentDatabase,
  );
}
