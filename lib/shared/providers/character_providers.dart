// 职责: 按作品身份装配人物读写契约，向编辑器与选择器提供人物流。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/character_queries.dart
//   lib/shared/services/character_commands.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/novel_content_database.dart';
import '../models/work_ref.dart';
import 'remote_reading.dart';
import '../services/character_commands.dart';
import '../services/character_queries.dart';
import 'novel_providers.dart'
    show resolvedWorkContentProvider, resolvedWorkOverlayProvider;

final characterQueriesProvider = FutureProvider.autoDispose
    .family<CharacterQueries, WorkRef>((ref, work) async {
      final lease = ref.keepAlive();
      try {
        final service = await ref.watch(
          resolvedWorkContentProvider(work).future,
        );
        return LocalCharacterQueries(work, service);
      } finally {
        lease.close();
      }
    });

final characterCommandsProvider = FutureProvider.autoDispose
    .family<CharacterCommands, WorkRef>((ref, work) async {
      if (work.source != localSource) {
        throw StateError('workspace.read_only');
      }
      final lease = ref.keepAlive();
      try {
        final (service, overlay) = await (
          ref.watch(resolvedWorkContentProvider(work).future),
          ref.watch(resolvedWorkOverlayProvider(work).future),
        ).wait;
        return LocalCharacterCommands(work, service, overlay);
      } finally {
        lease.close();
      }
    });

final characterProfilesProvider = StreamProvider.autoDispose
    .family<List<CharacterProfile>, WorkRef>((ref, work) {
      if (work.source != localSource) {
        return watchRemoteReading(ref, work, remoteProfiles);
      }
      return ref
          .watch(characterQueriesProvider(work).future)
          .asStream()
          .asyncExpand((queries) => queries.watchProfiles());
    });

final characterProfileProvider = FutureProvider.autoDispose
    .family<CharacterProfile?, CharacterRef>((ref, target) async {
      if (target.work.source != localSource) {
        return ref.watch(
          characterProfilesProvider(target.work).selectAsync(
            (rows) =>
                rows.where((row) => row.id == target.characterId).firstOrNull,
          ),
        );
      }
      final lease = ref.keepAlive();
      try {
        final queries = await ref.watch(
          characterQueriesProvider(target.work).future,
        );
        return await queries.getProfile(target.characterId);
      } finally {
        lease.close();
      }
    });
