// 职责: 按作品和地图身份装配地点、地图与标点的读写和订阅。
// 关联文件:
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/map_queries.dart
//   lib/shared/services/map_commands.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../database/novel_content_database.dart';
import '../models/work_ref.dart';
import 'remote_reading.dart';
import '../services/map_commands.dart';
import '../services/map_queries.dart';
import 'novel_providers.dart';

part 'maps_providers.g.dart';

@riverpod
Future<MapQueries> mapQueries(Ref ref, WorkRef work) async {
  final lease = ref.keepAlive();
  try {
    return LocalMapQueries(
      await ref.watch(resolvedWorkContentProvider(work).future),
    );
  } finally {
    lease.close();
  }
}

@riverpod
Future<MapCommands> mapCommands(Ref ref, WorkRef work) async {
  if (work.source != localSource) {
    throw StateError('workspace.read_only');
  }
  final lease = ref.keepAlive();
  try {
    final (content, overlay) = await (
      ref.watch(resolvedWorkContentProvider(work).future),
      ref.watch(resolvedWorkOverlayProvider(work).future),
    ).wait;
    return LocalMapCommands(content, overlay);
  } finally {
    lease.close();
  }
}

@riverpod
Stream<List<Location>> locations(Ref ref, WorkRef work) {
  if (work.source != localSource) {
    return watchRemoteReading(ref, work, remoteLocations);
  }
  return ref
      .watch(mapQueriesProvider(work).future)
      .asStream()
      .asyncExpand((queries) => queries.watchLocations(work));
}

@riverpod
Stream<List<NovelMap>> maps(Ref ref, WorkRef work) {
  if (work.source != localSource) {
    return watchRemoteReading(ref, work, remoteMaps);
  }
  return ref
      .watch(mapQueriesProvider(work).future)
      .asStream()
      .asyncExpand((queries) => queries.watchMaps(work));
}

@riverpod
Stream<List<MapLocation>> mapLocations(Ref ref, MapRef target) {
  if (target.work.source != localSource) {
    return watchRemoteReading(ref, target.work, remoteMarkers, {
      'mapId': target.mapId,
    });
  }
  return ref
      .watch(mapQueriesProvider(target.work).future)
      .asStream()
      .asyncExpand((queries) => queries.watchMapLocations(target));
}
