// 职责: 持久化转写任务、恢复异步回执并向素材或画布交付转录结果。
// 关联文件:
//   lib/shared/models/generation/task.dart
//   lib/shared/services/ai/transcription/client.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/providers/transcription.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../agent/agent_tool_dispatcher.dart';
import '../../database/app_database.dart';
import '../../logger/app_logger.dart';
import '../../models/ai_provider.dart';
import '../../models/work_ref.dart';
import '../../database/novel_content_database.dart'
    show ProductionCanvasNodeRef;
import 'asset_queries.dart';
import 'asset_resources.dart';
import '../../models/production/media.dart';
import '../../models/transcription/catalog.dart';
import '../../models/transcription/result.dart';
import '../../utils/storage_paths.dart';
import '../ai/transcription/client.dart';
import '../ai/files/session_files.dart';
import '../ai/files/command_paths.dart';
import '../object_storage/service.dart';
import 'canvas_service.dart';
import 'ffmpeg_runner.dart';
import 'library_service.dart';
import 'media_service.dart';
import '../storyboard/service.dart';

final _log = AppLogger.forModule('Transcription');
typedef _Selection = ({AiProvider provider, TranscriptionModel model});
typedef TranscriptionOutput = ({
  String taskId,
  String path,
  String? nodeId,
  int segmentCount,
});

typedef TranscriptionSource = ({
  WorkRef work,
  String? nodeId,
  String? canvasId,
  String episodeId,
  AssetResourceRef resource,
  String name,
  String type,
});

/// 审批与提交只交换身份及展示字段，渠道凭据留在执行端。
typedef TranscriptionPreview = ({
  TranscriptionSource source,
  String providerId,
  String providerName,
  String channelFingerprint,
  String modelId,
});

typedef TranscriptionAccess = ({
  TranscriptionQueries queries,
  TranscriptionCommands commands,
});

abstract interface class TranscriptionRuntime {
  TranscriptionAccess forWork(WorkRef work);
  Future<void> recover();
}

abstract interface class TranscriptionQueries {
  Future<TranscriptionPreview> preview(
    String id, {
    required bool nodeScope,
    required String providerId,
    required String modelId,
  });
  Future<void> verify(TranscriptionPreview preview);
  Future<GenerationTask?> task(String id);
}

abstract interface class TranscriptionCommands {
  Future<TranscriptionOutput> submit(
    TranscriptionPreview preview, {
    required AgentCancellationToken cancellation,
    void Function(String)? onTask,
  });
}

