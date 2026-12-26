// 职责: 将制作生成工具接到持久任务及会话后台运行与取消。
// 关联文件:
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/production/result_service.dart
//   lib/shared/services/ai/tool_operations.dart
//   lib/shared/services/ai/chat_turn_runner.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
import '../../storyboard/queries.dart';
import '../../production/canvas_queries.dart';
import '../../production/generation_tasks.dart';
import '../../production/video_generation.dart';
import '../../production/image_generation.dart';
import 'dart:async';
import 'dart:ui' as ui;
import 'package:easy_localization/easy_localization.dart';
import '../../../localization/locale_keys.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import '../../../utils/platform.dart';
import '../../../models/work_ref.dart';
import '../../../models/video/task_result.dart';
import '../assets/certification.dart';
import '../video/draft.dart';
import 'nodes.dart';
import 'transcription.dart';
import '../../production/transcription_service.dart';
import 'image_nodes.dart';
import 'panorama_nodes.dart';
import '../../production/canvas_preview.dart';
import '../../production/panorama_service.dart';
import 'package:reveric/shared/models/asset_purpose.dart';
import 'package:path/path.dart' as p;
import '../../production/ffmpeg_runner.dart';
import '../../production/editing_output_orchestrator.dart';
import '../../production/staging_export_orchestrator.dart';
import '../../editing/sessions.dart';
import '../files/session_files.dart';
import '../files/command_paths.dart';
import '../files/attachments.dart';
import 'package:collection/collection.dart';
import '../../../agent/agent_tool_dispatcher.dart';
import '../../../database/app_database.dart' as app;
import '../../../database/novel_content_database.dart';
import '../../../models/tool_permission.dart';
import '../../production/canvas_service.dart';
import '../../production/asset_queries.dart';
import '../../production/asset_commands.dart';
import '../../novel_queries.dart';
import '../../production/image_generate_orchestrator.dart';
import '../../production/audio_generate_orchestrator.dart';
import '../../production/audio_generation.dart';
import '../../production/generate_orchestrator.dart';
import '../../production/image_service.dart';
import '../../production/audio_service.dart';
import '../../production/result_service.dart';
import '../../storyboard/service.dart';
import '../video/task_service.dart';
import '../tool_operations.dart';

/// 授权冻结的是原草稿身份与内容，不依赖当前片段的编辑配置。
class _DraftCompletionPreview {
  const _DraftCompletionPreview(this.source);
  final app.GenerationTask source;
}

/// Session-bound operations. Approval-gated commands use [operations] on every platform.
class ToolOperationHost {
  const ToolOperationHost(
    this.operations, {
    this.media = true,
    this.externalAssetAccess = false,
    this.production,
    this.restrictFfmpegToWork = false,
    this.openSettings,
  }) : assert(media || production == null);

  factory ToolOperationHost.forChat(
    ToolOperationManager operations, {
    required Future<ProductionToolHost> Function()? production,
    required void Function(String section) openSettings,
  }) {
    return ToolOperationHost(
      operations,
      media: production != null,
      production: production,
      restrictFfmpegToWork: isMobilePlatform(defaultTargetPlatform),
      openSettings: openSettings,
    );
  }

  final ToolOperationManager operations;
  final void Function(String section)? openSettings;

  /// The host provides production, editing and asset commands.
  final bool media;

  /// 移动端的 FFmpeg 输入及其依赖仅接受当前作品内的相对路径。
  final bool restrictFfmpegToWork;

  /// 外部客户端可查询小说生成素材，分享操作限定在本次明确指定的作品。
  final bool externalAssetAccess;

  /// Absent when the session has no work content database.
  final Future<ProductionToolHost> Function()? production;
}

class ProductionToolHost {
  ProductionToolHost({
    required this.canvas,
    required this.images,
    required this.audio,
    required this.video,
    required this.results,
    this.editingSessions,
    this.transcription,
    this.assets,
    PanoramaAccess? panorama,
    CanvasEditing? editing,
    DirectorOutputs? director,
  }) : panorama = panorama ?? PanoramaService(canvas),
       director = director ?? LocalDirectorOutputs(canvas),
       editing = editing ?? LocalCanvasEditing(canvas);
  final ProductionCanvasService canvas;
  final ImageTaskService images;
  final AudioTaskService audio;
  final Future<VideoTaskService> Function() video;
  final ProductionResultService results;
  final EditingSessions? editingSessions;
  final CanvasEditing editing;
  final DirectorOutputs director;

