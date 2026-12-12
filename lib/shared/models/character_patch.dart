// 职责: 指定一次人物修改实际涉及的字段，区分未提供与显式清空。
// 关联文件:
//   lib/shared/services/character_commands.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/services/working_overlay.dart

import 'dart:convert';

import 'package:collection/collection.dart';

import '../database/novel_content_database.dart' show CharacterProfile;
import 'character_behavior_tag.dart';
import 'optional.dart';
import 'subject_photo.dart';

/// 编辑器自己的文本与标签基线，不包含即时写入的图片和首次出场章节。
typedef CharacterDraft = ({
  String name,
  String role,
  String gender,
  List<String> aliases,
  List<String> tags,
  String identity,
  String age,
  String motivation,
  String arc,
  String biography,
  String appearance,
  String personality,
  String description,
  List<CharacterBehaviorTag> behaviorTags,
  String currentState,
});

CharacterDraft characterDraft(CharacterProfile profile) => (
  name: profile.name,
  role: profile.role,
  gender: profile.gender,
  aliases: profile.aliases,
  tags: profile.tags,
  identity: profile.identity,
  age: profile.age,
  motivation: profile.motivation,
  arc: profile.arc,
  biography: profile.biography,
  appearance: profile.appearance,
  personality: profile.personality,
  description: profile.description,
  behaviorTags: profile.behaviorTags,
  currentState: profile.currentState,
);

final class CharacterPatch {
  const CharacterPatch({
    this.name = const Optional.absent(),
    this.role = const Optional.absent(),
    this.gender = const Optional.absent(),
    this.aliases = const Optional.absent(),
    this.tags = const Optional.absent(),
    this.identity = const Optional.absent(),
    this.age = const Optional.absent(),
    this.motivation = const Optional.absent(),
    this.arc = const Optional.absent(),
    this.biography = const Optional.absent(),
    this.appearance = const Optional.absent(),
    this.personality = const Optional.absent(),
    this.description = const Optional.absent(),
    this.behaviorTags = const Optional.absent(),
    this.currentState = const Optional.absent(),
    this.avatarAssetId = const Optional.absent(),
    this.photos = const Optional.absent(),
    this.firstAppearChapterId = const Optional.absent(),
  });

  final Optional<String> name;
  final Optional<String> role;
  final Optional<String> gender;
  final Optional<List<String>> aliases;
  final Optional<List<String>> tags;
  final Optional<String> identity;
  final Optional<String> age;
  final Optional<String> motivation;
  final Optional<String> arc;
  final Optional<String> biography;
  final Optional<String> appearance;
  final Optional<String> personality;
  final Optional<String> description;
  final Optional<List<CharacterBehaviorTag>> behaviorTags;
  final Optional<String> currentState;
  final Optional<String?> avatarAssetId;
  final Optional<List<SubjectPhoto>?> photos;
  final Optional<String?> firstAppearChapterId;

  factory CharacterPatch.between(CharacterDraft before, CharacterDraft after) {
    Optional<T> change<T>(T a, T b) =>
        const DeepCollectionEquality().equals(a, b)
        ? Optional<T>.absent()
        : Optional<T>.present(b);
    return CharacterPatch(
      name: change(before.name, after.name),
      role: change(before.role, after.role),
      gender: change(before.gender, after.gender),
      aliases: change(before.aliases, after.aliases),
      tags: change(before.tags, after.tags),
      identity: change(before.identity, after.identity),
      age: change(before.age, after.age),
      motivation: change(before.motivation, after.motivation),
      arc: change(before.arc, after.arc),
      biography: change(before.biography, after.biography),
      appearance: change(before.appearance, after.appearance),
      personality: change(before.personality, after.personality),
      description: change(before.description, after.description),
      behaviorTags: change(before.behaviorTags, after.behaviorTags),
      currentState: change(before.currentState, after.currentState),
    );
  }

  /// 审阅记录使用既有字段名和文本格式。筛选标签、头像不进入历史。
  Map<String, String> get historyFields => {
    if (name case Present(:final value)) 'name': value,
    if (role case Present(:final value)) 'role': value,
    if (gender case Present(:final value)) 'gender': value,
    if (aliases case Present(:final value)) 'aliases': jsonEncode(value),
    if (identity case Present(:final value)) 'identity': value,
    if (age case Present(:final value)) 'age': value,
    if (motivation case Present(:final value)) 'motivation': value,
    if (arc case Present(:final value)) 'arc': value,
    if (biography case Present(:final value)) 'biography': value,
    if (appearance case Present(:final value)) 'appearance': value,
    if (personality case Present(:final value)) 'personality': value,
    if (description case Present(:final value)) 'description': value,
    if (behaviorTags case Present(:final value))
      'behavior_tags': jsonEncode(value.map((tag) => tag.toJson()).toList()),
    if (currentState case Present(:final value)) 'current_state': value,
    if (firstAppearChapterId case Present(:final value))
      'first_appear_chapter_id': value ?? '',
    if (photos case Present(:final value))
      'photos': jsonEncode([
        for (final photo in value ?? const <SubjectPhoto>[]) photo.toJson(),
      ]),
  };
}
