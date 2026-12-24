// 职责: 按作品装配本机片段服务、分镜查询和命令，按集订阅分镜变化。
// 关联文件:
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/storyboard/service.dart
//   lib/shared/services/storyboard/queries.dart
//   lib/shared/services/storyboard/commands.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
import 'package:flutter_riverpod/flutter_riverpod.dart'
    show Provider, StreamProvider;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../database/app_database.dart' show AppDatabase, GenerationKind;
import '../database/novel_content_database.dart';
import '../models/ai_provider.dart' show AiProviderX;
import '../models/openrouter_media.dart';
import '../models/plugin/provider_registry.dart';
import '../models/work_ref.dart';
import '../services/remote_access/production.dart';
import 'remote_reading.dart';
import '../services/ai/purefox_media.dart';
import '../services/production/canvas_service.dart';
import '../services/production/generation_tasks.dart';
import '../services/storyboard/commands.dart';
import '../services/storyboard/queries.dart';
import '../services/storyboard/service.dart';
import 'novel_providers.dart';
part 'storyboard.g.dart';

/// 本机制作画布和导出服务需要同一份片段服务，登记只按作品身份解析。
@riverpod
Future<StoryboardService> storyboardService(Ref ref, WorkRef work) async {
  if (work.source != localSource) {
    throw StateError('workspace.source_unavailable');
  }
  final lease = ref.keepAlive();
  try {
    final content = await ref.watch(resolvedWorkContentProvider(work).future);
    if (content.novelId != work.workId) {
      throw StateError('storyboard.work_mismatch');
    }
    final container = ref.container;
    return StoryboardService(
      content.database,
      resolveContentKind: () async {
        final queries = container.read(novelQueriesProvider(work.source));
        final novel = await queries.getWork(work);
        if (novel == null || novel.id != work.workId) {
          throw StateError('workspace.work_unavailable');
        }
        return novel.contentKind;
      },
    );
  } finally {
    lease.close();
  }
}

@riverpod
Future<StoryboardQueries> storyboardQueries(Ref ref, WorkRef work) async {
  final lease = ref.keepAlive();
  try {
    return LocalStoryboardQueries(
      work,
      await ref.watch(storyboardServiceProvider(work).future),
    );
  } finally {
    lease.close();
  }
}

@riverpod
Future<StoryboardCommands> storyboardCommands(Ref ref, WorkRef work) async {
  if (work.source != localSource) {
    throw StateError('workspace.read_only');
  }
  final lease = ref.keepAlive();
  try {
    final service = await ref.watch(storyboardServiceProvider(work).future);
    final overlay = await ref.watch(resolvedWorkOverlayProvider(work).future);
    final content = await ref.watch(resolvedWorkContentProvider(work).future);
    return LocalStoryboardCommands(content, service, overlay);
  } finally {
    lease.close();
  }
}

@riverpod
Stream<List<ProductionClipRow>> storyboardShots(
  Ref ref,
  EpisodeRef episode,
) async* {
  final queries = await ref.watch(
    storyboardQueriesProvider(episode.work).future,
  );
  yield* queries.watchShots(episode);
}

@riverpod
Stream<ProductionClipRow?> productionClip(
  Ref ref,
  ProductionClipRef clip,
) async* {
  final queries = await ref.watch(storyboardQueriesProvider(clip.work).future);
  yield* queries.watchClip(clip);
}

/// 画廊等独立装配已持有专属画布库，不能回到全局作品登记解析。
extension CanvasStoryboardAccess on ProductionCanvasService {
  WorkRef get clipWork => localWorkRef(novelId);
  ProductionClipRef clipRef(String id) => (work: clipWork, clipId: id);
  StoryboardQueries get clipQueries => LocalStoryboardQueries(clipWork, shots);

  StoryboardStyleQueries get styleQueries => LocalStoryboardStyleQueries(this);
  StoryboardStyleCommands get styleCommands =>
      LocalStoryboardStyleCommands(this);

  ClipTaskAccess get clipTasks =>
      ClipTaskAccess.local(clipWork, shots, library.database);

  Future<void> setClipErrorDismissed(ProductionClipRef clip, bool dismissed) {
    if (clip.work != clipWork) {
      throw StateError('storyboard.work_mismatch');
    }
    return shots.setErrorDismissed(clip.clipId, dismissed);
  }
}