  final TranscriptionRuntime? transcription;

  /// 渠道私域素材认证；宿主不提供时 `assets certify` 返回 unavailable。
  final ProviderAssetService? assets;
  final PanoramaAccess panorama;
  app.AppDatabase get database => canvas.library.database;

  NovelQueries get workQueries => LocalNovelQueries(database);
  LocalAssetQueries get assetQueries => LocalAssetQueries(database);
  LocalWorkAssets workAssets(String workId) =>
      LocalWorkAssets(database, localWorkRef(workId));
  LocalAssetCommands get assetCommands => LocalAssetCommands(canvas.library);

  ProductionCanvasQueries get canvasQueries =>
      LocalProductionCanvasQueries(localWorkRef(canvas.novelId), canvas.shots);

  Future<ProductionClipRow?> _clip(String id) {
    final work = localWorkRef(canvas.novelId);
    return LocalStoryboardQueries(
      work,
      canvas.shots,
    ).getClip((work: work, clipId: id));
  }

  Future<CanvasNode> nodeForClip(String id) async {
    final work = localWorkRef(canvas.novelId);
    final clipRef = (work: work, clipId: id);
    final clip = await _clip(id);
    if (clip == null) {
      throw const ToolOperationException(
        'not_found',
        'The production clip does not exist.',
      );
    }
    final entry = clip.episodeId.isEmpty
        ? await canvas.ensureCanvas('')
        : await canvasQueries.forEpisode((
            work: work,
            episodeId: clip.episodeId,
          ));
    if (entry == null) {
      throw const ToolOperationException(
        'failed_precondition',
        'The production canvas has not been created.',
      );
    }
    final node = await canvasQueries.clipNode(clipRef);
    if (node == null) {
      throw const ToolOperationException(
        'not_found',
        'The production node does not exist.',
      );
    }
    return node;
  }

  /// 将已授权的文件导入目标作品，持久引用始终使用应用根相对路径。
  Future<app.AssetRow> permanentAsset(
    String path, {
    String? kind,
    bool allowAbsolutePath = false,
  }) async {
    final files = SessionFiles(
      root: canvas.library.root.path,
      novelId: canvas.novelId,
    );
    final absolute = CommandPaths.isAbsolute(path);
    if ((absolute && !allowAbsolutePath) || path.contains('://')) {
      throw const ToolOperationException(
        'invalid_argument',
        'Read the file into the current work before adopting it.',
      );
    }
    final source = await CommandPaths(files).resolve(path);
    final stored = absolute ? null : files.reference(source);
    if (stored == null || SessionFiles.isSessionPath(stored)) {
      final asset = await canvas.library.importFile(
        source,
        name: p.basename(source.path),
        novelId: canvas.novelId,
        purpose: AssetPurpose.production_output,
        cancellation: MediaCancellation(),
      );
      if (kind != null && asset.type != kind) {
        throw const ToolOperationException(
          'invalid_argument',
          'The file media type does not match the target.',
        );
      }
      return asset;
    }
    final file = await canvas.requireFile(stored, type: kind);
    final info = await canvas.library.probePath(file.path);
    final valid = switch (file.type) {
      'image' =>
        info.hasVideo &&
            info.width != null &&
            info.height != null &&
            {'png', 'mjpeg', 'webp'}.contains(info.videoCodec),
      'video' => info.hasVideo && info.duration > Duration.zero,
      'audio' =>
        info.hasAudio && !info.hasVideo && info.duration > Duration.zero,
      _ => false,
    };
    if (!valid) {
      throw const ToolOperationException(
        'invalid_argument',
        'The file contents do not match the media type.',
      );
    }
    final owner = await assetQueries.findFileOwner(file.path);
    if (owner?.novelId != null && owner!.novelId != canvas.novelId) {
      throw const ToolPermissionException(
        'permission_denied',
        'This asset belongs to another work.',
      );
    }
    return canvas.assetForPath(file.path, type: kind);
  }

