// 职责: 为关系图、详情和历史操作按来源与作品装配读写契约。
// 关联文件:
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/relation_queries.dart
//   lib/shared/services/relation_commands.dart
//   lib/shared/entity_graph/providers.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/work_ref.dart';
import '../services/relation_commands.dart';
import '../services/relation_queries.dart';
import 'novel_providers.dart' show resolvedWorkContentProvider;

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
