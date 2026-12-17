// 职责: 按作品、分集和场次读取剧本正文、出场统计及场次引用。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/providers/screenplay_scene_providers.dart
//   lib/shared/database/novel_content_daos/screenplay_dao.dart
//   lib/shared/services/screenplay_service.dart

import '../database/novel_content_database.dart';
import '../models/screenplay.dart';
import '../models/screenplay_document.dart';
import '../models/screenplay_element.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';

abstract interface class ScreenplaySceneQueries {
  Future<ScreenplaySceneRecord?> getScene(SceneRef target);
  Future<int> getSceneNumber(SceneRef target);
  Future<List<ScreenplaySceneRecord>> getSceneRows(EpisodeRef target);
  Future<List<ScreenplaySceneCharacterRow>> getSceneCharacters(SceneRef target);
  Future<List<ScreenplaySceneElementRow>> getElementRows(SceneRef target);
  Future<List<ScreenplayElement>> getDocumentElements(EpisodeRef target);
  Future<List<ScreenplaySceneReference>> getCharacterSceneReferences(
    WorkRef work,
    String characterId,
  );
  Future<List<ScreenplaySceneReference>> getLocationSceneReferences(
    WorkRef work,
    String locationId,
  );
  Stream<List<ScreenplaySceneSummary>> watchScenes(EpisodeRef target);
  Stream<Map<String, List<ScreenplaySceneSummary>>> watchScenesOfScreenplay(
    ScreenplayRef target,
  );
  Stream<List<ScreenplayAppearanceMatrixRow>> watchAppearanceMatrix(
    EpisodeRef target,
  );
  Stream<List<ScreenplayElement>> watchElements(SceneRef target);
  Stream<List<EpisodeScriptScenePreview>> watchEpisodeScriptPreview(
    EpisodeRef target,
  );
  Stream<ScreenplayDocument> watchDocument(EpisodeRef target);
  Future<ScreenplayDocument> readDocument(
    EpisodeRef target, {
    Set<String>? sceneIds,
  });
}

final class LocalScreenplaySceneQueries implements ScreenplaySceneQueries {
  const LocalScreenplaySceneQueries(this._content);

  final NovelContentService _content;

  NovelContentService _checked(WorkRef work) {
    if (work.source != localSource || work.workId != _content.novelId) {
      throw StateError('screenplay.work_mismatch');
    }
    return _content;
  }

  @override
  Future<ScreenplaySceneRecord?> getScene(SceneRef target) =>
      _checked(target.work).database.screenplayDao.getScene(target.sceneId);

  @override
  Future<int> getSceneNumber(SceneRef target) {
    final db = _checked(target.work).database;
    return db.transaction(() async {
      final scene = await db.screenplayDao.getScene(target.sceneId);
      if (scene == null) {
        throw const ScreenplayServiceException(
          'invalid_scene_ref',
          'Scene not found.',
        );
      }
      return db.screenplayDao.getSceneNumber(scene);
    });
  }

  @override
  Future<List<ScreenplaySceneRecord>> getSceneRows(EpisodeRef target) =>
      _checked(
        target.work,
      ).database.screenplayDao.getSceneRows(target.episodeId);

  @override
  Future<List<ScreenplaySceneCharacterRow>> getSceneCharacters(
    SceneRef target,
  ) => _checked(
    target.work,
  ).database.screenplayDao.getSceneCharacters(target.sceneId);

  @override
  Future<List<ScreenplaySceneElementRow>> getElementRows(SceneRef target) =>
      _checked(
        target.work,
      ).database.screenplayDao.getElementRows(target.sceneId);

  @override
  Future<List<ScreenplayElement>> getDocumentElements(EpisodeRef target) =>
      _checked(
        target.work,
      ).database.screenplayDao.getDocumentElements(target.episodeId);

  @override
  Future<List<ScreenplaySceneReference>> getCharacterSceneReferences(
    WorkRef work,
    String characterId,
  ) => _checked(
    work,
  ).database.screenplayDao.getCharacterSceneReferences(characterId);

  @override
  Future<List<ScreenplaySceneReference>> getLocationSceneReferences(
    WorkRef work,
    String locationId,
  ) => _checked(
    work,
  ).database.screenplayDao.getLocationSceneReferences(locationId);

  @override
  Stream<List<ScreenplaySceneSummary>> watchScenes(EpisodeRef target) =>
      _checked(
        target.work,
      ).database.screenplayDao.watchScenes(target.episodeId);

  @override
  Stream<Map<String, List<ScreenplaySceneSummary>>> watchScenesOfScreenplay(
    ScreenplayRef target,
  ) => _checked(
    target.work,
  ).database.screenplayDao.watchScenesOfScreenplay(target.screenplayId);

  @override
  Stream<List<ScreenplayAppearanceMatrixRow>> watchAppearanceMatrix(
    EpisodeRef target,
  ) => _checked(
    target.work,
  ).database.screenplayDao.watchAppearanceMatrix(target.episodeId);

  @override
  Stream<List<ScreenplayElement>> watchElements(SceneRef target) => _checked(
    target.work,
  ).database.screenplayDao.watchElements(target.sceneId);

  @override
  Stream<List<EpisodeScriptScenePreview>> watchEpisodeScriptPreview(
    EpisodeRef target,
  ) => _checked(
    target.work,
  ).database.screenplayDao.watchEpisodeScriptPreview(target.episodeId);

  @override
  Stream<ScreenplayDocument> watchDocument(EpisodeRef target) =>
      _checked(target.work).screenplayService.watchDocument(target.episodeId);

  @override
  Future<ScreenplayDocument> readDocument(
    EpisodeRef target, {
    Set<String>? sceneIds,
  }) => _checked(target.work).screenplayService.readDocument(
    target.episodeId,
    sceneIds: sceneIds == null ? null : Set.unmodifiable(sceneIds),
  );
}
