// 职责: 定义按作品隔离的人物建档、部分更新、照片与删除操作。
// 关联文件:
//   lib/shared/providers/character_providers.dart
//   lib/shared/models/character_patch.dart
//   lib/shared/services/novel_content.dart

import '../database/novel_content_database.dart';
import '../models/character_patch.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';
import 'working_overlay.dart';

typedef CharacterEditSource = ({
  String? sessionId,
  String? turnId,
  String toolName,
});

abstract interface class CharacterCommands {
  Future<String> createCharacterProfile({
    String? defaultName,
    String? name,
    String role = characterRoleSupporting,
    String gender = characterGenderUnknown,
    List<String> aliases = const [],
    List<String> tags = const [],
    String identity = '',
    String age = '未知',
    String motivation = '',
    String arc = '',
    String biography = '',
    String appearance = '',
    String personality = '',
    String description = '',
    List<CharacterBehaviorTag> behaviorTags = const [],
    String currentState = '',
    String? firstAppearChapterId,
  });
  Future<void> updateCharacterProfile({
    required String entryId,
    required CharacterPatch patch,
  });
  Future<List<WorkingChange>> saveChanges(
    CharacterRef target,
    CharacterPatch patch, {
    CharacterEditSource? agent,
  });
  Future<void> deleteCharacterProfile(String characterId);
  Future<String> saveCharacterImage({
    required String sourcePath,
    required String kind,
  });
  Future<void> addCharacterPhotos(String id, List<String> assetIds);
  Future<void> removeCharacterPhoto(String id, String assetId);
  Future<List<SubjectPhoto>> renameCharacterPhoto({
    required String id,
    required String assetId,
    required String name,
  });
}

final class LocalCharacterCommands implements CharacterCommands {
  LocalCharacterCommands(this._work, this._content, this._overlay) {
    if (_work.source != localSource || _work.workId != _content.novelId) {
      throw StateError('character.work_mismatch');
    }
  }

  final WorkRef _work;
  final NovelContentService _content;
  final WorkingOverlayService _overlay;

  @override
  Future<List<WorkingChange>> saveChanges(
    CharacterRef target,
    CharacterPatch patch, {
    CharacterEditSource? agent,
  }) {
    if (target.work != _work) {
      throw StateError('character.work_mismatch');
    }
    return _overlay.saveCharacterChanges(
      target.characterId,
      patch,
      agent: agent,
    );
  }

  @override
  Future<String> createCharacterProfile({
    String? defaultName,
    String? name,
    String role = characterRoleSupporting,
    String gender = characterGenderUnknown,
    List<String> aliases = const [],
    List<String> tags = const [],
    String identity = '',
    String age = '未知',
    String motivation = '',
    String arc = '',
    String biography = '',
    String appearance = '',
    String personality = '',
    String description = '',
    List<CharacterBehaviorTag> behaviorTags = const [],
    String currentState = '',
    String? firstAppearChapterId,
  }) => _content.createCharacterProfile(
    defaultName: defaultName,
    name: name,
    role: role,
    gender: gender,
    aliases: aliases,
    tags: tags,
    identity: identity,
    age: age,
    motivation: motivation,
    arc: arc,
    biography: biography,
    appearance: appearance,
    personality: personality,
    description: description,
    behaviorTags: behaviorTags,
    currentState: currentState,
    firstAppearChapterId: firstAppearChapterId,
  );

  @override
  Future<void> updateCharacterProfile({
    required String entryId,
    required CharacterPatch patch,
  }) => _content.updateCharacterProfile(entryId: entryId, patch: patch);

  @override
  Future<void> deleteCharacterProfile(String characterId) =>
      _content.deleteCharacterProfile(characterId);

  @override
  Future<String> saveCharacterImage({
    required String sourcePath,
    required String kind,
  }) => _content.saveCharacterImage(sourcePath: sourcePath, kind: kind);

  @override
  Future<void> addCharacterPhotos(String id, List<String> assetIds) =>
      _content.addCharacterPhotos(id, assetIds);

  @override
  Future<void> removeCharacterPhoto(String id, String assetId) =>
      _content.removeCharacterPhoto(id, assetId);

  @override
  Future<List<SubjectPhoto>> renameCharacterPhoto({
    required String id,
    required String assetId,
    required String name,
  }) => _content.renameCharacterPhoto(id: id, assetId: assetId, name: name);
}