  Future<app.AssetRow> importPath(
    String path,
    ToolExecutionContext context,
    ToolOperationManager operations,
    String callId,
  ) async {
    if (!CommandPaths.isAbsolute(path) && !path.contains('://')) {
      return permanentAsset(path);
    }
    final files = SessionFiles(
      root: canvas.library.root.path,
      novelId: canvas.novelId,
    );
    final source = await files.resolve(path);
    final before = await source.stat();
    final receipt = await operations.start(
      context: context,
      callId: callId,
      workId: canvas.novelId,
      kind: 'files.read',
      targetPath: path,
      toolName: 'Run',
      background: false,
      input: {'path': path},
      permission: ToolActionRequest(
        action: 'files.read',
        context: ToolPermissionContext(
          workId: canvas.novelId,
          sessionId: context.sourceSessionId ?? context.sessionId,
        ),
        targetPath: path,
        summary: {'path': path, 'purpose': 'Import into production media'},
      ),
      verifyTarget: () async {
        final current = await files.resolve(path);
        final stat = await current.stat();
        if (current.path != source.path ||
            stat.size != before.size ||
            stat.modified != before.modified) {
          throw const ToolOperationException(
            'conflict',
            'The selected file changed.',
          );
        }
      },
      execute: (operation) async {
        final copy = await files.copy(
          context.sessionId!,
          source,
          cancelled: () => operation.cancellation.isCancellationRequested,
        );
        operation.checkCancelled();
        return {'ok': true, 'file_path': CommandPaths(files).reference(copy)};
      },
    );
    final result = receipt['result'] as Map?;
    if (result?['ok'] != true) {
      throw ToolOperationException(
        receipt['error_code'] as String? ?? 'cancelled',
        'The media file was not authorized or imported.',
      );
    }
    return permanentAsset(result!['file_path'] as String);
  }

  Future<void> adopt(String clipId, String? assetId) async {
    final node = await nodeForClip(clipId);
    if (assetId != null) {
      await canvas.adopt(node.id, assetId);
    } else {
      await canvas.unadopt(node.id);
    }
  }

  Future<Object> preview(
    String kind,
    String nodeId, {
    bool draft = false,
    String? draftTaskId,
  }) async {
    try {
      if (draftTaskId != null) {
        final node = await canvas.requireNode(nodeId);
        final clipId = node.clipId;
        if (clipId == null ||
            await canvas.generationTasks.get(
                  draftTaskId,
                  clipId: clipId,
                  kind: app.GenerationKind.video,
                ) ==
                null) {
          throw const ToolOperationException(
            'not_found',
            'The draft task does not belong to this clip.',
          );
        }
        return _DraftCompletionPreview(
          await canvas
              .videoGenerationQueriesWith(video)
              .inspectDraft(clipId, draftTaskId),
        );
      }
      return await switch (kind) {
        'image' => canvas.imageGenerationQueries.preview(nodeId),
        'audio' => canvas.audioQueries.preview(nodeId),
        'video' => canvas.videoGenerationQueries.preview(nodeId, draft: draft),
        _ => throw const FormatException('Unknown generation kind'),
      };
    } on VideoException catch (error) {
      throw ToolOperationException(
        error.field ?? error.code.name,
        [error.toString(), ?error.detail].join('\n'),
      );
    } on StoryboardException catch (error) {
      throw ToolOperationException(error.code, error.toString());
    }
  }

  Map<String, dynamic> snapshot(Object value) => switch (value) {
    ProductionImagePreview(:final request) => request.toJson(),
    ProductionAudioPreview(:final request) => request.toJson(),
    _DraftCompletionPreview(:final source) => {
      'provider_id': source.providerId,
      'draft': false,
      'draft_task_id': source.id,
      'request': source.videoRequest.withResolution('1080p').toJson(),
    },
    ProductionPreview(
      :final request,
      :final inputs,
      :final providerId,
      :final draft,
    ) =>
      {
        'provider_id': providerId,
        'draft': draft,
        'request': request.toJson(),
        'input_versions': value.inputVersions,
        'inputs': [
          for (final input in inputs)
            {
              'asset_id': input.assetId,
              'role': input.role.name,
              'mime_type': input.mimeType,
            },
        ],
      },
    _ => throw StateError('Unknown generation preview'),
  };

