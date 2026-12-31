// 职责: 装配画布服务、内容流、场次引用投影与 AI 活动广播。
// 关联文件:
//   lib/shared/services/canvas_queries.dart
//   lib/shared/services/canvas_commands.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/models/canvas_ai_activity.dart
//   lib/shared/providers/screenplay_providers.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../models/work_ref.dart';
import '../database/novel_content_database.dart';
import '../models/canvas_ai_activity.dart';
import '../models/canvas_scene_reference.dart';
import '../services/canvas_commands.dart';
import '../services/canvas_queries.dart';
import 'novel_providers.dart';
import 'screenplay_providers.dart';

part 'canvas_providers.g.dart';

@riverpod
Future<CanvasQueries> canvasQueries(Ref ref, WorkRef work) async {
  final lease = ref.keepAlive();
  try {
    return LocalCanvasQueries(
      await ref.watch(resolvedWorkContentProvider(work).future),
    );
  } finally {
    lease.close();
  }
}

@riverpod
Future<CanvasCommands> canvasCommands(Ref ref, WorkRef work) async {
  if (work.source != localSource) {
    throw StateError('workspace.read_only');
  }
  final lease = ref.keepAlive();
  try {
    return LocalCanvasCommands(
      await ref.watch(resolvedWorkContentProvider(work).future),
    );
  } finally {
    lease.close();
  }
}

@riverpod
Stream<List<CanvasEntry>> canvases(Ref ref, WorkRef work) {
  return ref
      .watch(canvasQueriesProvider(work).future)
      .asStream()
      .asyncExpand((queries) => queries.watchCanvases(work));
}

/// 一条整剧摘要流供所有场次节点共享；父级变化也使标题、位置与有效性刷新。
@riverpod
Future<Map<String, CanvasSceneReference>> canvasSceneReferences(
  Ref ref,
  WorkRef work,
) async {
  final root = await ref.watch(screenplayRootProvider(work).future);
  if (root == null) {
    return const {};
  }
  final seasonsFuture = ref.watch(
    screenplaySeasonsProvider(work, root.id).future,
  );
  final episodesFuture = ref.watch(
    screenplayEpisodesOfScreenplayProvider(work, root.id).future,
  );
  final scenesFuture = ref.watch(
    screenplayScenesOfScreenplayProvider(work, root.id).future,
  );
  final seasons = {for (final season in await seasonsFuture) season.id: season};
  final episodes = await episodesFuture;
  final scenes = await scenesFuture;
  return Map.unmodifiable({
    for (final episode in episodes)
      if (seasons.containsKey(episode.seasonId))
        for (final scene in scenes[episode.id] ?? const [])
          scene.id: CanvasSceneReference(
            scene: scene,
            episode: episode,
            season: seasons[episode.seasonId]!,
          ),
  });
}

/// 画布页消费一条 AI 活动、并在演完这一步时完成的回调。
typedef CanvasAiPacer = Future<void> Function(CanvasAiActivity activity);

/// AI 画布操作的广播点。
///
/// canvas 工具写库成功后经注入的 reporter 回调打到这里,画布 UI 据此跟随镜头、
/// 渲染「AI 正在做什么」状态条。DB stream 只能告诉 UI「内容变了」,分不出
/// 是 AI 写的还是用户拖的,也没有语义标签 —— 这条通道补的正是这两点。
///
/// 编辑器宿主和画布页按作品订阅。离开作品后释放活动和节拍器。
///
/// state 只保留最新一条,供宿主做「新建/打开画布」这类导航;画布页的分镜导演
/// 走 [attachPacer] 直连 —— 批量处理同一帧连报多条时,watch state 只看得到最后
/// 一条,前面的 add_node 会丢,节点就绕过揭示直接冒出来。
@riverpod
class CanvasAiActivityNotifier extends _$CanvasAiActivityNotifier {
  int _seq = 0;
  final Map<String, CanvasAiPacer> _pacers = <String, CanvasAiPacer>{};

  @override
  CanvasAiActivity? build(WorkRef work) => null;

  /// 上报一次操作,返回画布页演完这一步的时刻(画布页没开时立即完成)。
  ///
  /// seq 由本 notifier 统一分配,调用方不需要维护。工具 await 返回值实现背压,
  /// 单次等待上限与取消放行由工具侧负责。
  Future<void> report(CanvasAiActivity activity) {
    _seq += 1;
    final sequenced = activity.copyWithSeq(_seq);
    state = sequenced;
    return _pacers[activity.canvasId]?.call(sequenced) ?? Future<void>.value();
  }

  /// 画布页挂上自己的节拍器。同一画布后挂的覆盖先挂的。
  void attachPacer(String canvasId, CanvasAiPacer pacer) {
    _pacers[canvasId] = pacer;
  }

  /// 摘掉节拍器;只摘自己挂的那个,避免新页面先挂、旧页面后卸时被误摘。
  void detachPacer(String canvasId, CanvasAiPacer pacer) {
    if (_pacers[canvasId] == pacer) {
      _pacers.remove(canvasId);
    }
  }
}

@riverpod
Stream<CanvasContent> canvasContentStream(Ref ref, CanvasRef target) {
  return ref
      .watch(canvasQueriesProvider(target.work).future)
      .asStream()
      .asyncExpand((queries) => queries.watchCanvasContent(target));
}

@riverpod
Stream<CanvasEntry?> canvasEntry(Ref ref, CanvasRef target) {
  return ref
      .watch(canvasQueriesProvider(target.work).future)
      .asStream()
      .asyncExpand((queries) => queries.watchCanvasById(target));
}

/// 场次及其父级变化时重新判断引用有效性。
@riverpod
Future<Set<String>> canvasInvalidNodeIds(Ref ref, CanvasRef target) async {
  final content = await ref.watch(canvasContentStreamProvider(target).future);
  if (!ref.mounted) {
    throw StateError('canvas.disposed');
  }
  final scenes =
      content.nodes.any(
        (node) => node.refType == canvasNodeRefTypeScreenplayScene,
      )
      ? await ref.watch(canvasSceneReferencesProvider(target.work).future)
      : const <String, CanvasSceneReference>{};
  if (!ref.mounted) {
    throw StateError('canvas.disposed');
  }
  final queries = await ref.watch(canvasQueriesProvider(target.work).future);
  final invalid = <String>{};
  for (final node in content.nodes) {
    if (node.type != canvasNodeTypeReference) {
      continue;
    }
    final refType = node.refType;
    final refId = node.refId;
    if (refType == null || refId == null) {
      continue;
    }
    final exists = refType == canvasNodeRefTypeScreenplayScene
        ? scenes.containsKey(refId)
        : await queries.referenceExists(target.work, refType, refId);
    if (!exists) {
      invalid.add(node.id);
    }
  }
  return invalid;
}
