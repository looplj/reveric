// 职责: 持久化视频任务，独占提交与恢复下载，并在探测实际规格后登记结果资产。
// 关联文件:
//   lib/shared/database/daos/generation_task_dao.dart
//   lib/shared/providers/video_tasks.dart
//   lib/shared/services/ai/video/reference_storage_service.dart
//   lib/shared/models/video/task_result.dart
//   lib/shared/models/production/media.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json

import 'dart:async';
import 'dart:collection';
import 'package:reveric/shared/models/asset_purpose.dart';
import 'dart:convert';
import 'dart:io';
import '../../../utils/storage_paths.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'dart:math';

import '../../../models/production/media.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../../database/app_database.dart';
import '../../../database/daos/generation_task_dao.dart';
import '../../../logger/app_logger.dart';
import '../../../localization/locale_keys.dart';
import '../../../models/ai_provider.dart';
import '../../../models/provider_asset.dart';
import '../../../models/video/config.dart';
import '../../../models/provider_model.dart';
import '../../../models/comfy_workflow.dart';
import 'comfy.dart';
import '../../../models/video/request.dart';
import '../../../models/video/task_result.dart';
import '../../../utils/short_entity_id.dart';
import '../../../utils/random_id.dart';
import '../../../utils/short_entity_id_allocator.dart';
import 'ark.dart';
import 'agnes.dart';
import 'atlascloud.dart';
import 'bach.dart';
import 'client.dart';
import '../../plugins/files.dart';
import '../../plugins/host.dart';
import '../../../agent/agent_tool_dispatcher.dart';
import 'plugin.dart';
import 'draft.dart';
import 'minimax.dart';
import 'openrouter.dart';
import 'apibar.dart';
import 'modelgo.dart';
import 'tokendance.dart';
import 'purefox.dart';
import '../new_api.dart';
import '../media_polling_policy.dart';
import '../trace_reporter_service.dart'
    show MediaGenerationEvent, MediaGenerationReporter;
import 'reference_storage_service.dart';
import '../../../models/video/capabilities.dart';
import 'wan.dart';

final _log = AppLogger.forModule('VideoTasks');

class VideoSourceInput {
  const VideoSourceInput({
    required this.file,
    required this.assetId,
    required this.role,
    required this.mimeType,
  });
  final File file;

  /// 快照只记资产；[file] 是提交前从资产解析出的文件。
  final String assetId;
  final VideoInputRole role;
  final String mimeType;
}

/// 名额按到达顺序直接交给下一个等待者，避免新请求插队。
class _VideoSlots {
  _VideoSlots(this._available);

  int _available;
  final _waiting = Queue<Completer<bool>>();

  Future<T?> run<T>(Future<T> Function() action) async {
    if (_available > 0) {
      _available--;
    } else {
      final waiter = Completer<bool>();
      _waiting.addLast(waiter);
      if (!await waiter.future) {
        return null;
      }
    }
    try {
      return await action();
    } finally {
      if (_waiting.isEmpty) {
        _available++;
      } else {
        _waiting.removeFirst().complete(true);
      }
    }
  }

  void cancelPending() {
    while (_waiting.isNotEmpty) {
      _waiting.removeFirst().complete(false);
    }
  }
}

class VideoTaskService {
  VideoTaskService({
    required this.database,
    required this.rootDirectory,
    required this.references,
    required this.probeResult,
    this.pluginHost,
    this.beforeCreate,
    this.beforeSubmit,
    this.recoverSources,
    this.sourceName,
    this.onGenerationEvent,
    http.Client Function(AiProvider)? providerTransport,
    http.Client Function(AiProvider)? downloadTransport,
    DateTime Function()? now,
    Random? random,
  }) : providerTransport =
           providerTransport ??
           ((provider) => provider.createProxyClient() ?? http.Client()),
       downloadTransport =
           downloadTransport ??
           ((provider) => provider.createProxyClient() ?? http.Client()),
       now = now ?? DateTime.now,
       random = random ?? Random();

  final Future<void> Function(String novelId, String type, String id)?
  beforeCreate;
  final Future<void> Function(GenerationTask task)? beforeSubmit;
  final Future<void> Function()? recoverSources;
  final MediaGenerationReporter? onGenerationEvent;

  /// 结果入库时的资产名（不含扩展名）；为 null 或返回 null 时用任务 id。
  final Future<String?> Function(GenerationTask task)? sourceName;
  final Future<MediaInfo> Function(String path) probeResult;
  final AppDatabase database;
  final PluginHostService? pluginHost;
  final Directory rootDirectory;
  final ReferenceStorageService references;
  final http.Client Function(AiProvider) providerTransport;
  final http.Client Function(AiProvider) downloadTransport;
  final DateTime Function() now;
  final Random random;
  // 同一任务从排队到入库始终独占。查询不被慢下载占住，下载名额覆盖写盘、校验与探测。
  final _busy = <String>{};
  final _queries = _VideoSlots(6);
  final _downloads = _VideoSlots(4);
  final _failures = <String, int>{};
  // 制片入口可以先提交再启动调度器，这些新任务应等到首次查询时间。
  final _submittedBeforeStart = <String>{};
  final _clients = <http.Client>{};
  final _calls = <String, AgentCancellationController>{};
  final _cancelSubscriptions = <String, StreamSubscription<GenerationTask?>>{};
  final _creating = <String, Future<String>>{};
  Completer<void>? _idle;
  Future<void> _submissions = Future.value();
  Future<void>? _starting;
  Timer? _timer;
  bool _started = false;
  bool _disposed = false;
  bool _dispatching = false;
  bool _online = true;
  static const _consentKey = 'video.reference_upload_acknowledged';
  static const _downloadIdleTimeout = Duration(minutes: 2);
  static const maxResultBytes = 2 * 1024 * 1024 * 1024;

  Stream<GenerationTask?> watchTask(String id) =>
      database.generationTaskDao.watchTask(id);
  Future<GenerationTask?> getTask(String id) async {
    final task = await database.generationTaskDao.getById(id);
    if (task != null && task.kind != GenerationKind.video) {
      throw ArgumentError('Not a video task');
    }
    return task;
  }

  Stream<List<GenerationTask>> watchSource({
    required String novelId,
    required String sourceType,
    required String sourceId,
  }) => database.generationTaskDao.watchSource(
    novelId: novelId,
    sourceType: sourceType,
    sourceId: sourceId,
    skipInvalid: true,
  );

  Future<String> create({
    String? id,
    required String providerId,
    required String novelId,
    required String sourceType,
    required String sourceId,
    required VideoRequest request,
    List<VideoSourceInput> inputs = const [],
    bool draft = false,
  }) async {
    _requireActive();
    GenerationTaskDao.validateSource(novelId, sourceType, sourceId);
    if (id == null) {
      return insertWithShortEntityId(
        type: ShortEntityIdType.generationTask,
        tableName: 'generation_tasks',
        idExists: database.generationTaskDao.idExists,
        insert: (id) => create(
          id: id,
          providerId: providerId,
          novelId: novelId,
          sourceType: sourceType,
          sourceId: sourceId,
          request: request,
          inputs: inputs,
          draft: draft,
        ),
      );
    }
    final taskId = id;
    final pending = _creating[taskId];
    if (pending != null) {
      await pending;
    }
    if (await getTask(taskId) == null) {
      await beforeCreate?.call(novelId, sourceType, sourceId);
    }
    final operation = database.transaction(
      () => _create(
        taskId,
        providerId,
        novelId,
        sourceType,
        sourceId,
        request,
        inputs,
        draft,
      ),
    );
    _creating[taskId] = operation;
    try {
      return await operation;
    } finally {
      if (identical(_creating[taskId], operation)) {
        _creating.remove(taskId);
      }
    }
  }

