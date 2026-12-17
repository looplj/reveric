// 职责: 校验关系操作的来源和作品身份，区分记录变化、纠正字段及删除误录。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/entity_relations_service.dart
//   lib/shared/providers/relation_providers.dart

import '../database/novel_content_database.dart';
import '../models/optional.dart';
import '../models/work_ref.dart';
import 'entity_relations_service.dart';
import 'novel_content.dart';

abstract interface class RelationCommands {
  Future<String> createRelation(
    WorkRef work, {
    required String sourceType,
    required String sourceId,
    required String targetType,
    required String targetId,
    required String relationType,
    String? chapterId,
    String? sceneId,
    required String proof,
    String status = 'active',
    Map<String, dynamic>? properties,
  });
  Future<RelationMutationResult> recordChange(
    RelationRef target, {
    Optional<String> relationType = const Optional.absent(),
    Optional<String> status = const Optional.absent(),
    required String proof,
    required String reason,
    String? chapterId,
    String? sceneId,
    bool preview = false,
    EntityRelation? expected,
  });
  Future<RelationMutationResult> correctCurrentFields(
    RelationRef target, {
    Optional<String> relationType = const Optional.absent(),
    Optional<String> status = const Optional.absent(),
    Optional<String> proof = const Optional.absent(),
    Optional<String?> chapterId = const Optional.absent(),
    Optional<String?> sceneId = const Optional.absent(),
    required EntityRelation expected,
  });
  Future<RelationMutationResult> editCurrentField(
    RelationRef target, {
    required String field,
    required String oldText,
    required String newText,
    bool replaceAll = false,
    bool preview = false,
  });
  Future<RelationMutationResult> removeChange(
    RelationRef target, {
    required String snapshotId,
    EntityRelation? expected,
    bool force = false,
  });
  Future<void> deleteRelation(RelationRef target);
}

final class LocalRelationCommands implements RelationCommands {
  const LocalRelationCommands(this._content);

  final NovelContentService _content;

  EntityRelationsService _checked(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _content.novelId) {
      throw StateError('relation.work_mismatch');
    }
    return _content.entityRelationsService;
  }

  @override
  Future<String> createRelation(
    WorkRef work, {
    required String sourceType,
    required String sourceId,
    required String targetType,
    required String targetId,
    required String relationType,
    String? chapterId,
    String? sceneId,
    required String proof,
    String status = 'active',
    Map<String, dynamic>? properties,
  }) => _checked(work).createRelation(
    sourceType: sourceType,
    sourceId: sourceId,
    targetType: targetType,
    targetId: targetId,
    relationType: relationType,
    chapterId: chapterId,
    sceneId: sceneId,
    proof: proof,
    status: status,
    properties: properties == null ? null : Map.unmodifiable(properties),
  );

  @override
  Future<RelationMutationResult> recordChange(
    RelationRef target, {
    Optional<String> relationType = const Optional.absent(),
    Optional<String> status = const Optional.absent(),
    required String proof,
    required String reason,
    String? chapterId,
    String? sceneId,
    bool preview = false,
    EntityRelation? expected,
  }) => _checked(target.work).recordChange(
    id: target.relationId,
    relationType: relationType,
    status: status,
    proof: proof,
    reason: reason,
    chapterId: chapterId,
    sceneId: sceneId,
    preview: preview,
    expected: expected,
  );

  @override
  Future<RelationMutationResult> correctCurrentFields(
    RelationRef target, {
    Optional<String> relationType = const Optional.absent(),
    Optional<String> status = const Optional.absent(),
    Optional<String> proof = const Optional.absent(),
    Optional<String?> chapterId = const Optional.absent(),
    Optional<String?> sceneId = const Optional.absent(),
    required EntityRelation expected,
  }) => _checked(target.work).correctCurrentFields(
    id: target.relationId,
    relationType: relationType,
    status: status,
    proof: proof,
    chapterId: chapterId,
    sceneId: sceneId,
    expected: expected,
  );

  @override
  Future<RelationMutationResult> editCurrentField(
    RelationRef target, {
    required String field,
    required String oldText,
    required String newText,
    bool replaceAll = false,
    bool preview = false,
  }) => _checked(target.work).editCurrentField(
    id: target.relationId,
    field: field,
    oldText: oldText,
    newText: newText,
    replaceAll: replaceAll,
    preview: preview,
  );

  @override
  Future<RelationMutationResult> removeChange(
    RelationRef target, {
    required String snapshotId,
    EntityRelation? expected,
    bool force = false,
  }) => _checked(target.work).removeChange(
    id: target.relationId,
    snapshotId: snapshotId,
    expected: expected,
    force: force,
  );

  @override
  Future<void> deleteRelation(RelationRef target) =>
      _checked(target.work).deleteRelation(target.relationId);
}
