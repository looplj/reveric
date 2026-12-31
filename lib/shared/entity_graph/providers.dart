// 职责: 实体关系图的 Provider 管理，提供图数据、节点详情等状态。
// 关联文件:
//   lib/shared/providers/relation_providers.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/entity_graph/graph_widget.dart
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../database/novel_content_database.dart';
import '../models/work_ref.dart';
import '../providers/remote_reading.dart';
import '../providers/novel_providers.dart';
import '../providers/relation_providers.dart';

part 'providers.g.dart';

class EntityGraphNodeDetail {
  const EntityGraphNodeDetail({
    required this.title,
    required this.type,
    this.description,
    this.metaLabel,
    this.metaValue,
  });

  final String title;
  final String type;
  final String? description;
  final String? metaLabel;
  final String? metaValue;
}

@riverpod
Stream<List<RelationSummary>> allRelations(Ref ref, WorkRef work) {
  if (work.source != localSource) {
    return watchRemoteReading(ref, work, remoteRelations);
  }
  return ref
      .watch(relationQueriesProvider(work).future)
      .asStream()
      .asyncExpand((queries) => queries.watchAllRelations(work));
}

@riverpod
Future<Map<String, List<RelationSummary>>> characterNetwork(
  Ref ref,
  CharacterRef target,
) async {
  final queries = await ref.watch(relationQueriesProvider(target.work).future);
  return queries.getCharacterNetwork(target.work, target.characterId);
}

@riverpod
Future<EntityGraphNodeDetail?> entityGraphNodeDetail(
  Ref ref, {
  required WorkRef work,
  required String entityType,
  required String entityId,
}) async {
  switch (entityType) {
    case entityTypeCharacter:
      final character = await ref.watch(
        characterProfileProvider((work: work, characterId: entityId)).future,
      );
      if (character == null) {
        return null;
      }
      return EntityGraphNodeDetail(
        title: character.name,
        type: entityTypeCharacter,
        description: _firstNonEmpty([
          character.description,
          character.biography,
        ]),
        metaLabel: 'role',
        metaValue: character.role,
      );
    case entityTypeFaction:
    case entityTypeSkill:
    case entityTypeItem:
    case entityTypeCreature:
      final item = await ref.watch(
        itemsProvider((work: work, type: entityType)).selectAsync(
          (items) => items.where((item) => item.id == entityId).firstOrNull,
        ),
      );
      if (item == null || item.type != entityType) {
        return null;
      }
      return EntityGraphNodeDetail(
        title: item.title,
        type: item.type,
        description: _emptyToNull(item.content),
        metaLabel: 'status',
        metaValue: item.status,
      );
    case entityTypeChapter:
      final chapter = await ref.watch(
        chapterByIdProvider((work: work, chapterId: entityId)).future,
      );
      if (chapter == null) {
        return null;
      }
      return EntityGraphNodeDetail(
        title: chapter.title ?? '',
        type: entityTypeChapter,
        description: _firstNonEmpty([chapter.outline, chapter.content]),
        metaLabel: 'word_count',
        metaValue: '${chapter.wordCount}',
      );
    case entityTypeForeshadowing:
      final foreshadowing = await ref.watch(
        foreshadowingProvider((work: work, foreshadowingId: entityId)).future,
      );
      if (foreshadowing == null) {
        return null;
      }
      return EntityGraphNodeDetail(
        title: foreshadowing.title,
        type: entityTypeForeshadowing,
        description: _firstNonEmpty([
          foreshadowing.setup,
          foreshadowing.payoff,
        ]),
        metaLabel: 'status',
        metaValue: foreshadowing.status,
      );
    default:
      return null;
  }
}

String? _firstNonEmpty(Iterable<String> values) {
  for (final value in values) {
    final compacted = _emptyToNull(value);
    if (compacted != null) {
      return compacted;
    }
  }
  return null;
}

String? _emptyToNull(String value) {
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
