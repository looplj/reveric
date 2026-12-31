// 职责: 以作品身份装配伏笔查询、命令与列表订阅。
// 关联文件:
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/foreshadowing_queries.dart
//   lib/shared/services/foreshadowing_commands.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/novel_content_database.dart' show Foreshadowing;
import '../models/work_ref.dart';
import 'remote_reading.dart';
import '../services/foreshadowing_queries.dart';
import '../services/foreshadowing_commands.dart';
import 'novel_providers.dart'
    show resolvedWorkContentProvider, resolvedWorkOverlayProvider;

final foreshadowingQueriesProvider = FutureProvider.autoDispose
    .family<ForeshadowingQueries, WorkRef>((ref, work) async {
      final lease = ref.keepAlive();
      try {
        return LocalForeshadowingQueries(
          await ref.watch(resolvedWorkContentProvider(work).future),
        );
      } finally {
        lease.close();
      }
    });

final foreshadowingCommandsProvider = FutureProvider.autoDispose
    .family<ForeshadowingCommands, WorkRef>((ref, work) async {
      if (work.source != localSource) {
        throw StateError('workspace.read_only');
      }
      final lease = ref.keepAlive();
      try {
        final (content, overlay) = await (
          ref.watch(resolvedWorkContentProvider(work).future),
          ref.watch(resolvedWorkOverlayProvider(work).future),
        ).wait;
        return LocalForeshadowingCommands(content, overlay);
      } finally {
        lease.close();
      }
    });

final foreshadowingsProvider = StreamProvider.autoDispose
    .family<List<Foreshadowing>, WorkRef>((ref, work) {
      if (work.source != localSource) {
        return watchRemoteReading(ref, work, remoteForeshadowings);
      }
      return ref
          .watch(foreshadowingQueriesProvider(work).future)
          .asStream()
          .asyncExpand((queries) => queries.watchAll(work));
    });

final foreshadowingProvider = FutureProvider.autoDispose
    .family<Foreshadowing?, ForeshadowingRef>((ref, target) async {
      if (target.work.source != localSource) {
        return ref.watch(
          foreshadowingsProvider(target.work).selectAsync(
            (rows) => rows
                .where((row) => row.id == target.foreshadowingId)
                .firstOrNull,
          ),
        );
      }
      final lease = ref.keepAlive();
      try {
        final queries = await ref.watch(
          foreshadowingQueriesProvider(target.work).future,
        );
        return await queries.get(target);
      } finally {
        lease.close();
      }
    });