final class _LocalTranscription
    implements TranscriptionQueries, TranscriptionCommands {
  _LocalTranscription(this.work, this.service);
  final WorkRef work;
  final TranscriptionService service;

  Future<ProductionCanvasService>? _resolvedCanvas;

  Future<ProductionCanvasService> _canvas() {
    final pending = _resolvedCanvas;
    if (pending != null) {
      return pending;
    }
    final next = () async {
      final canvas = await service.canvasForWork(work.workId);
      service._checkWork(work, canvas);
      return canvas;
    }();
    _resolvedCanvas = next;
    return next.catchError((Object error, StackTrace stack) {
      if (identical(_resolvedCanvas, next)) {
        _resolvedCanvas = null;
      }
      Error.throwWithStackTrace(error, stack);
    });
  }

  Future<TranscriptionSource> _source(
    String id,
    bool nodeScope, {
    required bool checkFile,
  }) async {
    try {
      return await _readSource(id, nodeScope, checkFile: checkFile);
    } on IOException catch (error, stack) {
      _log.error(
        'source unavailable work=${work.workId} id=$id type=${error.runtimeType}',
        stackTrace: stack,
      );
      throw const TranscriptionException('file_unavailable');
    } on MediaException catch (error, stack) {
      _log.error(
        'invalid source work=${work.workId} id=$id',
        error: error,
        stackTrace: stack,
      );
      throw TranscriptionException(error.reason.name, error.message);
    }
  }

  Future<TranscriptionSource> _readSource(
    String id,
    bool nodeScope, {
    required bool checkFile,
  }) async {
    final resolved = await _canvas();
    final scope = nodeScope ? await resolved.requireNodeScope(id) : null;
    final node = scope?.node;
    final episodeId = scope?.episodeId ?? '';
    final clip = scope?.clip;
    if (node?.clipId != null && clip?.episodeId != episodeId) {
      throw const TranscriptionException('invalid_reference');
    }
    final assetId = node == null
        ? id
        : node.mediaAssetId ?? clip?.adoptedAssetId;
    if (assetId == null) {
      throw const TranscriptionException('invalid_reference');
    }
    final row = await resolved.requireAsset(assetId, checkFile: checkFile);
    if (row.type != 'audio' && row.type != 'video') {
      throw const TranscriptionException('invalid_media');
    }
    return (
      work: work,
      resource: libraryAssetFromRow(row, work.source).resource,
      name: row.name,
      type: row.type,
      nodeId: node?.id,
      canvasId: node?.canvasId,
      episodeId: episodeId,
    );
  }

  @override
  Future<TranscriptionPreview> preview(
    String id, {
    required bool nodeScope,
    required String providerId,
    required String modelId,
  }) async {
    final source = await _source(id, nodeScope, checkFile: true);
    final selection = await service._selection(
      providerId: providerId,
      modelId: modelId,
    );
    return (
      source: source,
      providerId: selection.provider.id,
      providerName: selection.provider.name,
      channelFingerprint: TranscriptionService._fingerprint(selection.provider),
      modelId: selection.model.id,
    );
  }

  Future<_Selection> _validated(TranscriptionPreview preview) async {
    final source = preview.source;
    if (source.work != work || source.resource.asset.source != work.source) {
      throw const TranscriptionException('invalid_reference');
    }
    final selection = await service._selection(
      providerId: preview.providerId,
      modelId: preview.modelId,
    );
    if (TranscriptionService._fingerprint(selection.provider) !=
        preview.channelFingerprint) {
      throw const TranscriptionException('invalid_config');
    }
    final current = await _source(
      source.nodeId ?? source.resource.asset.assetId,
      source.nodeId != null,
      checkFile: false,
    );
    if (current != source) {
      throw const TranscriptionException(
        'conflict',
        'The source media changed before transcription.',
      );
    }
    return selection;
  }

  @override
  Future<void> verify(TranscriptionPreview preview) async {
    await _validated(preview);
  }

  @override
  Future<GenerationTask?> task(String id) async {
    final row = await service.database.generationTaskDao.getById(id);
    return row != null && row.novelId == work.workId && _validTask(row)
        ? row
        : null;
  }

  @override
  Future<TranscriptionOutput> submit(
    TranscriptionPreview preview, {
    required AgentCancellationToken cancellation,
    void Function(String)? onTask,
  }) => service._run(this, preview, cancellation: cancellation, onTask: onTask);
}

bool _validTask(GenerationTask row) {
  final request = row.requestJson;
  return row.kind == GenerationKind.transcription &&
      row.sourceType == 'transcription' &&
      request is TranscriptionGenerationRequest &&
      row.sourceId == (request.nodeId ?? request.assetId) &&
      row.modelId == request.modelId;
}

class TranscriptionService implements TranscriptionRuntime {
  TranscriptionService({
    required this.database,
    required this.library,
    required this.storage,
    required this.canvasForWork,
    this.pollDelay = const Duration(seconds: 2),
    this.createClient,
  });

  final AppDatabase database;
  final MediaLibraryService library;
  final ObjectStorageService storage;
  final Future<ProductionCanvasService> Function(String) canvasForWork;
  final Duration pollDelay;
  final http.Client Function(AiProvider)? createClient;
  final _recoveryCancellation = AgentCancellationController();

  void dispose() => _recoveryCancellation.cancel();

  final _active = <String>{};

  void _checkWork(WorkRef work, ProductionCanvasService canvas) {
    if (work != localWorkRef(canvas.novelId) ||
        !identical(canvas.library.database, database) ||
        !identical(library.database, database) ||
        !identical(storage.database, database)) {
      throw const TranscriptionException('work_mismatch');
    }
  }

  @override
  TranscriptionAccess forWork(WorkRef work) {
    if (work.source != localSource ||
        !identical(library.database, database) ||
        !identical(storage.database, database)) {
      throw const TranscriptionException('work_mismatch');
    }
    final access = _LocalTranscription(work, this);
    return (queries: access, commands: access);
  }

