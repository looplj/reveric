// 职责: 查询特定作品的人物列表、档案和阻止删除的剧本引用。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/providers/character_providers.dart
//   lib/shared/services/character_commands.dart

import '../database/novel_content_database.dart';
import '../models/screenplay.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';

abstract interface class CharacterQueries {
  Stream<List<CharacterProfile>> watchProfiles();
  Future<List<CharacterProfile>> getProfiles();
  Future<CharacterProfile?> getProfile(String characterId);
  Future<List<ScreenplaySceneReference>> screenplayScenes(String characterId);
}

final class LocalCharacterQueries implements CharacterQueries {
  LocalCharacterQueries(WorkRef work, this._content) {
    if (work.source != localSource || work.workId != _content.novelId) {
      throw StateError('character.work_mismatch');
    }
  }

  final NovelContentService _content;

  @override
  Stream<List<CharacterProfile>> watchProfiles() =>
      _content.database.characterProfileDao.watchAll();

  @override
  Future<List<CharacterProfile>> getProfiles() =>
      _content.database.characterProfileDao.getAll();

  @override
  Future<CharacterProfile?> getProfile(String characterId) =>
      _content.database.characterProfileDao.getById(characterId);

  @override
  Future<List<ScreenplaySceneReference>> screenplayScenes(String characterId) =>
      _content.database.screenplayDao.getCharacterSceneReferences(characterId);
}