  /// Facts shown on the approval card; the frozen snapshot itself stays the execution input.
  Map<String, dynamic> approvalFacts(Map<String, dynamic> snapshot) {
    final request = snapshot['request'] is Map
        ? (snapshot['request'] as Map).cast<String, dynamic>()
        : snapshot;
    final references =
        snapshot['inputs'] as List? ?? request['references'] as List? ?? [];
    return {
      if (snapshot['draft'] == true)
        'mode': tr(LocaleKeys.productionDraftLabel),
      if (snapshot['draft_task_id'] != null)
        'mode': tr(LocaleKeys.productionCompleteDraft),
      'model': request['model_id'],
      'ratio': request['ratio'],
      'resolution': request['resolution'],
      if (request['duration_seconds'] != null)
        'duration': '${request['duration_seconds']}s',
      if (request['audio'] case final bool audio)
        'audio': tr(
          audio ? LocaleKeys.productionAudioOn : LocaleKeys.productionAudioOff,
        ),
      if (references.isNotEmpty) 'references': references.length,
      'prompt': request['prompt'],
    }..removeWhere((_, value) => value == null);
  }

  Future<Map<String, dynamic>> summary(app.GenerationTask task) async {
    if (task.novelId != canvas.novelId ||
        task.sourceType != 'production_clip') {
      throw const ToolOperationException(
        'not_found',
        'Production task not found.',
      );
    }
    final clip = await _clip(task.sourceId);
    String? draftBlockedReason = 'not_draft';
    if (task.kind == app.GenerationKind.video && task.draft) {
      try {
        await canvas
            .videoGenerationQueriesWith(video)
            .inspectDraft(task.sourceId, task.id);
        draftBlockedReason = null;
      } on VideoException catch (error) {
        draftBlockedReason = error.field ?? error.code.name;
      }
    }
    return commandFileResult({
      'ok': task.status == app.GenerationTaskStatus.completed,
      'task_id': task.id,
      'id': task.id,
      'kind': task.kind.name,
      'status': task.status.name,
      'draft': task.draft,
      'draft_task_id': task.draftTaskId,
      if (task.kind == app.GenerationKind.video) ...{
        'draft_expires_at': task.draft
            ? task.draftExpiresAt?.toUtc().toIso8601String()
            : null,
        'can_complete_draft': draftBlockedReason == null,
        'draft_completion_blocked_reason': draftBlockedReason,
      },
      if (task.status == app.GenerationTaskStatus.cancelled) 'cancelled': true,
      'cancel_requested_at': task.cancelRequestedAt?.toUtc().toIso8601String(),
      'result_asset_id': task.resultAssetId,
      'result_file_path': task.path,
      'result_applied': clip?.lastAppliedGenerationTaskId == task.id,
      if (task.errorCode != null) 'error_code': task.errorCode,
      if (task.errorMessage != null) 'error': task.errorMessage,
      if (task.errorDetail != null) 'provider_error': task.errorDetail,
    }, SessionFiles(root: canvas.library.root.path, novelId: canvas.novelId));
  }

  Future<Map<String, dynamic>> transcribe(
    String id,
    ToolExecutionContext context,
    ToolOperationManager operations,
    String callId, {
    required bool nodeScope,
    required Map<String, dynamic> options,
  }) {
    final provider = options['provider_id'];
    final model = options['model_id'];
    if (provider is! String ||
        provider.trim().isEmpty ||
        model is! String ||
        model.trim().isEmpty) {
      throw const FormatException(
        'Provide both provider_id and model_id as nonempty strings.',
      );
    }
    final providerId = provider.trim();
    final modelId = model.trim();
    final service = transcription;
    if (service == null) {
      throw const ToolOperationException(
        'unavailable',
        'Transcription is unavailable in this session.',
      );
    }
    return runTranscriptionCommand(
      access: service.forWork(localWorkRef(canvas.novelId)),
      context: context,
      operations: operations,
      callId: callId,
      id: id,
      nodeScope: nodeScope,
      providerId: providerId,
      modelId: modelId,
    );
  }

