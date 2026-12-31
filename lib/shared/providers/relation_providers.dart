// 职责: 为关系图、详情和历史操作按来源与作品装配读写契约。
// 关联文件:
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/relation_queries.dart
//   lib/shared/services/relation_commands.dart
//   lib/shared/entity_graph/providers.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../database/novel_content_database.dart';
import '../entity_graph/data.dart';
import '../entity_graph/providers.dart';
import '../models/work_ref.dart';
import '../services/relation_commands.dart';
import '../services/relation_queries.dart';
import 'novel_providers.dart'
    show entityRelationsProvider, resolvedWorkContentProvider;
import 'remote_reading.dart';

ProviderListenable<AsyncValue<List<RelationSummary>>>
relationsForEntityProvider({
  required WorkRef work,
  required String entityType,
  required String entityId,
}) {
  if (work.source == localSource) {
    return entityRelationsProvider(
      work: work,
      entityType: entityType,
      entityId: entityId,
    );
  }
  final key = entityGraphEntityKey(entityType, entityId);
  return allRelationsProvider(work).select(
    (rows) => rows.whenData((items) => relationsForEntityKey(items, key)),
  );
}

final relationDetailProvider = StreamProvider.autoDispose
    .family<EntityRelation?, RelationRef>((ref, target) {
      if (target.work.source != localSource) {
        return watchRemoteReading(ref, target.work, remoteRelationDetail, {
          'relationId': target.relationId,
        });
      }
      return ref
          .watch(relationQueriesProvider(target.work).future)
          .asStream()
          .asyncExpand((queries) => queries.watchRelationById(target));
    });

final relationCurrentProvider = StreamProvider.autoDispose
    .family<RelationSummary?, RelationRef>((ref, target) {
      if (target.work.source != localSource) {
        return ref
            .watch(allRelationsProvider(target.work).future)
            .asStream()
            .map(
              (rows) =>
                  rows.where((row) => row.id == target.relationId).firstOrNull,
            );
      }
      return ref
          .watch(relationQueriesProvider(target.work).future)
          .asStream()
          .asyncExpand((queries) => queries.watchRelationSummaryById(target));
    });

final relationQueriesProvider = FutureProvider.autoDispose
    .family<RelationQueries, WorkRef>((ref, work) async {
      final lease = ref.keepAlive();
      try {
        return LocalRelationQueries(
          await ref.watch(resolvedWorkContentProvider(work).future),
        );
      } finally {
        lease.close();
      }
    });

final relationCommandsProvider = FutureProvider.autoDispose
    .family<RelationCommands, WorkRef>((ref, work) async {
      if (work.source != localSource) {
        throw StateError('workspace.read_only');
      }
      final lease = ref.keepAlive();
      try {
        return LocalRelationCommands(
          await ref.watch(resolvedWorkContentProvider(work).future),
        );
      } finally {
        lease.close();
      }
    });