/// 只交付任务反馈所需状态，路径、请求参数与渠道凭据留在本机。
typedef ClipTaskFeedback = ({
  String id,
  String status,
  String? errorCode,
  String? error,
  bool resultReady,
  DateTime createdAt,
  bool hasRemoteTask,
  bool hasLocalFile,
  bool pendingAudioPrediction,
  bool adoptedDraft,
  bool completingDraft,
});

Stream<ClipTaskFeedback?> _watchClipTasks(
  AppDatabase database,
  WorkRef work,
  String clipId,
  String? adoptedAssetId,
) => LocalProductionGenerationTasks(database, work).watchSource(clipId).map((
  rows,
) {
  final task = rows.firstOrNull;
  return task == null
      ? null
      : (
          id: task.id,
          status: task.status.name,
          errorCode: task.errorCode,
          error: task.errorMessage,
          resultReady: task.resultAssetId != null,
          createdAt: task.createdAt,
          hasRemoteTask: task.providerTaskId != null,
          hasLocalFile: task.path != null,
          pendingAudioPrediction:
              task.kind == GenerationKind.audio &&
              task.providerTaskId != null &&
              task.outputUrl == null &&
              task.outputHash == null,
          adoptedDraft: rows.any(
            (row) =>
                row.draft &&
                row.resultAssetId != null &&
                row.resultAssetId == adoptedAssetId,
          ),
          completingDraft: task.draftTaskId != null,
        );
});

/// 生成任务与片段分库存储，供卡片和分镜行订阅各自的变化。
class ClipTaskAccess {
  const ClipTaskAccess(this.work, this.queries, this.watchTasks, this.dismiss);

  final WorkRef work;
  final StoryboardQueries queries;
  final Stream<ClipTaskFeedback?> Function(
    String clipId,
    String? adoptedAssetId,
  )
  watchTasks;
  final Future<void> Function(String clipId) dismiss;

  factory ClipTaskAccess.local(
    WorkRef work,
    StoryboardService shots,
    AppDatabase database,
  ) {
    if (work.source != localSource) {
      throw StateError('workspace.source_unavailable');
    }
    return ClipTaskAccess(
      work,
      LocalStoryboardQueries(work, shots),
      (id, adopted) => _watchClipTasks(database, work, id, adopted),
      (id) => shots.setErrorDismissed(id, true),
    );
  }
}

final productionClipTaskFeedbackProvider = StreamProvider.autoDispose
    .family<
      ClipTaskFeedback?,
      ({WorkRef work, String clipId, String? adoptedAssetId})
    >((ref, target) {
      if (target.work.source != localSource) {
        return watchRemoteReading(ref, target.work, remoteClipFeedback, {
          'clipId': target.clipId,
          'adoptedAssetId': target.adoptedAssetId,
        });
      }
      return _watchClipTasks(
        ref.watch(appDatabaseProvider),
        target.work,
        target.clipId,
        target.adoptedAssetId,
      );
    });

final storyboardTasksProvider = Provider.autoDispose
    .family<ClipTaskAccess, WorkRef>((ref, work) {
      if (work.source != localSource) {
        throw StateError('workspace.source_unavailable');
      }
      final database = ref.watch(appDatabaseProvider);
      final queries = ref.watch(storyboardQueriesProvider(work)).requireValue;
      final container = ref.container;
      return ClipTaskAccess(
        work,
        queries,
        (id, adopted) => _watchClipTasks(database, work, id, adopted),
        (id) async {
          final commands = await container.read(
            storyboardCommandsProvider(work).future,
          );
          await commands.setErrorDismissed((work: work, clipId: id), true);
        },
      );
    });

/// 选择器仅消费模型标识与显示名称，避免将渠道配置交给表单。
typedef StoryboardModelOption = ({
  String id,
  String name,
  List<String> availableImageModels,
  List<String> videoModels,
});

final storyboardModelOptionsProvider = StreamProvider.autoDispose
    .family<List<StoryboardModelOption>, SourceRef>((ref, source) {
      if (source != localSource) {
        throw StateError('workspace.source_unavailable');
      }
      void refresh() => ref.invalidateSelf();
      for (final revision in [
        pluginProviderModels,
        openRouterMediaModelRevision,
        purefoxMediaModelRevision,
      ]) {
        revision.addListener(refresh);
        ref.onDispose(() => revision.removeListener(refresh));
      }
      return ref
          .watch(appDatabaseProvider)
          .aiProviderDao
          .watchAll()
          .map(
            (providers) => [
              for (final provider in providers)
                (
                  id: provider.id,
                  name: provider.name,
                  availableImageModels: provider.availableImageModels,
                  videoModels: provider.videoModels,
                ),
            ],
          );
    });