  Future<Map<String, dynamic>> transcriptionOperation(
    Map<String, dynamic> operation,
  ) async {
    final id = operation['task_id'];
    if (id is! String ||
        operation['work_id'] != canvas.novelId ||
        !{
          'assets.transcribe',
          'production.transcribe',
        }.contains(operation['kind']) ||
        (operation['status'] != 'interrupted' &&
            operation['error_code'] != 'polling_interrupted')) {
      return operation;
    }
    final access = transcription?.forWork(localWorkRef(canvas.novelId));
    final task = await access?.queries.task(id);
    final request = task?.requestJson;
    if (task == null || request is! app.TranscriptionGenerationRequest) {
      return operation;
    }
    final sourceNodeId = request.nodeId;
    final target = operation['target_path'];
    if (target is! String) {
      return operation;
    }
    if (sourceNodeId == null) {
      if (operation['kind'] != 'assets.transcribe' ||
          target != '/assets/${request.assetId}') {
        return operation;
      }
    } else {
      final episode = request.episodeId ?? operation['episode_id'];
      if (operation['kind'] != 'production.transcribe' ||
          episode is! String ||
          target != productionNodePath(episode, sourceNodeId)) {
        return operation;
      }
    }
    final result = {...operation}
      ..remove('error')
      ..remove('error_code');
    if (task.status == app.GenerationTaskStatus.completed) {
      final nodeId = task.providerState?['node_id'] as String?;
      final nodePath = nodeId == null
          ? null
          : target.replaceRange(target.lastIndexOf('/') + 1, null, nodeId);
      return {
        ...result,
        'ok': true,
        'status': 'completed',
        'result': {
          'ok': true,
          'task_id': task.id,
          'source_asset_id': request.assetId,
          'transcript_path': task.path,
          'segment_count': task.providerState?['segment_count'],
          if (nodeId != null) ...{'node_id': nodeId, 'node_path': nodePath},
        },
      };
    }
    if (task.status == app.GenerationTaskStatus.running ||
        task.status == app.GenerationTaskStatus.saving) {
      return {...result..remove('result'), 'ok': true, 'status': 'running'};
    }
    final error = task.errorCode;
    return {
      ...result,
      'ok': false,
      'status': task.status == app.GenerationTaskStatus.cancelled
          ? 'cancelled'
          : 'failed',
      'error_code': error ?? 'transcription_failed',
      'result': {
        'ok': false,
        'error_code': error ?? 'transcription_failed',
        if (task.path != null) 'transcript_path': task.path,
      },
    };
  }

  Future<Map<String, dynamic>> separateAudioAsset(
    String id,
    ToolExecutionContext context,
    ToolOperationManager operations,
    String callId,
  ) => runSeparateAudioAssetCommand(
    canvas: canvas,
    context: context,
    operations: operations,
    callId: callId,
    id: id,
  );