  Future<String> _create(
    String id,
    String providerId,
    String novelId,
    String sourceType,
    String sourceId,
    VideoRequest request,
    List<VideoSourceInput> sources,
    bool draft,
  ) async {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id)) {
      throw const VideoException(
        VideoErrorCode.invalid_request,
        field: 'task_id',
      );
    }
    final existing = await getTask(id);
    if (existing != null) {
      if (existing.novelId != novelId ||
          existing.sourceType != sourceType ||
          existing.sourceId != sourceId ||
          existing.providerId != providerId ||
          existing.draft != draft ||
          existing.draftTaskId != null ||
          sources.length != existing.videoInputs.length ||
          jsonEncode(existing.videoRequest.toJson()) !=
              jsonEncode(request.toJson())) {
        throw const VideoException(
          VideoErrorCode.invalid_request,
          field: 'task_id',
        );
      }
      for (var index = 0; index < sources.length; index++) {
        final source = sources[index];
        final saved = existing.videoInputs[index];
        if (source.role != saved.role ||
            source.mimeType != saved.mimeType ||
            source.assetId != saved.assetId) {
          throw const VideoException(
            VideoErrorCode.invalid_request,
            field: 'task_id',
          );
        }
      }
      return id;
    }
    await database.generationTaskDao.ensureSourceAvailable(
      novelId,
      sourceType,
      sourceId,
    );
    final provider = await database.aiProviderDao.getById(providerId);
    if (provider == null ||
        !provider.enabled ||
        !provider.videoModels.contains(request.modelId)) {
      throw const VideoException(VideoErrorCode.configuration_required);
    }
    final modelSpec = resolveVideoModel(provider, request.modelId);
    if (requiresVideoModelMapping(provider.type) && modelSpec == null) {
      throw const VideoException(
        VideoErrorCode.configuration_required,
        field: 'model',
      );
    }
    if (draft &&
        (request.resolution != modelSpec?.capabilities.draft?.resolution ||
            modelSpec?.capabilities.draft == null)) {
      throw const VideoException(
        VideoErrorCode.invalid_request,
        field: 'draft',
      );
    }
    final inputs = <VideoInput>[];
    for (final source in sources) {
      final size = await source.file.length();
      if (size <= 0 || size > 50 * 1024 * 1024) {
        throw const VideoException(
          VideoErrorCode.invalid_request,
          field: 'file_size',
        );
      }
      inputs.add(
        VideoInput(
          role: source.role,
          assetId: source.assetId,
          mimeType: source.mimeType,
        ),
      );
    }
    await database.generationTaskDao.create(
      GenerationTasksCompanion.insert(
        kind: GenerationKind.video,
        id: id,
        novelId: novelId,
        sourceType: sourceType,
        sourceId: sourceId,
        providerId: providerId,
        providerType: provider.type,
        modelId: request.modelId,
        status: GenerationTaskStatus.prepared,
        draft: Value(draft),
        requestJson: VideoGenerationRequest(
          request,
          inputs: inputs,
          capabilities: modelSpec?.capabilities,
          requestDefaults: provider.isComfy
              ? freezeComfyDefaults(modelSpec?.rawDefaults, id)
              : modelSpec?.rawDefaults,
        ),
      ),
    );
    return id;
  }

  /// 只读校验当前草稿能否生成高清，供授权预览、能力查询与创建共用。
  Future<GenerationTask> inspectDraftCompletion(String draftTaskId) async {
    _requireActive();
    final source = await _requireDraft(draftTaskId);
    final provider = await _provider(source);
    if (!provider.videoModels.contains(source.modelId)) {
      throw const VideoException(VideoErrorCode.configuration_required);
    }
    await _ensureDraftAvailable(source);
    await database.generationTaskDao.ensureSourceAvailable(
      source.novelId,
      source.sourceType,
      source.sourceId,
    );
    return source;
  }

  /// 高清任务始终从原草稿派生，不读取当前编辑器的模型、提示词或参考素材。
  Future<String> createDraftCompletion(String draftTaskId) async {
    final source = await inspectDraftCompletion(draftTaskId);
    await beforeCreate?.call(
      source.novelId,
      source.sourceType,
      source.sourceId,
    );
    return insertWithShortEntityId(
      type: ShortEntityIdType.generationTask,
      tableName: 'generation_tasks',
      idExists: database.generationTaskDao.idExists,
      insert: (id) => database.transaction(() async {
        final source = await inspectDraftCompletion(draftTaskId);
        await database.generationTaskDao.create(
          GenerationTasksCompanion.insert(
            id: id,
            kind: GenerationKind.video,
            novelId: source.novelId,
            sourceType: source.sourceType,
            sourceId: source.sourceId,
            providerId: source.providerId,
            providerType: source.providerType,
            modelId: source.modelId,
            status: GenerationTaskStatus.prepared,
            draftTaskId: Value(source.id),
            requestJson: VideoGenerationRequest(
              source.videoRequest.withResolution(
                source.draftCapabilities!.completionResolution,
              ),
              inputs: source.videoInputs,
              capabilities:
                  (source.requestJson as VideoGenerationRequest).capabilities,
              requestDefaults: (source.requestJson as VideoGenerationRequest)
                  .requestDefaults,
            ),
          ),
        );
      }),
    );
  }

  Future<GenerationTask> _requireDraft(String id) async {
    final source = await getTask(id);
    if (source == null ||
        !source.supportsDraftCompletion ||
        source.status != GenerationTaskStatus.completed ||
        source.providerTaskId?.trim().isNotEmpty != true ||
        source.submittedAt == null) {
      throw const VideoException(
        VideoErrorCode.invalid_request,
        field: 'draft',
      );
    }
    if (source.isDraftExpired(now())) {
      throw const VideoException(
        VideoErrorCode.invalid_request,
        field: 'draft_expired',
      );
    }
    return source;
  }

  Future<void> _ensureDraftAvailable(
    GenerationTask source, {
    String? except,
  }) async {
    final tasks = await database.generationTaskDao
        .watchSource(
          novelId: source.novelId,
          sourceType: source.sourceType,
          sourceId: source.sourceId,
        )
        .first;
    if (tasks.any(
      (task) =>
          task.id != except &&
          task.draftTaskId == source.id &&
          !task.status.isTerminal,
    )) {
      // A missing POST receipt must not allow another paid completion.
      throw const VideoException(
        VideoErrorCode.invalid_request,
        field: 'draft_active_task',
      );
    }
  }

  Future<void> submit(String id, {bool acknowledgeReferenceUpload = false}) =>
      _queueSubmission(id, acknowledgeReferenceUpload, reportAttempt: true);

  Future<void> _queueSubmission(
    String id,
    bool acknowledgeReferenceUpload, {
    required bool reportAttempt,
  }) {
    _requireActive();
    final result = Completer<void>();
    _submissions = _submissions.then((_) async {
      try {
        await _submit(
          id,
          acknowledgeReferenceUpload,
          reportAttempt: reportAttempt,
        );
        result.complete();
      } catch (error, stack) {
        result.completeError(error, stack);
      }
    });
    return result.future;
  }

  Future<void> _submit(
    String id,
    bool acknowledge, {
    required bool reportAttempt,
  }) async {
    PluginFileScope? files;
    _requireActive();
    final preparedTask = await _task(id);
    if (reportAttempt && preparedTask.status == GenerationTaskStatus.prepared) {
      await onGenerationEvent?.call(
        preparedTask,
        MediaGenerationEvent.attempted,
      );
    }
    if (await _cancelUnsubmitted(preparedTask)) {
      return;
    }
    if (preparedTask.status == GenerationTaskStatus.prepared) {
      try {
        await beforeSubmit?.call(preparedTask);
      } catch (_) {
        final recorded = await database.generationTaskDao.transition(
          id,
          {GenerationTaskStatus.prepared},
          const GenerationTasksCompanion(
            errorCode: Value('source_state_pending'),
          ),
        );
        if (recorded) {
          await onGenerationEvent?.call(
            preparedTask,
            MediaGenerationEvent.prepare_failed,
          );
        }
        rethrow;
      }
    }
    if (!_online || !_busy.add(id)) {
      return;
    }
    final cancellation = _beginCall(id);
    try {
      var task = await _task(id);
      if (task.status != GenerationTaskStatus.prepared ||
          await _cancelUnsubmitted(task)) {
        return;
      }
      if (task.draftTaskId == null && task.videoInputs.isNotEmpty) {
        if (acknowledge) {
          await database.appSettingsDao.set(key: _consentKey, value: 'true');
        }
        if (await database.appSettingsDao.get(_consentKey) != 'true') {
          throw const VideoException(
            VideoErrorCode.configuration_required,
            field: 'reference_upload_consent',
          );
        }
      }
      if (!await _status(task, GenerationTaskStatus.uploading)) {
        return;
      }
      task = await _task(id);
      if (task.status != GenerationTaskStatus.uploading ||
          await _cancelUnsubmitted(task)) {
        return;
      }
      final provider = await _provider(task);
      if (provider.isPluginProvider &&
          resolveVideoModel(provider, task.modelId) == null) {
        throw const VideoException(
          VideoErrorCode.configuration_required,
          field: 'model',
        );
      }
      files = PluginFileScope(
        pluginId: provider.pluginId ?? 'builtin:${provider.type}',
        providerId: provider.id,
        taskId: task.id,
      );
      final prepared = await _prepare(task, provider, files, cancellation);
      final transport = providerTransport(provider);
      _clients.add(transport);
      cancellation.onCancel(transport.close);
      try {
        final client = _client(provider, transport, task, cancellation);
        ({String remoteTaskId, Map<String, dynamic>? state})? draftOf;
        if (task.draftTaskId != null) {
          final source = await _requireDraft(task.draftTaskId!);
          await _ensureDraftAvailable(source, except: task.id);
          draftOf = (
            remoteTaskId: source.providerTaskId!,
            state: source.providerState,
          );
        }
        final snapshot = task.requestJson as VideoGenerationRequest;
        final input = SubmitVideoInput(
          request: task.videoRequest,
          references: prepared,
          defaults: snapshot.requestDefaults ?? const {},
          draft: task.draft,
          draftOf: draftOf,
        );
        await client.validateSubmission(input, files);
        final submitting = await database.transaction(() async {
          final current = await _task(id);
          if (current.status != GenerationTaskStatus.uploading ||
              await _cancelUnsubmitted(current)) {
            return false;
          }
          return _status(current, GenerationTaskStatus.submitting);
        });
        if (!submitting) {
          return;
        }
        final receipt = await client.submit(input, files);
        if (receipt is! ProviderSubmitted) {
          throw const VideoException(VideoErrorCode.submission_unknown);
        }
        await recordSubmission(id, receipt);
      } finally {
        _clients.remove(transport);
        transport.close();
      }
    } catch (error, stack) {
      if (error is InvalidVideoReceipt) {
        await recordSubmission(id, error.receipt);
        await _status(
          await _task(id),
          GenerationTaskStatus.reconciliation_required,
          error: 'invalid_response',
          detail: error.detail,
          issue: MediaGenerationEvent.query_interrupted,
        );
      } else if (!_disposed) {
        await _failure(id, error, submitting: true);
        if ((await _task(id)).status == GenerationTaskStatus.cancelled) {
          return;
        }
      }
      _logFailure(id, 'submit', error, stack);
      rethrow;
    } finally {
      files?.revoke();
      _releaseTask(id);
      _schedule();
    }
  }

  /// 已返回的远端身份与本地取消在同一事务内确定最终状态。
  Future<void> recordSubmission(String id, ProviderSubmitted receipt) async {
    await database.transaction(() async {
      final current = await _task(id);
      final paused =
          current.status == GenerationTaskStatus.action_required ||
          current.cancelRequestedAt != null ||
          _disposed;
      final submitted = now();
      final policy = MediaPollingPolicy.video(
        current.videoRequest.durationSeconds,
      );
      final recorded = await database.generationTaskDao.transition(
        id,
        {GenerationTaskStatus.submitting, GenerationTaskStatus.action_required},
        GenerationTasksCompanion(
          providerTaskId: Value(receipt.remoteTaskId),
          providerState: Value(receipt.state),
          submittedAt: Value(submitted),
          status: Value(
            paused
                ? GenerationTaskStatus.action_required
                : GenerationTaskStatus.running,
          ),
          nextPollAt: Value(paused ? null : submitted.add(policy.initial)),
          errorCode: current.status == GenerationTaskStatus.action_required
              ? const Value.absent()
              : Value(paused ? 'local_wait_cancelled' : null),
          errorMessage: current.status == GenerationTaskStatus.action_required
              ? const Value.absent()
              : const Value(null),
          errorDetail: current.status == GenerationTaskStatus.action_required
              ? const Value.absent()
              : const Value(null),
        ),
      );
      if (recorded) {
        if (!_started) {
          _submittedBeforeStart.add(id);
        }
        await onGenerationEvent?.call(current, MediaGenerationEvent.accepted);
        if (current.cancelRequestedAt != null) {
          await onGenerationEvent?.call(
            current,
            MediaGenerationEvent.query_interrupted,
          );
        }
      }
    });
  }

  /// 提交时是否要把本地参考素材上传到存储；已认证进渠道素材库的素材直接引用，不需要上传。
  Future<bool> needsReferenceUpload({
    required String providerId,
    required String modelId,
    required Iterable<String> assetIds,
  }) async {
    final provider = await database.aiProviderDao.getById(providerId);
    final providerAssets =
        provider != null && _supportsProviderAssets(provider, modelId);
    for (final assetId in assetIds) {
      if (await _certifiedAsset(assetId, providerId, providerAssets) == null) {
        return true;
      }
    }
    return false;
  }

  // 是否引用已认证素材由当前实例模型的声明决定。
  bool _supportsProviderAssets(AiProvider provider, String modelId) =>
      resolveVideoModel(
        provider,
        modelId,
      )?.capabilities.supportsCertifiedAssets ==
      true;

  /// 已认证进渠道素材库、可直接引用素材库 id 的记录；否则返回 null。
  Future<ProviderAsset?> _certifiedAsset(
    String assetId,
    String providerId,
    bool providerAssets,
  ) async {
    if (!providerAssets) {
      return null;
    }
    final certified = await database.providerAssetDao.find(assetId, providerId);
    return certified?.status == ProviderAssetStatus.active &&
            certified!.remoteId != null
        ? certified
        : null;
  }

  Future<List<PreparedVideoReference>> _prepare(
    GenerationTask task,
    AiProvider provider,
    PluginFileScope scope,
    AgentCancellationToken cancellation,
  ) async {
    final prepared = <PreparedVideoReference>[];
    if (task.draftTaskId != null) {
      return prepared;
    }
    final snapshot = task.requestJson as VideoGenerationRequest;
    final providerAssets =
        snapshot.capabilities?.supportsCertifiedAssets ??
        _supportsProviderAssets(provider, task.modelId);
    final local = <VideoReference>[];
    final files = <File>[];
    for (final input in task.videoInputs) {
      _requireActive();
      final asset = await database.assetDao.getAsset(input.assetId);
      if (asset == null ||
          asset.path == null ||
          (asset.novelId != null && asset.novelId != task.novelId) ||
          asset.type != input.role.kind.name) {
        throw const VideoException(
          VideoErrorCode.invalid_request,
          field: 'reference',
        );
      }
      final file = _file(asset.path!);
      files.add(file);
      final info = await probeResult(file.path);
      local.add(
        VideoReference(
          role: input.role,
          url: file.uri.toString(),
          mimeType: input.mimeType,
          fileSize: await file.length(),
          mediaInfo: VideoMediaInfo(
            width: info.width,
            height: info.height,
            durationMs: info.duration.inMilliseconds,
            frameRate: info.frameRate,
          ),
        ),
      );
    }
    VideoCapabilities.forProvider(
      provider,
      capabilities: snapshot.capabilities,
      defaults: snapshot.requestDefaults == null
          ? VideoRequestDefaults(
              audio: ConfigValue(task.videoRequest.audio),
              promptExtend: ConfigValue(task.videoRequest.promptExtend),
            )
          : VideoRequestDefaults.fromJson(snapshot.requestDefaults!),
    ).validateLocal(task.videoRequest, local);

    final values = await references.prepareVideos(
      [
        for (final (index, input) in task.videoInputs.indexed)
          (input, files[index], local[index].mediaInfo),
      ],
      provider: provider,
      supportsCertifiedAssets: providerAssets,
      modelId: task.modelId,
      files: scope,
      taskId: task.id,
      cancellation: cancellation,
    );
    return values.map(PreparedVideoReference.fromJson).toList();
  }

  Future<void> start() => _starting ??= (() async {
    try {
      await _start();
    } catch (_) {
      _started = false;
      _starting = null;
      rethrow;
    }
  })();
  Future<void> _start() async {
    _requireActive();
    await references.resume();
    final skipped = <String>{};
    for (final task in await database.generationTaskDao.recoverable(
      kind: GenerationKind.video,
    )) {
      try {
        await _recoverTask(task);
      } catch (error, stack) {
        // 保留任务原状态，跳过本轮，避免一个文件或任务异常阻断其他结果恢复。
        skipped.add(task.id);
        _logFailure(task.id, 'startup recovery', error, stack);
      }
    }
    _started = true;
    await _refreshDue(skipped, recovering: true);
    _submittedBeforeStart.clear();
  }

  Future<void> _recoverTask(GenerationTask task) async {
    if (await _cancelUnsubmitted(task)) {
      return;
    }
    if (task.status == GenerationTaskStatus.submitting &&
        task.providerTaskId == null) {
      await _status(
        task,
        GenerationTaskStatus.submission_unknown,
        error: 'submission_unknown',
        issue: MediaGenerationEvent.submit_unknown,
      );
    } else if (task.status == GenerationTaskStatus.saving ||
        task.status == GenerationTaskStatus.action_required) {
      await _recoverExisting(task);
    } else if (task.status == GenerationTaskStatus.prepared ||
        task.status == GenerationTaskStatus.uploading) {
      await _status(
        task,
        GenerationTaskStatus.prepared,
        error: task.errorCode == 'source_state_pending'
            ? 'source_state_pending'
            : 'awaiting_submission_confirmation',
      );
    }
  }

  void setOnline(bool online) {
    _online = online;
    if (!online) {
      _queries.cancelPending();
      _downloads.cancelPending();
    }
    _schedule(immediate: true);
  }

  void setForeground(bool foreground) {
    _schedule(immediate: foreground);
  }

  Future<void> refreshDue() => _refreshDue(const {});

  Future<void> _refreshDue(
    Set<String> skipped, {
    bool recovering = false,
  }) async {
    if (_disposed || _dispatching) {
      return;
    }
    _dispatching = true;
    final pending = <Future<void>>[];
    try {
      await recoverSources?.call();
      if (_disposed || !_online) {
        return;
      }
      final due =
          (await database.generationTaskDao.recoverable(
            kind: GenerationKind.video,
          )).where(
            (t) =>
                ({
                      GenerationTaskStatus.running,
                      GenerationTaskStatus.saving,
                      GenerationTaskStatus.submitting,
                    }.contains(t.status) ||
                    (t.status == GenerationTaskStatus.reconciliation_required &&
                        t.errorCode == 'invalid_response' &&
                        t.cancelRequestedAt == null)) &&
                !_busy.contains(t.id) &&
                !skipped.contains(t.id) &&
                t.providerTaskId != null &&
                // 启动时立即查回已提交的任务，失败后的退避和 Retry-After 仍生效。
                (t.nextPollAt == null ||
                    !t.nextPollAt!.isAfter(now()) ||
                    (recovering &&
                        !_submittedBeforeStart.contains(t.id) &&
                        t.status == GenerationTaskStatus.running &&
                        t.errorCode == null)),
          );
      for (final task in due) {
        if (_disposed || !_online) {
          break;
        }
        pending.add(_refreshScheduled(task.id));
      }
    } finally {
      // 本轮只独占到期任务的查询与分派。已有下载在等待时，新到期的任务仍要轮询。
      _dispatching = false;
      _schedule();
    }
    if (pending.isNotEmpty) {
      await Future.wait(pending);
      if (!_disposed) {
        await recoverSources?.call();
      }
    }
  }

  Future<void> _refreshScheduled(String id) async {
    try {
      await refresh(id);
    } catch (error, stack) {
      _logFailure(id, 'scheduled refresh', error, stack);
    }
  }

  Future<void> refresh(String id) async {
    if (_disposed || !_online || !_busy.add(id)) {
      return;
    }
    var downloading = false;
    try {
      final ready = await _queries.run(() => _query(id));
      if (ready == null || _disposed || !_online) {
        return;
      }
      await _downloads.run(() async {
        if (_disposed || !_online) {
          return;
        }
        // 等待期间可能已切换渠道配置或暂停，不能继续使用旧回执。
        final task = await _task(id);
        if (_disposed ||
            !_online ||
            task.status != GenerationTaskStatus.saving ||
            task.outputUrl != ready.output.url) {
          return;
        }
        downloading = true;
        // 鉴权头只随本次查询结果在内存中使用；重试时重新查询获取。
        await _save(
          task,
          Uri.parse(ready.output.url),
          ready.provider,
          ready.output.headers,
        );
      });
    } catch (error, stack) {
      if (!_disposed) {
        if (downloading) {
          final current = await _task(id);
          if (current.status == GenerationTaskStatus.saving) {
            await onGenerationEvent?.call(current, _downloadFailure(error));
            await _status(
              current,
              GenerationTaskStatus.saving,
              next: now().add(const Duration(seconds: 10)),
              error: 'download_failed',
              detail: '$error',
            );
          }
        } else {
          await _failure(id, error, submitting: false);
        }
      }
      _logFailure(id, 'query/download', error, stack);
    } finally {
      _releaseTask(id);
    }
  }

  Future<({AiProvider provider, ProviderUrlOutput output})?> _query(
    String id,
  ) async {
    if (_disposed || !_online) {
      return null;
    }
    final cancellation = _beginCall(id);
    http.Client? transport;
    try {
      final task = await _task(id);
      if (!{
            GenerationTaskStatus.running,
            GenerationTaskStatus.saving,
            GenerationTaskStatus.submitting,
            GenerationTaskStatus.reconciliation_required,
          }.contains(task.status) ||
          task.providerTaskId == null) {
        return null;
      }
      if (await _recoverExisting(task)) {
        return null;
      }
      final provider = await _provider(task);
      if (_disposed || !_online || cancellation.isCancellationRequested) {
        return null;
      }
      transport = providerTransport(provider);
      _clients.add(transport);
      cancellation.onCancel(transport.close);
      final client = _client(provider, transport, task, cancellation);
      var queryState = task.providerState;
      if (!provider.isPluginProvider) {
        final stateUrl = queryState?['queryUrl'];
        final queryUrl =
            stateUrl ??
            (queryState == null || queryState.isEmpty ? task.pollingUrl : null);
        if (queryUrl is! String || queryUrl.trim().isEmpty) {
          throw const VideoException(VideoErrorCode.configuration_required);
        }
        queryState = {
          ...?queryState,
          'queryUrl': queryUrl,
          'modelId': task.modelId,
        };
      }
      final result = await client.query(
        ProviderQueryInput(task.providerTaskId!, state: queryState),
      );
      if (_disposed) {
        return null;
      }
      final current = await _task(id);
      if (current.status != task.status) {
        return null;
      }
      _failures.remove(id);
      switch (result) {
        case ProviderPending():
          final checked = now();
          final policy = MediaPollingPolicy.video(
            current.videoRequest.durationSeconds,
          );
          final elapsed = checked.difference(current.submittedAt ?? checked);
          await database.generationTaskDao.transition(
            task.id,
            {task.status},
            GenerationTasksCompanion(
              status: const Value(GenerationTaskStatus.running),
              errorCode: const Value(null),
              errorMessage: const Value(null),
              errorDetail: const Value(null),
              providerState: Value.absentIfNull(result.state),
              nextPollAt: Value(checked.add(policy.afterPending(elapsed))),
            ),
          );
        case ProviderSucceeded():
          if (result.outputs.length != 1 ||
              result.outputs.single is! ProviderUrlOutput) {
            throw const VideoException(VideoErrorCode.invalid_response);
          }
          final output = result.outputs.single as ProviderUrlOutput;
          await onGenerationEvent?.call(task, MediaGenerationEvent.succeeded);
          if (!await database.generationTaskDao.transition(
            task.id,
            {task.status},
            GenerationTasksCompanion(
              status: const Value(GenerationTaskStatus.saving),
              errorCode: const Value(null),
              errorMessage: const Value(null),
              errorDetail: const Value(null),
              outputUrl: Value(output.url),
            ),
          )) {
            return null;
          }
          return (provider: provider, output: output);
        case ProviderFailed():
          await onGenerationEvent?.call(task, MediaGenerationEvent.failed);
          await _status(
            task,
            GenerationTaskStatus.failed,
            error: result.error.code,
            message: result.error.message,
            detail: result.error.detail,
          );
        case ProviderStopped():
          await onGenerationEvent?.call(
            task,
            result.cancelled
                ? MediaGenerationEvent.cancelled
                : MediaGenerationEvent.expired,
          );
          await _status(
            task,
            result.cancelled
                ? GenerationTaskStatus.cancelled
                : GenerationTaskStatus.expired,
            error: result.cancelled ? null : 'result_expired',
          );
        case ProviderUnknown():
          // wan 等渠道在结果保留期后对过期任务返回 UNKNOWN。
          final expired = _outsideQueryWindow(task);
          await _status(
            task,
            expired
                ? GenerationTaskStatus.expired
                : GenerationTaskStatus.reconciliation_required,
            error: expired ? 'result_expired' : 'upstream_unknown',
            detail: result.reason,
            issue: expired
                ? MediaGenerationEvent.query_expired
                : MediaGenerationEvent.query_interrupted,
          );
      }
      return null;
    } finally {
      if (transport != null) {
        _clients.remove(transport);
        transport.close();
      }
      _endCall(id);
    }
  }

  // 匿名上报只使用固定原因，不发送下载地址、文件路径或异常原文。
  static MediaGenerationEvent _downloadFailure(Object error) => switch (error) {
    TimeoutException(duration: _downloadIdleTimeout) =>
      MediaGenerationEvent.download_idle,
    TimeoutException() => MediaGenerationEvent.save_timeout,
    VideoException(statusCode: final int _) =>
      MediaGenerationEvent.download_http,
    VideoException(code: VideoErrorCode.invalid_response) =>
      MediaGenerationEvent.download_invalid,
    FileSystemException() => MediaGenerationEvent.file_write_failed,
    IOException() ||
    http.ClientException() => MediaGenerationEvent.download_network,
    _ => MediaGenerationEvent.save_failed,
  };

  Future<http.StreamedResponse> _download(
    http.Client client,
    Uri url,
    Map<String, String> headers,
  ) async {
    var target = url;
    for (var redirect = 0; redirect <= 5; redirect++) {
      if (!{'http', 'https'}.contains(target.scheme) ||
          target.host.isEmpty ||
          target.userInfo.isNotEmpty) {
        throw const VideoException(VideoErrorCode.invalid_response);
      }
      final response = await client
          .send(
            http.Request('GET', target)
              ..followRedirects = false
              ..headers.addAll(redirect == 0 ? headers : const {}),
          )
          .timeout(_downloadIdleTimeout);
      if (!{301, 302, 303, 307, 308}.contains(response.statusCode)) {
        return response;
      }
      final location = response.headers['location'];
      await response.stream.timeout(_downloadIdleTimeout).drain<void>();
      if (location == null) {
        break;
      }
      target = target.resolve(location);
    }
    throw const VideoException(VideoErrorCode.invalid_response);
  }

  Future<void> _save(
    GenerationTask task,
    Uri url,
    AiProvider provider,
    Map<String, String> headers,
  ) async {
    final relative = RevericPaths.mediaPath(
      task.novelId,
      'video',
      '${task.id}.mp4',
    );
    final target = _file(relative);
    await target.parent.create(recursive: true);
    final partial = File('${target.path}.part');

    final client = downloadTransport(provider);
    _clients.add(client);
    final sink = partial.openWrite();
    try {
      await (() async {
        final response = await _download(client, url, headers);
        if (response.statusCode != 200) {
          throw VideoException(
            VideoErrorCode.unavailable,
            statusCode: response.statusCode,
          );
        }
        final declared = response.contentLength;
        if (declared != null && (declared <= 0 || declared > maxResultBytes)) {
          throw const VideoException(VideoErrorCode.invalid_response);
        }
        var bytes = 0;
        var buffered = 0;
        await for (final chunk in response.stream.timeout(
          _downloadIdleTimeout,
        )) {
          _requireActive();
          bytes += chunk.length;
          if (bytes > maxResultBytes) {
            throw const VideoException(VideoErrorCode.invalid_response);
          }
          sink.add(chunk);
          // 并发下载时定期等待磁盘跟上，避免慢盘积压整段视频。
          buffered += chunk.length;
          if (buffered >= 1024 * 1024) {
            await sink.flush();
            buffered = 0;
          }
        }
        await sink.flush();
        await sink.close();
        if (bytes == 0 || (declared != null && bytes != declared)) {
          throw const VideoException(VideoErrorCode.invalid_response);
        }
      })().timeout(const Duration(minutes: 10));
      // timeout 不会取消原 Future。仅在下载正常结束后提交文件，探测和登记期间仍独占任务。
      if (_disposed ||
          (await _task(task.id)).status != GenerationTaskStatus.saving) {
        return;
      }
      await partial.rename(target.path);
      await _completeExisting(task);
    } finally {
      await sink.close();
      _clients.remove(client);
      client.close();
      if (await partial.exists()) {
        await partial.delete();
      }
    }
  }

  Future<bool> _recoverExisting(GenerationTask task) async {
    try {
      return await _completeExisting(task);
    } catch (error) {
      await onGenerationEvent?.call(
        task,
        error is FileSystemException
            ? MediaGenerationEvent.file_read_failed
            : MediaGenerationEvent.result_state_failed,
      );
      rethrow;
    }
  }

  Future<bool> _completeExisting(GenerationTask task) async {
    if (task.status == GenerationTaskStatus.completed) {
      return task.resultAssetId != null;
    }
    if (task.status != GenerationTaskStatus.saving &&
        task.status != GenerationTaskStatus.action_required) {
      return false;
    }
    final relative = RevericPaths.mediaPath(
      task.novelId,
      'video',
      '${task.id}.mp4',
    );
    final file = _file(relative);
    if (!await file.exists() || await file.length() == 0) {
      return false;
    }
    final hash = (await sha256.bind(file.openRead()).first).toString();
    if (!await database.generationTaskDao.transition(
      task.id,
      {GenerationTaskStatus.saving, GenerationTaskStatus.action_required},
      GenerationTasksCompanion(
        status: const Value(GenerationTaskStatus.saving),
        path: Value(relative),
        outputHash: Value(hash),
        nextPollAt: const Value(null),
        errorCode: const Value(null),
        errorMessage: const Value(null),
        errorDetail: const Value(null),
      ),
    )) {
      return false;
    }
    final current = await _task(task.id);
    if (current.resultAssetId == null) {
      var failure = MediaGenerationEvent.probe_failed;
      try {
        final media = await probeResult(file.path);
        if (!media.hasVideo ||
            media.duration <= Duration.zero ||
            media.width == null ||
            media.height == null) {
          failure = MediaGenerationEvent.invalid_video;
          throw const MediaException(MediaFailure.invalid_media);
        }
        failure = MediaGenerationEvent.asset_registration_failed;
        final title = await sourceName?.call(task);
        final asset = AssetsCompanion.insert(
          id: buildRandomId('ast', length: 12),
          type: 'video',
          purpose: AssetPurpose.production_generated.value,
          name: Value(
            await database.assetDao.uniqueName(
              task.novelId,
              'video',
              title == null ? task.id : '$title.mp4',
            ),
          ),
          novelId: Value(task.novelId),
          source: const Value('generated'),
          path: Value(relative),
          content: Value(
            VideoAssetContent(
              mimeType: 'video/mp4',
              bytes: await file.length(),
              width: media.width,
              height: media.height,
              durationMs: media.duration.inMilliseconds,
            ),
          ),
        );
        await database.transaction(() async {
          final assetId = await database.generationTaskDao.registerResult(
            task.id,
            asset,
          );
          if (assetId != null) {
            await onGenerationEvent?.call(task, MediaGenerationEvent.saved);
          }
        });
      } catch (error, stack) {
        if (error is FileSystemException) {
          failure = MediaGenerationEvent.file_read_failed;
        }
        _log.error(
          'result asset registration failed id=${task.id} reason=${failure.outcome}',
          error: error,
          stackTrace: stack,
        );
        await onGenerationEvent?.call(task, failure);
        await database.generationTaskDao.transition(
          task.id,
          {GenerationTaskStatus.saving},
          const GenerationTasksCompanion(
            status: Value(GenerationTaskStatus.action_required),
            errorCode: Value('asset_registration_failed'),
          ),
        );
      }
    }
    return true;
  }

  /// 只补登记完整本地结果；无需联网或重新提交模型。
  Future<void> retryResultRegistration(String id) async {
    _requireActive();
    if (!_busy.add(id)) {
      return;
    }
    try {
      final task = await _task(id);
      if (!await _recoverExisting(task)) {
        throw const VideoException(
          VideoErrorCode.invalid_request,
          field: 'local_result_missing',
        );
      }
    } finally {
      _releaseTask(id);
    }
  }

  Future<void> retryDownload(String id) async {
    if (_disposed || !_busy.add(id)) {
      return;
    }
    var refreshAfter = false;
    try {
      final task = await _task(id);
      if (await _recoverExisting(task)) {
        return;
      }
      if (!_online) {
        return;
      }
      if (task.providerTaskId == null) {
        throw const VideoException(VideoErrorCode.configuration_required);
      }
      if (!{
        GenerationTaskStatus.completed,
        GenerationTaskStatus.action_required,
        GenerationTaskStatus.saving,
      }.contains(task.status)) {
        return;
      }
      if (task.errorCode?.startsWith('provider_configuration_changed') ==
          true) {
        throw const VideoException(VideoErrorCode.configuration_required);
      }
      refreshAfter = await _status(
        task,
        GenerationTaskStatus.saving,
        clearCancellation: true,
        next: now(),
      );
    } finally {
      _releaseTask(id);
    }
    if (refreshAfter) {
      await refresh(id);
    }
  }

  Future<void> resumeAfterConfigurationFixed(String id) async {
    // A pending POST owns its receipt until it settles; an early resume leaves
    // the configuration pause intact and can be explicitly retried afterwards.
    if (_disposed || !_online || !_busy.add(id)) {
      return;
    }
    var refreshAfter = false;
    var submitAfter = false;
    try {
      final task = await _task(id);
      if (task.status != GenerationTaskStatus.action_required) {
        return;
      }
      await _provider(task);
      if (task.providerTaskId == null) {
        // A configuration edit during POST must never turn uncertainty into a retry.
        if (task.submittedAt != null ||
            task.errorCode == 'provider_configuration_changed') {
          await _status(
            task,
            GenerationTaskStatus.submission_unknown,
            error: 'confirm_original_submission',
            issue: MediaGenerationEvent.submit_unknown,
          );
        } else {
          submitAfter = await _status(task, GenerationTaskStatus.prepared);
        }
      } else {
        refreshAfter = await _status(
          task,
          GenerationTaskStatus.running,
          clearCancellation: true,
          next: now(),
        );
      }
    } finally {
      _releaseTask(id);
    }
    if (submitAfter) {
      // Explicit retry also confirms reference upload; reuse submission guards.
      await _queueSubmission(id, true, reportAttempt: false);
    } else if (refreshAfter) {
      await refresh(id);
    }
  }

  AgentCancellationToken _beginCall(String id) {
    final controller = AgentCancellationController();
    _calls[id] = controller;
    _cancelSubscriptions[id] = database.generationTaskDao.watchTask(id).listen((
      task,
    ) {
      // 提交请求已发出时中断只会丢失远端身份，不能撤销计费。
      if (task?.cancelRequestedAt != null &&
          task?.status != GenerationTaskStatus.submitting &&
          task?.status != GenerationTaskStatus.saving) {
        controller.cancel();
      }
    });
    return controller.token;
  }

  void _endCall(String id) {
    _calls.remove(id);
    unawaited(_cancelSubscriptions.remove(id)?.cancel());
  }

  void _releaseTask(String id) {
    _endCall(id);
    _busy.remove(id);
    if (_busy.isEmpty) {
      _idle?.complete();
      _idle = null;
    }
  }

  void _logFailure(
    String id,
    String operation,
    Object error,
    StackTrace stack,
  ) {
    if (error is VideoException) {
      _log.error(
        '$operation failed id=$id code=${error.code.name} '
        'status=${error.statusCode} field=${error.field} '
        'providerMessage=${error.providerMessage} detail=${error.detail}',
        error: error,
        stackTrace: stack,
      );
    } else {
      _log.error('$operation failed id=$id', error: error, stackTrace: stack);
    }
  }

  Future<void> _failure(
    String id,
    Object error, {
    required bool submitting,
  }) async {
    final task = await _task(id);
    if (task.status == GenerationTaskStatus.cancelled) {
      return;
    }
    if (task.status == GenerationTaskStatus.action_required &&
        task.errorCode?.startsWith('provider_configuration_changed') == true) {
      return;
    }
    // 用户已经取消，而且视频还没提交到远端。上传中断记成已取消。
    if (task.cancelRequestedAt != null &&
        task.providerTaskId == null &&
        {
          GenerationTaskStatus.prepared,
          GenerationTaskStatus.uploading,
        }.contains(task.status)) {
      await _cancelUnsubmitted(task);
      return;
    }
    if (task.cancelRequestedAt != null &&
        task.providerTaskId != null &&
        task.status != GenerationTaskStatus.saving) {
      await _status(
        task,
        GenerationTaskStatus.action_required,
        error: 'local_wait_cancelled',
        issue: MediaGenerationEvent.query_interrupted,
      );
      return;
    }
    final code = error is VideoException
        ? error.code
        : VideoErrorCode.unavailable;
    final message = error is VideoException && error.providerMessage != null
        ? error.providerMessage
        : error is VideoException && error.messageKey != null
        ? tr(error.messageKey!)
        : error is VideoException && error.field == 'draft_expired'
        ? tr(LocaleKeys.productionDraftExpiredHint)
        : null;
    final detail = error is VideoException ? error.detail : null;
    if (task.draftTaskId != null &&
        error is VideoException &&
        error.field == 'draft_expired' &&
        task.providerTaskId == null &&
        task.status != GenerationTaskStatus.submitting) {
      await _status(
        task,
        GenerationTaskStatus.expired,
        error: 'draft_expired',
        message: message,
        detail: detail,
        issue: MediaGenerationEvent.prepare_failed,
      );
      return;
    }
    if (task.status == GenerationTaskStatus.submitting) {
      final statusCode = error is VideoException ? error.statusCode : null;
      await _status(
        task,
        (statusCode != null && statusCode >= 500 && statusCode < 600) ||
                {
                  VideoErrorCode.authentication,
                  VideoErrorCode.rejected,
                  VideoErrorCode.rate_limited,
                  VideoErrorCode.invalid_request,
                }.contains(code)
            ? GenerationTaskStatus.failed
            : GenerationTaskStatus.submission_unknown,
        error: code.name,
        message: message,
        detail: detail,
        issue: switch (code) {
          _ when statusCode == 408 || (statusCode ?? 0) >= 500 =>
            MediaGenerationEvent.submit_unknown,
          VideoErrorCode.rate_limited =>
            MediaGenerationEvent.submit_rate_limited,
          VideoErrorCode.authentication ||
          VideoErrorCode.rejected ||
          VideoErrorCode.invalid_request =>
            MediaGenerationEvent.submit_rejected,
          _ => MediaGenerationEvent.submit_unknown,
        },
      );
    } else if (submitting ||
        task.status == GenerationTaskStatus.prepared ||
        task.status == GenerationTaskStatus.uploading) {
      await _status(
        task,
        GenerationTaskStatus.failed,
        error: code.name,
        message: message,
        detail: detail,
        issue: task.providerTaskId == null
            ? MediaGenerationEvent.prepare_failed
            : MediaGenerationEvent.query_interrupted,
      );
    } else if (error is FileSystemException ||
        code == VideoErrorCode.invalid_request ||
        (code == VideoErrorCode.rejected &&
            !MediaPollingPolicy.retryableStatus(
              error is VideoException ? error.statusCode : null,
            )) ||
        code == VideoErrorCode.authentication ||
        code == VideoErrorCode.configuration_required) {
      await _status(
        task,
        GenerationTaskStatus.action_required,
        error: code.name,
        message: message,
        detail: detail,
        issue:
            task.providerTaskId != null &&
                task.status != GenerationTaskStatus.saving
            ? MediaGenerationEvent.query_interrupted
            : null,
      );
    } else if (code == VideoErrorCode.not_found) {
      final expired = _outsideQueryWindow(task);
      await _status(
        task,
        expired
            ? GenerationTaskStatus.expired
            : GenerationTaskStatus.reconciliation_required,
        error: expired ? 'result_expired' : 'upstream_not_found',
        message: message,
        detail: detail,
        issue: expired
            ? MediaGenerationEvent.query_expired
            : MediaGenerationEvent.query_interrupted,
      );
    } else if (code == VideoErrorCode.invalid_response &&
        task.status == GenerationTaskStatus.saving) {
      await _status(
        task,
        GenerationTaskStatus.action_required,
        error: code.name,
        message: message,
        detail: detail,
      );
    } else {
      final failures = (_failures[id] ?? 0) + 1;
      _failures[id] = failures;
      final delay = MediaPollingPolicy.backoff(
        failures,
        random: random,
        retryAfter: error is VideoException ? error.retryAfter : null,
      );
      await _status(
        task,
        task.status == GenerationTaskStatus.reconciliation_required
            ? GenerationTaskStatus.running
            : task.status,
        next: now().add(delay),
        error: code.name,
        message: message,
        detail: detail,
        issue:
            task.providerTaskId != null &&
                task.status != GenerationTaskStatus.saving
            ? MediaGenerationEvent.query_interrupted
            : null,
      );
    }
  }

  Future<AiProvider> _provider(GenerationTask task) async {
    await pluginHost?.start();
    final provider = await database.aiProviderDao.getById(task.providerId);
    if (provider == null ||
        !provider.enabled ||
        provider.type != task.providerType ||
        !provider.hasCredentialConfiguration ||
        (provider.isPluginProvider &&
            pluginHost?.providerHasMethod(provider.pluginId!, 'video.submit') !=
                true)) {
      throw const VideoException(VideoErrorCode.configuration_required);
    }
    return provider;
  }

  bool _outsideQueryWindow(GenerationTask task) {
    final retention = switch (aiProviderTypeConfigFor(
      task.providerType,
    )?.videoProtocol) {
      VideoProtocol.wan_video => const Duration(hours: 24),
      VideoProtocol.minimax_video_v2 => const Duration(days: 7),
      _ => null,
    };
    return retention != null &&
        task.submittedAt != null &&
        !task.submittedAt!.add(retention).isAfter(now());
  }

  VideoClient _client(
    AiProvider provider,
    http.Client transport,
    GenerationTask task,
    AgentCancellationToken cancellation,
  ) {
    final taskId = task.id;
    if (provider.isPluginProvider) {
      final host = pluginHost;
      if (host == null) {
        throw const VideoException(VideoErrorCode.configuration_required);
      }
      return PluginVideoClient(
        provider: provider,
        host: host,
        taskId: taskId,
        httpClient: transport,
        cancellation: cancellation,
      );
    }
    final type = provider.type;
    final endpoint = Uri.parse(provider.effectiveBaseUrl);
    final apiKey = provider.effectiveApiKey;
    return switch (aiProviderTypeConfigFor(type)?.videoProtocol) {
      VideoProtocol.comfyui => ComfyVideoClient(
        provider,
        taskId,
        httpClient: transport,
      ),
      VideoProtocol.bach_video => BachVideoClient(
        httpClient: transport,
        providerType: type,
        endpoint: endpoint,
        apiKey: apiKey,
      ),
      VideoProtocol.atlascloud_video => AtlasCloudVideoClient(
        httpClient: transport,
        providerType: type,
        apiKey: apiKey,
      ),
      VideoProtocol.apibar_video => ApiBarVideoClient(
        provider,
        transport,
        taskId: taskId,
      ),
      VideoProtocol.new_api_video => NewApiClient(provider).video(transport),
      VideoProtocol.openrouter_video => OpenRouterVideoClient(
        httpClient: transport,
        providerType: type,
        providerId: provider.id,
        apiKey: apiKey,
      ),
      VideoProtocol.agnes_video => AgnesVideoClient(
        httpClient: transport,
        providerType: type,
        endpoint: endpoint,
        apiKey: apiKey,
      ),
      VideoProtocol.tokendance_video => tokenDanceVideoClient(
        provider,
        task.videoRequest,
        transport,
        pollingUrl:
            task.providerState?['queryUrl'] as String? ?? task.pollingUrl,
      ),
      VideoProtocol.modelgo_video => modelGoVideoClient(
        provider,
        task.modelId,
        transport,
        pollingUrl:
            task.providerState?['queryUrl'] as String? ?? task.pollingUrl,
      ),
      VideoProtocol.ark_video => ArkVideoClient(
        httpClient: transport,
        providerType: type,
        endpoint: endpoint,
        apiKey: apiKey,
      ),
      VideoProtocol.wan_video => WanVideoClient(
        httpClient: transport,
        providerType: type,
        endpoint: wanVideoEndpoint(provider.effectiveBaseUrl),
        apiKey: apiKey,
      ),
      VideoProtocol.minimax_video_v2 => MinimaxVideoClient(
        httpClient: transport,
        providerType: type,
        endpoint: endpoint,
        apiKey: apiKey,
      ),
      VideoProtocol.purefox_media => PurefoxVideoClient(
        httpClient: transport,
        providerType: type,
        providerId: provider.id,
        endpoint: endpoint,
        apiKey: apiKey,
      ),
      null => throw const VideoException(VideoErrorCode.configuration_required),
    };
  }

  Future<GenerationTask> _task(String id) async =>
      await getTask(id) ??
      (throw const VideoException(
        VideoErrorCode.invalid_request,
        field: 'task_id',
      ));
  Future<bool> _cancelUnsubmitted(GenerationTask task) async {
    if (task.cancelRequestedAt == null ||
        task.providerTaskId != null ||
        !{
          GenerationTaskStatus.prepared,
          GenerationTaskStatus.uploading,
        }.contains(task.status)) {
      return false;
    }
    await _status(
      task,
      GenerationTaskStatus.cancelled,
      issue: MediaGenerationEvent.cancelled_before_submit,
    );
    return true;
  }

  Future<bool> _status(
    GenerationTask task,
    GenerationTaskStatus status, {
    DateTime? next,
    String? error,
    String? message,
    String? detail,
    bool clearCancellation = false,
    MediaGenerationEvent? issue,
  }) async {
    final changed = await database.generationTaskDao.transition(
      task.id,
      {task.status},
      GenerationTasksCompanion(
        status: Value(status),
        nextPollAt: Value(next),
        cancelRequestedAt: clearCancellation
            ? const Value(null)
            : const Value.absent(),
        errorCode: Value(error),
        errorMessage: Value(message),
        errorDetail: Value(detail),
      ),
    );
    if (changed && issue != null) {
      await onGenerationEvent?.call(task, issue);
    }
    return changed;
  }

  File _file(String relative) {
    final normalized = p.normalize(relative);
    if (p.isAbsolute(relative) ||
        normalized == '.' ||
        p.split(normalized).first == '..') {
      throw const VideoException(
        VideoErrorCode.invalid_request,
        field: 'file_path',
      );
    }
    return File(p.join(rootDirectory.path, normalized));
  }

  void _requireActive() {
    if (_disposed) {
      throw StateError('Video task service disposed');
    }
  }

  void _schedule({bool immediate = false}) {
    _timer?.cancel();
    if (!_started ||
        _disposed ||
        (!_online && recoverSources == null) ||
        _dispatching) {
      return;
    }
    _timer = Timer(
      immediate ? Duration.zero : const Duration(seconds: 1),
      () => unawaited(refreshDue()),
    );
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _queries.cancelPending();
    _downloads.cancelPending();
    for (final call in _calls.values) {
      call.cancel();
    }
    for (final client in _clients) {
      client.close();
    }
    _clients.clear();
  }

  Future<void> shutdown() async {
    dispose();
    await _submissions;
    await Future.wait(_creating.values.toList());
    if (_busy.isNotEmpty) {
      _idle ??= Completer<void>();
      await _idle!.future;
    }
  }
}
