// 职责: 按作品身份查询实体关系、关系历史、证据与图谱。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/entity_relations_service.dart
//   lib/shared/providers/relation_providers.dart

import '../database/novel_content_database.dart';
import '../models/work_ref.dart';
import 'entity_relations_service.dart';
import 'novel_content.dart';

abstract interface class RelationQueries {
  Stream<List<RelationSummary>> watchAllRelations(WorkRef work);
  Stream<List<RelationSummary>> watchRelationsForEntity(
    WorkRef work, {
    required String entityType,
    required String entityId,
    String? relationType,
  });
  Stream<RelationSummary?> watchRelationSummaryById(RelationRef target);
  Stream<EntityRelation?> watchRelationById(RelationRef target);
  Future<RelationSummary?> getRelationSummaryById(RelationRef target);
  Future<EntityRelation?> getRelationById(RelationRef target);
  Future<List<RelationSummary>> getAllRelations(WorkRef work);
  Future<List<RelationSummary>> queryRelationSummaries(
    WorkRef work, {
    String? sourceType,
    String? sourceId,
    String? targetType,
    String? targetId,
    String? relationType,
    String? chapterId,
    String? sceneId,
    String? status,
    List<String>? sceneIds,
    List<String>? relationIds,
  });
  Future<List<RelationSummary>> getRelationsForChapterEvidence(
    WorkRef work,
    String chapterId,
  );
  Future<List<RelationSummary>> getRelationsForSceneEvidence(
    WorkRef work,
    String sceneId,
  );
  Future<Map<String, List<RelationSummary>>> getCharacterNetwork(
    WorkRef work,
    String characterId,
  );
  Future<GraphSearchResult> graphSearch(
    WorkRef work, {
    required String entityType,
    required String entityId,
    String? relationType,
    int depth = 1,
  });
}

final class LocalRelationQueries implements RelationQueries {
  const LocalRelationQueries(this._content);

  final NovelContentService _content;

  EntityRelationsService _checked(WorkRef work) {
    if (work.source != localSource || work.workId != _content.novelId) {
      throw StateError('relation.work_mismatch');
    }
    return _content.entityRelationsService;
  }

  @override
  Stream<List<RelationSummary>> watchAllRelations(WorkRef work) =>
      _checked(work).watchAllRelations();

  @override
  Stream<List<RelationSummary>> watchRelationsForEntity(
    WorkRef work, {
    required String entityType,
    required String entityId,
    String? relationType,
  }) => _checked(work).watchRelationsForEntity(
    entityType: entityType,
    entityId: entityId,
    relationType: relationType,
  );

  @override
  Stream<RelationSummary?> watchRelationSummaryById(RelationRef target) =>
      _checked(target.work).watchRelationSummaryById(target.relationId);

  @override
  Stream<EntityRelation?> watchRelationById(RelationRef target) =>
      _checked(target.work).watchRelationById(target.relationId);

  @override
  Future<RelationSummary?> getRelationSummaryById(RelationRef target) =>
      _checked(target.work).getRelationSummaryById(target.relationId);

  @override
  Future<EntityRelation?> getRelationById(RelationRef target) =>
      _checked(target.work).getRelationById(target.relationId);

  @override
  Future<List<RelationSummary>> getAllRelations(WorkRef work) =>
      _checked(work).getAllRelations();

  @override
  Future<List<RelationSummary>> queryRelationSummaries(
    WorkRef work, {
    String? sourceType,
    String? sourceId,
    String? targetType,
    String? targetId,
    String? relationType,
    String? chapterId,
    String? sceneId,
    String? status,
    List<String>? sceneIds,
    List<String>? relationIds,
  }) => _checked(work).queryRelationSummaries(
    sourceType: sourceType,
    sourceId: sourceId,
    targetType: targetType,
    targetId: targetId,
    relationType: relationType,
    chapterId: chapterId,
    sceneId: sceneId,
    status: status,
    sceneIds: sceneIds == null ? null : List.unmodifiable(sceneIds),
    relationIds: relationIds == null ? null : List.unmodifiable(relationIds),
  );

  @override
  Future<List<RelationSummary>> getRelationsForChapterEvidence(
    WorkRef work,
    String chapterId,
  ) => _checked(work).getRelationsForChapterEvidence(chapterId);

  @override
  Future<List<RelationSummary>> getRelationsForSceneEvidence(
    WorkRef work,
    String sceneId,
  ) => _checked(work).getRelationsForSceneEvidence(sceneId);

  @override
  Future<Map<String, List<RelationSummary>>> getCharacterNetwork(
    WorkRef work,
    String characterId,
  ) => _checked(work).getCharacterNetwork(characterId);

  @override
  Future<GraphSearchResult> graphSearch(
    WorkRef work, {
    required String entityType,
    required String entityId,
    String? relationType,
    int depth = 1,
  }) => _checked(work).graphSearch(
    entityType: entityType,
    entityId: entityId,
    relationType: relationType,
    depth: depth,
  );
}