  Future<Map<String, dynamic>> run(
    RunCommandSpec spec,
    Map<String, dynamic> options,
    ToolExecutionContext context,
    ToolOperationManager operations,
    String callId,
  ) async {
    if (spec.subcommand == 'transcribe') {
      final id = options['node_id'];
      if (id is! String || id.trim().isEmpty) {
        throw const FormatException('transcribe requires node_id');
      }
      const allowed = {'node_id', 'provider_id', 'model_id'};
      if (options.keys.any((key) => !allowed.contains(key))) {
        throw const FormatException(
          'transcribe accepts only node_id, provider_id and model_id.',
        );
      }
      return transcribe(
        id,
        context,
        operations,
        callId,
        nodeScope: true,
        options: options,
      );
    }
    if (spec.subcommand == 'canvas-preview') {
      return _previewCanvas(options, context);
    }
    if (spec.subcommand == 'capture-panorama') {
      return ProductionPanoramaCommands(
        this,
      ).run(spec, options, context, operations, callId);
    }
    if (productionImageActions.contains(spec.subcommand)) {
      return ProductionImageCommands(
        this,
      ).run(spec, options, context, operations, callId);
    }
    if (productionVideoActions.contains(spec.subcommand)) {
      return ProductionNodeCommands(
        canvas,
      ).run(spec, options, context, operations, callId);
    }
    options = freezeToolArguments(options);
    final isVideo = spec.subcommand == 'generate-video';
    if (options.keys.any(
      (key) => !{
        'clip_id',
        if (isVideo) ...['draft', 'draft_task_id'],
      }.contains(key),
    )) {
      throw const FormatException('Unknown production generation option');
    }
    final clipId = options['clip_id'];
    if (clipId is! String || clipId.isEmpty) {
      throw const FormatException('clip_id is required');
    }
    if (options.containsKey('draft') && options['draft'] is! bool) {
      throw const FormatException('draft must be a boolean');
    }
    final draftTaskId = options['draft_task_id'];
    if (options.containsKey('draft_task_id') &&
        (draftTaskId is! String ||
            draftTaskId.trim().isEmpty ||
            draftTaskId != draftTaskId.trim())) {
      throw const FormatException(
        'draft_task_id must be a non-empty local generation task ID',
      );
    }
    final draft = options['draft'] == true;
    if (draft && draftTaskId != null) {
      throw const FormatException(
        'draft=true and draft_task_id are mutually exclusive',
      );
    }
    final kind = spec.subcommand.substring('generate-'.length);
    final target =
        '${await canvas.shots.isCanvasWork ? '/production' : ''}/clips/$clipId';
    final node = await nodeForClip(clipId);
    final clip = await _clip(clipId);
    if (clip == null) {
      throw const ToolOperationException(
        'not_found',
        'The production clip does not exist.',
      );
    }
    if (clip.kind != kind) {
      throw const FormatException(
        'The generation action does not match the clip kind',
      );
    }
    final frozen = await preview(
      kind,
      node.id,
      draft: draft,
      draftTaskId: draftTaskId,
    );
    final frozenSnapshot = snapshot(frozen);
    return operations.start(
      context: context,
      callId: callId,
      workId: canvas.novelId,
      kind: spec.operation,
      targetPath: target,
      toolName: 'Run',
      // 生成要等审批和上游任务，固定后台执行，完成后再投递结果。
      background: true,
      input: options,
      permission: ToolActionRequest(
        action: spec.capability,
        targetLabel: clip.title.isEmpty ? null : clip.title,
        context: ToolPermissionContext(
          workId: canvas.novelId,
          sessionId: context.sourceSessionId ?? context.sessionId,
          episodeId: clip.episodeId,
        ),
        targetPath: target,
        summary: approvalFacts(frozenSnapshot),
      ),
      verifyTarget: () async {
        if (!const DeepCollectionEquality().equals(
          frozenSnapshot,
          snapshot(
            await preview(
              kind,
              node.id,
              draft: draft,
              draftTaskId: draftTaskId,
            ),
          ),
        )) {
          throw const ToolOperationException(
            'conflict',
            'The production inputs changed before generation.',
          );
        }
      },
      execute: (operation) => generate(frozen, clipId, operation),
    );
  }