  Future<_Selection> _selection({
    required String providerId,
    required String modelId,
  }) async {
    final trimmedProvider = providerId.trim();
    final trimmedModel = modelId.trim();
    if (trimmedProvider.isEmpty || trimmedModel.isEmpty) {
      throw const TranscriptionException(
        'transcription_model_required',
        'Pass both provider_id and model_id for transcription.',
      );
    }
    final provider = await database.aiProviderDao.getById(trimmedProvider);
    final model = provider == null
        ? null
        : resolveAsrModel(provider.type, trimmedModel);
    if (provider == null ||
        !provider.enabled ||
        model == null ||
        !provider.availableAsrModels.contains(model.id)) {
      throw const TranscriptionException(
        'invalid_config',
        'Choose an enabled provider and a transcription model configured for it.',
      );
    }
    if (!provider.hasApiKey) {
      throw const TranscriptionException('authentication');
    }
    return (provider: provider, model: model);
  }

  static String _fingerprint(AiProvider provider) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            provider.type,
            provider.effectiveBaseUrl,
            provider.effectiveApiKey,
          ]),
        ),
      )
      .toString();

  Future<TranscriptionOutput> _run(
    _LocalTranscription access,
    TranscriptionPreview preview, {
    required AgentCancellationToken cancellation,
    void Function(String)? onTask,
  }) async {
    final target = preview.source;
    final assetId = target.resource.asset.assetId;
    final nodeId = target.nodeId;
    AssetReadHandle? handle;
    var submitting = false;
    final mediaCancellation = MediaCancellation();
    final unlink = cancellation.onCancel(
      () => unawaited(mediaCancellation.cancel()),
    );
    EncodedMedia? prepared;
    String? id;
    try {
      _checkCancelled(cancellation);
      if (target.work != access.work ||
          target.resource.asset.source != access.work.source) {
        throw const TranscriptionException('invalid_reference');
      }
      final canvas = await access._canvas();
      final selection = await access._validated(preview);
      handle = LocalAssetResources(
        library,
      ).open(target.resource, work: access.work);
      final source = await handle.file;
      final sourceInfo = await library.media.probe(
        source.path,
        cancellation: mediaCancellation,
      );
      if (!sourceInfo.hasAudio) {
        throw const TranscriptionException('no_audio');
      }
      final model = selection.model;
      if (model.maxDuration case final limit?
          when sourceInfo.duration > limit) {
        throw const TranscriptionException('audio_too_long');
      }
      var format = p.extension(source.path).replaceFirst('.', '').toLowerCase();
      var file = source;
      // An audio-only copy makes provider timestamps relative to the first
      // decoded sample. The caller restores the media container's time origin.
      if (target.type == 'video' || !model.formats.contains(format)) {
        prepared = await library.media.prepareTranscriptionAudio(
          source.path,
          cancellation: mediaCancellation,
        );
        file = prepared.file;
        format = 'mp3';
      }
      final length = await file.length();
      if (length <= 0 || length > model.maxBytes) {
        throw const TranscriptionException('invalid_audio_size');
      }
      _checkCancelled(cancellation);

      final provider = selection.provider;
      Uri? sourceUrl;
      if (model.requiresSourceUrl) {
        final config = await storage.load();
        if (!config.isConfigured) {
          throw const TranscriptionException('object_storage_required');
        }
        final digest = await sha256.bind(file.openRead()).first;
        await access._validated(preview);
        _checkCancelled(cancellation);
        final upload = await storage.upload(
          config,
          forcePresigned: true,
          file: file,
          sha256: digest.toString(),
          mimeType: switch (format) {
            'mp3' => 'audio/mpeg',
            'm4a' => 'audio/mp4',
            _ => 'audio/wav',
          },
          fileSize: length,
          cancellation: cancellation,
        );
        sourceUrl = upload.url;
      }
      _checkCancelled(cancellation);
      await access._validated(preview);
      _checkCancelled(cancellation);
      final taskId = const Uuid().v4();
      final request = TranscriptionGenerationRequest(
        modelId: model.id,
        assetId: assetId,
        nodeId: nodeId,
        canvasId: target.canvasId,
        episodeId: nodeId == null ? null : target.episodeId,
        assetVersion: target.resource.version,
        audioOffsetUs: prepared == null ? 0 : sourceInfo.audioOffsetUs,
        channelFingerprint: _fingerprint(provider),
      );
      _active.add(taskId);
      try {
        await database.generationTaskDao.create(
          GenerationTasksCompanion.insert(
            id: taskId,
            kind: GenerationKind.transcription,
            novelId: canvas.novelId,
            sourceType: 'transcription',
            sourceId: nodeId ?? assetId,
            providerId: provider.id,
            providerType: provider.type,
            modelId: model.id,
            status: GenerationTaskStatus.submitting,
            requestJson: request,
          ),
        );
      } catch (_) {
        _active.remove(taskId);
        rethrow;
      }
      id = taskId;
      onTask?.call(taskId);
      _checkCancelled(cancellation);
      final abort = Completer<void>();
      final unlinkHttp = cancellation.onCancel(() {
        if (!abort.isCompleted) {
          abort.complete();
        }
      });
      http.Client? httpClient;
      try {
        httpClient = _transport(provider);
        submitting = true;
        final receipt = await TranscriptionClient(
          httpClient,
          provider,
          model,
          abort: abort.future,
        ).submit(file, format, sourceUrl: sourceUrl);
        final remoteId = receipt.remoteId;
        if (remoteId != null) {
          await _move(
            taskId,
            GenerationTaskStatus.submitting,
            GenerationTasksCompanion(
              status: const Value(GenerationTaskStatus.running),
              providerTaskId: Value(remoteId),
              submittedAt: Value(DateTime.now()),
            ),
          );
        }
        await _disposeTemporary(prepared);
        prepared = null;
        final transcript =
            receipt.transcript ??
            await _poll(provider, model, remoteId!, cancellation);
        _checkCancelled(cancellation);
        return await _save(
          canvas,
          taskId,
          request,
          transcript.shift(request.audioOffsetUs),
          from: remoteId == null
              ? GenerationTaskStatus.submitting
              : GenerationTaskStatus.running,
        );
      } finally {
        unlinkHttp();
        httpClient?.close();
      }
    } catch (error, stack) {
      final failure = await _fail(
        id,
        error,
        stack,
        cancellation,
        submissionAttempted: submitting,
      );
      throw failure;
    } finally {
      if (id != null) {
        _active.remove(id);
      }
      unlink();
      await handle?.release();
      await _disposeTemporary(prepared);
    }
  }

  Future<void> _disposeTemporary(EncodedMedia? temporary) async {
    try {
      await temporary?.dispose();
    } on FileSystemException catch (error, stack) {
      _log.error(
        'cannot remove temporary transcription audio',
        error: error,
        stackTrace: stack,
      );
    }
  }

  http.Client _transport(AiProvider provider) =>
      createClient?.call(provider) ??
      provider.createProxyClient() ??
      http.Client();

  static void _checkCancelled(AgentCancellationToken token) {
    if (token.isCancellationRequested) {
      throw const TranscriptionException('cancelled');
    }
  }

  Future<Transcript> _poll(
    AiProvider provider,
    TranscriptionModel model,
    String remoteId,
    AgentCancellationToken cancellation,
  ) async {
    final abort = Completer<void>();
    final unlink = cancellation.onCancel(() => abort.complete());
    final deadline = DateTime.now().add(const Duration(hours: 6));
    var failures = 0;
    try {
      while (DateTime.now().isBefore(deadline)) {
        _checkCancelled(cancellation);
        final httpClient = _transport(provider);
        try {
          final transcript = await TranscriptionClient(
            httpClient,
            provider,
            model,
            abort: abort.future,
          ).query(remoteId);
          if (transcript != null) {
            return transcript;
          }
          failures = 0;
        } catch (error) {
          _checkCancelled(cancellation);
          final temporary =
              error is IOException ||
              error is http.ClientException ||
              (error is TranscriptionException &&
                  {'unavailable', 'rate_limited'}.contains(error.code));
          if (!temporary) {
            rethrow;
          }
          if (++failures == 4) {
            throw const TranscriptionException('polling_interrupted');
          }
        } finally {
          httpClient.close();
        }
        await Future.any([Future<void>.delayed(pollDelay), abort.future]);
      }
      throw const TranscriptionException('polling_interrupted');
    } finally {
      unlink();
    }
  }

  Future<void> _move(
    String id,
    GenerationTaskStatus from,
    GenerationTasksCompanion values,
  ) async {
    if (!await database.generationTaskDao.transition(id, {from}, values)) {
      throw const TranscriptionException('invalid_task_state');
    }
  }

  String _resultPath(String novelId, String id) => p.posix.join(
    RevericPaths.fileWorkspaceDirectory(novelId),
    'transcriptions',
    '$id.json',
  );

  /// 转写可能耗时数小时，交付只核对登记和归属，不要求再次打开输入文件。
  Future<AssetRow> _deliveryAsset(
    ProductionCanvasService canvas,
    String id,
    GenerationTaskStatus status,
    TranscriptionGenerationRequest request,
  ) async {
    final task = await database.generationTaskDao.getById(id);
    if (task == null ||
        task.status != status ||
        task.novelId != canvas.novelId ||
        !_validTask(task)) {
      throw const TranscriptionException('invalid_task_state');
    }
    final asset = await database.assetDao.getAsset(request.assetId);
    if (asset == null ||
        (asset.novelId != null && asset.novelId != canvas.novelId) ||
        (asset.type != 'audio' && asset.type != 'video') ||
        (request.assetVersion != null &&
            libraryAssetFromRow(asset, localSource).resource.version !=
                request.assetVersion)) {
      throw const StoryboardException('invalid_asset');
    }
    return asset;
  }

  Future<TranscriptionOutput> _save(
    ProductionCanvasService canvas,
    String id,
    TranscriptionGenerationRequest request,
    Transcript transcript, {
    required GenerationTaskStatus from,
  }) async {
    final asset = await _deliveryAsset(canvas, id, from, request);
    final relative = _resultPath(canvas.novelId, id);
    final files = SessionFiles(
      root: library.root.path,
      novelId: canvas.novelId,
    );
    await CommandPaths(files).checkRelative(relative);
    await CommandPaths(files).checkRelative('$relative.partial');
    final file = File(library.resolvePath(relative));
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.partial');
    try {
      await temp.writeAsString(jsonEncode(transcript.toJson()), flush: true);
      await temp.rename(file.path);
    } finally {
      if (await temp.exists()) {
        await temp.delete();
      }
    }
    await _move(
      id,
      from,
      GenerationTasksCompanion(
        status: const Value(GenerationTaskStatus.saving),
        path: Value(relative),
      ),
    );
    return _deliver(
      canvas,
      id,
      request,
      relative,
      transcript,
      verifiedAsset: asset,
    );
  }

  Future<TranscriptionOutput> _deliver(
    ProductionCanvasService canvas,
    String id,
    TranscriptionGenerationRequest request,
    String relative,
    Transcript transcript, {
    AssetRow? verifiedAsset,
  }) async {
    final sourceNodeId = request.nodeId;
    final source =
        verifiedAsset ??
        await _deliveryAsset(canvas, id, GenerationTaskStatus.saving, request);
    final node = sourceNodeId == null
        ? null
        : await canvas.addTranscription(
            sourceNodeId,
            taskId: id,
            title: source.name,
            expectedCanvasId: request.canvasId,
            expectedEpisodeId: request.episodeId,
            expectedAssetId: request.assetId,
            content: transcript.toMarkdown(),
          );
    if (!await database.generationTaskDao.completeTranscription(
      id,
      nodeId: node?.id,
      segmentCount: transcript.segments.length,
    )) {
      throw const TranscriptionException('invalid_task_state');
    }
    return (
      taskId: id,
      path: relative,
      nodeId: node?.id,
      segmentCount: transcript.segments.length,
    );
  }

  Future<TranscriptionException> _fail(
    String? id,
    Object error,
    StackTrace stack,
    AgentCancellationToken cancellation, {
    bool submissionAttempted = true,
  }) async {
    _log.error(
      'transcription failed task=${id ?? ""} type=${error.runtimeType}',
      error: error,
      stackTrace: stack,
    );
    final failure = cancellation.isCancellationRequested
        ? const TranscriptionException('cancelled')
        : switch (error) {
            TranscriptionException() => error,
            MediaException() => TranscriptionException(error.reason.name),
            StoryboardException() => TranscriptionException(
              error.code,
              error.detail,
            ),
            FormatException() ||
            TypeError() => const TranscriptionException('invalid_response'),
            IOException() || http.ClientException() =>
              const TranscriptionException('unavailable'),
            _ => const TranscriptionException('transcription_failed'),
          };
    final task = id == null
        ? null
        : await database.generationTaskDao.getById(id);
    if (task == null || task.status.isTerminal) {
      return failure;
    }
    if ((task.status == GenerationTaskStatus.saving &&
            error is! StoryboardException &&
            !{'invalid_task_state', 'work_mismatch'}.contains(failure.code)) ||
        (task.status == GenerationTaskStatus.running &&
            cancellation == _recoveryCancellation.token &&
            cancellation.isCancellationRequested)) {
      return failure;
    }
    final unknown =
        submissionAttempted &&
        task.status == GenerationTaskStatus.submitting &&
        {
          'submission_unknown',
          'unavailable',
          'cancelled',
        }.contains(failure.code);
    final status = unknown
        ? GenerationTaskStatus.submission_unknown
        : failure.code == 'polling_interrupted'
        ? GenerationTaskStatus.running
        : failure.code == 'cancelled'
        ? GenerationTaskStatus.cancelled
        : GenerationTaskStatus.failed;
    await _move(
      task.id,
      task.status,
      GenerationTasksCompanion(
        status: Value(status),
        errorCode: Value(unknown ? 'submission_unknown' : failure.code),
      ),
    );
    return unknown
        ? const TranscriptionException('submission_unknown')
        : failure;
  }

  @override
  Future<void> recover() async {
    for (final task in await database.generationTaskDao.recoverable(
      kind: GenerationKind.transcription,
    )) {
      if ({
            GenerationTaskStatus.submitting,
            GenerationTaskStatus.running,
            GenerationTaskStatus.saving,
          }.contains(task.status) &&
          _active.add(task.id)) {
        unawaited(_recover(task).whenComplete(() => _active.remove(task.id)));
      }
    }
  }

  Future<void> _recover(GenerationTask task) async {
    final cancellation = _recoveryCancellation.token;
    try {
      _checkCancelled(cancellation);
      if (!_validTask(task)) {
        throw const TranscriptionException('invalid_task_state');
      }
      SessionFiles.validateId(task.id);
      final relative = _resultPath(task.novelId, task.id);
      if (task.path != null && task.path != relative) {
        throw const TranscriptionException('invalid_task_state');
      }
      final files = SessionFiles(
        root: library.root.path,
        novelId: task.novelId,
      );
      await CommandPaths(files).checkRelative(relative);
      final file = File(library.resolvePath(relative));
      final hasResult = await file.exists();
      if (task.status == GenerationTaskStatus.submitting && !hasResult) {
        await _move(
          task.id,
          task.status,
          const GenerationTasksCompanion(
            status: Value(GenerationTaskStatus.submission_unknown),
            errorCode: Value('submission_unknown'),
          ),
        );
        return;
      }
      final request = task.requestJson as TranscriptionGenerationRequest;
      final canvas = await canvasForWork(task.novelId);
      _checkWork(localWorkRef(task.novelId), canvas);
      _checkCancelled(cancellation);
      if (hasResult || task.status == GenerationTaskStatus.saving) {
        final result = await files.resolve(relative);
        final transcript = Transcript.fromJson(
          jsonDecode(await result.readAsString()) as Map<String, dynamic>,
        );
        _checkCancelled(cancellation);
        if (task.status != GenerationTaskStatus.saving) {
          await _move(
            task.id,
            task.status,
            GenerationTasksCompanion(
              status: const Value(GenerationTaskStatus.saving),
              path: Value(relative),
            ),
          );
        }
        await _deliver(canvas, task.id, request, relative, transcript);
        return;
      }
      await _deliveryAsset(canvas, task.id, task.status, request);
      final provider = await database.aiProviderDao.getById(task.providerId);
      if (provider == null ||
          provider.type != task.providerType ||
          _fingerprint(provider) != request.channelFingerprint) {
        throw const TranscriptionException('invalid_config');
      }
      final model = resolveAsrModel(provider.type, request.modelId);
      if (model == null || task.providerTaskId == null) {
        throw const TranscriptionException('invalid_task_state');
      }
      final transcript = await _poll(
        provider,
        model,
        task.providerTaskId!,
        cancellation,
      );
      _checkCancelled(cancellation);
      await _save(
        canvas,
        task.id,
        request,
        transcript.shift(request.audioOffsetUs),
        from: task.status,
      );
    } catch (error, stack) {
      try {
        await _fail(task.id, error, stack, cancellation);
      } catch (failure, failureStack) {
        _log.error(
          'transcription recovery failed task=${task.id}',
          error: failure,
          stackTrace: failureStack,
        );
      }
    }
  }
}
