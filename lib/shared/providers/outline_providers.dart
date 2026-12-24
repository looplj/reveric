// 职责: 按作品身份装配小说大纲的读写入口和列表、详情订阅。
// 关联文件:
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/outline_commands.dart
//   lib/shared/services/outline_queries.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/outline_draft.dart';
import '../models/work_ref.dart';
import 'remote_reading.dart';
import '../services/outline_queries.dart';
import '../services/outline_commands.dart';
import 'novel_providers.dart'
    show resolvedWorkContentProvider, resolvedWorkOverlayProvider;

final outlineQueriesProvider = FutureProvider.autoDispose
    .family<OutlineQueries, WorkRef>((ref, work) async {
      final lease = ref.keepAlive();
      try {
        final content = await ref.watch(
          resolvedWorkContentProvider(work).future,
        );
        return LocalOutlineQueries(content);
      } finally {
        lease.close();
      }
    });

final outlineCommandsProvider = FutureProvider.autoDispose
    .family<OutlineCommands, WorkRef>((ref, work) async {
      if (work.source != localSource) {
        throw StateError('workspace.read_only');
      }
      final lease = ref.keepAlive();
      try {
        final (content, overlay) = await (
          ref.watch(resolvedWorkContentProvider(work).future),
          ref.watch(resolvedWorkOverlayProvider(work).future),
        ).wait;
        return LocalOutlineCommands(content, overlay);
      } finally {
        lease.close();
      }
    });

final outlinesProvider = StreamProvider.autoDispose
    .family<List<OutlineDraft>, WorkRef>((ref, work) {
      if (work.source != localSource) {
        return watchRemoteReading(ref, work, remoteOutlines);
      }
      return ref
          .watch(outlineQueriesProvider(work).future)
          .asStream()
          .asyncExpand((queries) => queries.watchAll(work));
    });

final outlineProvider = StreamProvider.autoDispose
    .family<OutlineDraft?, OutlineRef>((ref, target) {
      if (target.work.source != localSource) {
        return ref
            .watch(outlinesProvider(target.work).future)
            .asStream()
            .map(
              (drafts) => drafts
                  .where((d) => d.documentId == target.documentId)
                  .firstOrNull,
            );
      }
      return ref
          .watch(outlineQueriesProvider(target.work).future)
          .asStream()
          .asyncExpand((queries) => queries.watch(target));
    });