  /// Executes a frozen request after its caller has completed authorization.
  Future<Map<String, dynamic>> generate(
    Object frozen,
    String clipId,
    ToolOperationContext operation,
  ) async {
    String? taskId;
    Map<String, dynamic> failure = const {};

    final cancelled = Completer<Map<String, dynamic>>();
    Future<void>? cancelling;
    Future<void> cancel(String id) async {
      try {
        final task = await canvas.generationTasks.get(id, clipId: clipId);
        if (task == null) {
          if (!cancelled.isCompleted) {
            cancelled.complete({
              'ok': false,
              'cancelled': true,
              'upstream_may_continue': false,
            });
          }
          return;
        }
        final decision = await results.requestCancellation(task.id);
        if (task.kind == app.GenerationKind.image) {
          await canvas.imageGenerationCommands(images).cancel(clipId, task.id);
        }
        final current = (await canvas.generationTasks.get(
          task.id,
          clipId: clipId,
        ))!;
        if (!decision.accepted && !current.status.isTerminal) {
          return;
        }
        if (!cancelled.isCompleted) {
          cancelled.complete(
            current.status.isTerminal
                ? await summary(current)
                : {
                    'ok': false,
                    'cancelled': true,
                    'task_id': task.id,
                    'upstream_may_continue':
                        task.status != app.GenerationTaskStatus.prepared,
                    'result_applied': decision.resultApplied,
                  },
          );
        }
      } catch (error, stack) {
        if (!cancelled.isCompleted) {
          cancelled.completeError(error, stack);
        }
      }
    }

    // 任务登记前收到取消时，等 prepared 拿到真实 ID 再取消，避免返回后
    // 仍在创建任务，或者调用方已释放作品库却还需查询片段。
    void requestCancellation() {
      if (taskId case final id?) {
        cancelling ??= cancel(id);
      }
    }

    final unlink = operation.cancellation.onCancel(requestCancellation);
    Future<void> prepared(String id) async {
      taskId = id;
      operation.report(taskId: id);
      if (operation.cancellation.isCancellationRequested) {
        requestCancellation();
        await cancelling;
      }
    }

    StreamIterator<app.GenerationTask?>? updates;
    Future<app.GenerationTask?> generate() async {
      operation.checkCancelled();
      switch (frozen) {
        case final ProductionImagePreview preview:
          if (preview.sourceId != clipId) {
            throw const StoryboardException('source_missing');
          }
          taskId = await canvas
              .imageGenerationCommands(images)
              .submit(
                preview,
                onPrepared: prepared,
                onFailure: (diagnostic, code) {
                  failure = {'error': diagnostic, 'error_code': ?code};
                },
              );
        case final ProductionAudioPreview preview:
          taskId = await canvas
              .audioCommands(audio)
              .submit(clipId, preview, onPrepared: prepared);
        case final ProductionPreview preview:
          taskId = await canvas
              .videoGenerationCommands(video, results)
              .submit(
                clipId,
                preview,
                acknowledgeReferenceUpload: true,
                beforeCreate: operation.checkCancelled,
                onPrepared: prepared,
                cancelled: () => operation.cancellation.isCancellationRequested,
              );
        case _DraftCompletionPreview(:final source):
          taskId = await canvas
              .videoGenerationCommands(video, results)
              .completeDraft(
                clipId,
                source.id,
                beforeCreate: operation.checkCancelled,
                onPrepared: prepared,
                cancelled: () => operation.cancellation.isCancellationRequested,
              );
        default:
          throw StateError('Unknown generation preview');
      }
      // 上游提交可以晚于本地取消结束。迟到的提交由任务服务收尾，
      // 不再订阅任务或访问调用方已经释放的作品库。
      if (cancelled.isCompleted) {
        return null;
      }
      final stream = updates = StreamIterator(
        canvas.generationTasks.watchTask(taskId!, clipId: clipId),
      );
      while (await stream.moveNext()) {
        final task = stream.current;
        if (task == null) {
          throw const StoryboardException('source_missing');
        }
        if (task.status.isTerminal ||
            task.status == app.GenerationTaskStatus.action_required ||
            task.status == app.GenerationTaskStatus.submission_unknown) {
          return task;
        }
      }
      throw StateError('The generation task stream ended early.');
    }

    try {
      final task = await Future.any<app.GenerationTask?>([
        generate(),
        cancelled.future.then((_) => null),
      ]);
      if (task == null) {
        return await cancelled.future;
      }
      await results.recover();
      return {...await summary(task), ...failure};
    } on VideoException catch (error) {
      final task = taskId == null
          ? null
          : await canvas.generationTasks.get(taskId!, clipId: clipId);
      return {
        if (task != null) ...await summary(task),
        'ok': false,
        'error_code': error.field ?? error.code.name,
        'error': [error.toString(), ?error.detail].join('\n'),
      };
    } on StoryboardException catch (error) {
      throw ToolOperationException(
        error.code == 'request_conflict' ? 'conflict' : 'failed_precondition',
        'The production request could not be completed (${error.reason}).',
      );
    } finally {
      unlink();
      await updates?.cancel();
      await cancelling;
    }
  }

  Future<Map<String, dynamic>> _previewCanvas(
    Map<String, dynamic> rawOptions,
    ToolExecutionContext context,
  ) async {
    final options = freezeToolArguments(rawOptions);
    const allowedKeys = {'episode_id', 'scope', 'node_ids', 'bounds'};
    for (final key in options.keys) {
      if (!allowedKeys.contains(key)) {
        throw FormatException('Unknown canvas-preview option: $key');
      }
    }
    final session = context.sessionId?.trim();
    if (session == null || session.isEmpty) {
      throw const ToolOperationException(
        'unavailable',
        'Canvas preview requires an active conversation session.',
      );
    }

    final selectorCount =
        (options.containsKey('scope') ? 1 : 0) +
        (options.containsKey('node_ids') ? 1 : 0) +
        (options.containsKey('bounds') ? 1 : 0);
    if (selectorCount > 1) {
      throw const FormatException(
        'Specify at most one of scope, node_ids, or bounds.',
      );
    }

    final scope = _parsePreviewScope(options['scope']);
    final nodeIds = _parsePreviewNodeIds(options['node_ids']);
    final bounds = _parsePreviewBounds(options['bounds']);

    final isCanvasWork = await canvas.shots.isCanvasWork;
    final String canvasId;
    if (isCanvasWork) {
      if (options.containsKey('episode_id')) {
        throw const FormatException(
          'episode_id is not supported in canvas-work projects.',
        );
      }
      final entry = await canvas.ensureCanvas('');
      canvasId = entry.id;
    } else {
      final rawEpisodeId = options['episode_id'];
      if (rawEpisodeId is! String || rawEpisodeId.trim().isEmpty) {
        throw const FormatException('episode_id must be a non-empty string.');
      }
      final episodeId = rawEpisodeId.trim();
      final CanvasEntry? entry;
      try {
        entry = await canvasQueries.forEpisode((
          work: localWorkRef(canvas.novelId),
          episodeId: episodeId,
        ));
      } on StoryboardException catch (error) {
        if (error.code == 'invalid_reference') {
          throw const ToolOperationException(
            'failed_precondition',
            'Target canvas is not a production canvas.',
          );
        }
        throw ToolOperationException(
          error.code == 'not_found' ? 'not_found' : 'failed_precondition',
          'Episode not found or invalid (${error.reason}).',
        );
      }
      if (entry == null) {
        throw const ToolOperationException(
          'not_found',
          'Production canvas has not been created for this episode.',
        );
      }
      canvasId = entry.id;
    }

    final rendered = await renderProductionCanvasPreview(
      canvas: canvas,
      canvasId: canvasId,
      scope: scope,
      nodeIds: nodeIds,
      bounds: bounds,
    );
    final files = SessionFiles(
      root: canvas.library.root.path,
      novelId: canvas.novelId,
    );
    final file = await files.allocate(session, '.jpg');
    await file.writeAsBytes(rendered.jpeg, flush: true);
    final path = files.reference(file);
    return commandFileResult({
      'ok': true,
      'width': rendered.width,
      'height': rendered.height,
      'bounds': {
        'x': rendered.bounds.left,
        'y': rendered.bounds.top,
        'width': rendered.bounds.width,
        'height': rendered.bounds.height,
      },
      'content_format': 'session_files_v1',
      'file_path': path,
      'attachments': [
        {'type': 'image', 'file_path': path, 'mime_type': 'image/jpeg'},
      ],
    }, files);
  }
}

String _parsePreviewScope(Object? raw) {
  if (raw == null) {
    return 'main';
  }
  if (raw is! String || (raw != 'main' && raw != 'all')) {
    throw const FormatException('scope must be "main" or "all".');
  }
  return raw;
}

List<String>? _parsePreviewNodeIds(Object? raw) {
  if (raw == null) {
    return null;
  }
  if (raw is! List || raw.isEmpty) {
    throw const FormatException(
      'node_ids must be a non-empty list of strings.',
    );
  }
  final ids = <String>[];
  for (final item in raw) {
    if (item is! String || item.trim().isEmpty) {
      throw const FormatException('node_ids must contain non-empty strings.');
    }
    ids.add(item.trim());
  }
  return ids;
}

ui.Rect? _parsePreviewBounds(Object? raw) {
  if (raw == null) {
    return null;
  }
  if (raw is! Map) {
    throw const FormatException(
      'bounds must be an object with x, y, width, height.',
    );
  }
  const requiredKeys = {'x', 'y', 'width', 'height'};
  if (raw.keys.any((key) => !requiredKeys.contains(key)) ||
      !requiredKeys.every(raw.containsKey)) {
    throw const FormatException(
      'bounds must contain exact keys x, y, width, height.',
    );
  }
  double readFinite(String key) {
    final value = raw[key];
    if (value is! num || !value.isFinite) {
      throw FormatException('bounds.$key must be a finite number.');
    }
    return value.toDouble();
  }

  final x = readFinite('x');
  final y = readFinite('y');
  final width = readFinite('width');
  final height = readFinite('height');
  if (width <= 0 || height <= 0) {
    throw const FormatException('bounds.width and bounds.height must be > 0.');
  }
  return ui.Rect.fromLTWH(x, y, width, height);
}
