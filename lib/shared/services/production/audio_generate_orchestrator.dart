// 职责: 冻结音频请求、校验参考文件，并编排可取消的生成和结果保存。
// 关联文件:
//   lib/shared/services/production/audio_service.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/models/audio/request.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import '../../database/novel_content_database.dart';
import '../../models/ai_provider.dart';
import '../../models/work_ref.dart';
import '../../models/audio/request.dart';
import '../../models/audio/settings.dart';
import '../../models/generation/task.dart';
import '../../models/storyboard/prompt.dart';
import '../../models/video/request.dart';
import '../../models/audio/result.dart';
import '../../models/audio/exception.dart';
import '../../logger/app_logger.dart';
export '../../models/audio/result.dart';
import '../ai/audio/retry.dart';
import '../ai/media_diagnostics.dart';
import '../ai/media_polling_policy.dart';
import '../storyboard/service.dart';
import 'asset_queries.dart';
import 'audio_service.dart';
import 'canvas_service.dart';
import 'inputs.dart';
import 'library_service.dart';

final _log = AppLogger.forModule('AudioTasks');

typedef ProductionAudioInvoke =
    Future<AudioGenerationResult> Function(
      AiProvider provider,
      AudioRequest request,
      List<Uint8List> references,
      Future<void> abortTrigger,
    );

typedef ProductionAudioQuery =
    Future<AudioGenerationResult> Function(
      AiProvider provider,
      String predictionId,
      Future<void> abortTrigger,
    );

class ProductionAudioPreview {
  const ProductionAudioPreview(this.target, this.request);
  final ProductionInputTarget target;
  String get novelId => target.canvas.work.workId;
  String get nodeId => target.nodeId;
  String get sourceId => target.clipId;
  final AudioRequest request;
  String get sourceType => 'production_clip';
}

class ProductionAudioGenerateOrchestrator {
  bool cancelled = false;
  final _abort = Completer<void>();
  void cancel() {
    cancelled = true;
    if (!_abort.isCompleted) {
      _abort.complete();
    }
  }

  Future<List<Uint8List>> prepareReferences(
    AudioRequest request,
    MediaLibraryService library, {
    required WorkRef work,
  }) async {
    final assets = LocalWorkAssets(library.database, work);
    final references = <Uint8List>[];
    for (final ref in request.references) {
      if (cancelled) {
        throw const AudioException('cancelled');
      }
      final asset = await assets.get(ref.assetId);
      if (asset == null ||
          asset.path == null ||
          asset.type != ref.kind ||
          !const {'audio', 'image'}.contains(ref.kind)) {
        throw const AudioException('invalid_reference');
      }
      try {
        references.add(await File(library.resolve(asset)).readAsBytes());
      } on FileSystemException catch (error, stack) {
        _log.error(
          'reference read failed type=${error.runtimeType} code=${error.osError?.errorCode}',
          stackTrace: stack,
        );
        throw const AudioException('invalid_reference');
      }
    }
    if (cancelled) {
      throw const AudioException('cancelled');
    }
    return references;
  }

  Future<ProductionAudioPreview> preview(
    ProductionCanvasService service,
    String nodeId,
  ) async {
    final snapshot = await service.inputQueries.generation(nodeId);
    final node = snapshot.node;
    if (node.type != canvasNodeTypeAudio || node.clipId == null) {
      _log.warning(
        'Audio preview rejected nodeId=$nodeId '
        'code=invalid_config reason=invalid_audio_node',
      );
      throw const StoryboardException('invalid_config');
    }
    final clip = snapshot.clip;
    final provider = clip.providerId == null
        ? null
        : await service.inputQueries.provider(clip.providerId!);
    final modelId = clip.modelId ?? '';
    final configurationFailure = switch (provider) {
      null when clip.providerId == null => 'provider_not_selected',
      null => 'provider_not_found',
      AiProvider(enabled: false) => 'provider_disabled',
      _ when modelId.isEmpty => 'model_not_selected',
      AiProvider(:final availableAudioModels)
          when !availableAudioModels.contains(modelId) =>
        'model_not_configured',
      _ => null,
    };
    if (provider == null || configurationFailure != null) {
      final model = safeMediaDiagnostic(
        modelId,
        provider?.effectiveApiKey ?? '',
      );
      _log.warning(
        'Audio preview rejected clipId=${clip.id} providerId=${clip.providerId} '
        'providerType=${provider?.type} modelId=$model '
        'code=invalid_config reason=$configurationFailure',
      );
      throw const StoryboardException('invalid_config');
    }
    final textInputs = snapshot.texts;
    final inputs = snapshot.inputs
        .where((input) => !input.isPrompt)
        .map(snapshot.media)
        .toList();
    final references = await _readAudioReferences(
      service,
      inputs,
      canvasId: node.canvasId,
    );
    final capability = AudioCapabilities.forProvider(modelId, provider);
    final prompt = compileAudioPrompt(
      clip.prompt,
      references,
      placeholders: capability.model.supportsAudioReferencePlaceholders,
      textInputs: textInputs,
    );
    final parameters = audioParametersFromStyle(
      node.style,
      clip.providerId,
      clip.modelId,
    );
    final request = resolveAudioRequest(
      provider.type,
      AudioRequest(
        providerId: provider.id,
        modelId: modelId,
        prompt: prompt,
        originalPrompt: StoryboardPrompt.parse(
          clip.prompt,
        ).render(textInputs: textInputs, reference: (part) => part.text),
        references: references,
        parameters: parameters,
      ),
    );
    return ProductionAudioPreview(service.inputTarget(node), request);
  }

  Future<void> run(
    AudioTaskService jobs,
    String id,
    AudioRequest request,
    AiProvider provider,
  ) async {
    try {
      final task = await jobs.requireRun(id);
      if (cancelled || task.status != GenerationTaskStatus.running) {
        return;
      }
      final references = await prepareReferences(
        request,
        jobs.library,
        work: localWorkRef(task.novelId),
      );
      if (cancelled) {
        return;
      }
      final result = await jobs.invoke(
        provider,
        request,
        references,
        _abort.future,
      );
      if (cancelled) {
        return;
      }
      if (result.isPending) {
        await jobs.recordPrediction(id, result.providerTaskId!);
        await poll(jobs, id, provider, result.providerTaskId!);
        return;
      }
      await jobs.recordOutput(id, result);
      if (!cancelled) {
        await jobs.saveOutput(id);
      }
    } catch (error, stack) {
      if (!cancelled) {
        await jobs.recordFailure(id, error, stack);
      }
    } finally {
      if (!_abort.isCompleted) {
        _abort.complete();
      }
    }
  }

  Future<void> poll(
    AudioTaskService jobs,
    String id,
    AiProvider provider,
    String predictionId, {
    bool resume = false,
  }) async {
    final query = jobs.query;
    if (query == null) {
      throw const AudioException('invalid_config');
    }
    final result = await waitForAudioPrediction(
      query,
      provider,
      predictionId,
      _abort.future,
      interval: jobs.pollInterval,
      resume: resume,
    );
    if (!cancelled) {
      await jobs.recordOutput(id, result);
      if (!cancelled) {
        await jobs.saveOutput(id);
      }
    }
  }
}

/// Poll an accepted task without submitting another charged request.
Future<AudioGenerationResult> waitForAudioPrediction(
  ProductionAudioQuery query,
  AiProvider provider,
  String predictionId,
  Future<void> abort, {
  Duration? interval,
  bool resume = false,
}) async {
  final stopped = Completer<void>();
  void stop() {
    if (!stopped.isCompleted) {
      stopped.complete();
    }
  }

  unawaited(abort.then((_) => stop()));
  final deadline = Timer(const Duration(minutes: 30), stop);
  final schedule = MediaPollSchedule(
    MediaPollingPolicy.audio,
    resume: resume,
    interval: interval,
  );
  try {
    await Future<void>.value();
    while (!stopped.isCompleted) {
      await schedule.wait(stopped.future);
      if (stopped.isCompleted) {
        break;
      }
      try {
        final result = await Future.any<AudioGenerationResult?>([
          query(provider, predictionId, stopped.future),
          stopped.future.then((_) => null),
        ]);
        if (result == null || stopped.isCompleted) {
          break;
        }
        if (!result.isPending) {
          return result;
        }
        schedule.pending();
      } catch (error) {
        if (stopped.isCompleted) {
          break;
        }
        if (!retryableAudioQuery(error)) {
          rethrow;
        }
        schedule.retry(error is AudioException ? error.retryAfter : null);
        _log.warning(
          'query retry provider=${provider.id} prediction=$predictionId '
          'delay_ms=${schedule.delay.inMilliseconds} error=${safeMediaDiagnostic(error, provider.effectiveApiKey)}',
        );
      }
    }
    throw AudioException(deadline.isActive ? 'cancelled' : 'unavailable');
  } finally {
    deadline.cancel();
    stop();
  }
}

/// Resolve and validate the exact files before task creation or upload.
Future<List<AudioReference>> resolveAudioReferences(
  ProductionCanvasService service,
  String modelId,
  List<ProductionInput> inputs, {
  required String? providerId,
  required String canvasId,
}) async {
  final provider = providerId == null
      ? null
      : await service.inputQueries.provider(providerId);
  if (provider == null) {
    throw const AudioException('invalid_config');
  }
  final references = await _readAudioReferences(
    service,
    inputs,
    canvasId: canvasId,
  );
  AudioCapabilities.forProvider(
    modelId,
    provider,
  ).validateReferences(references);
  return references;
}

Future<List<AudioReference>> _readAudioReferences(
  ProductionCanvasService service,
  List<ProductionInput> inputs, {
  required String canvasId,
}) async {
  final mediaInputs = inputs.where((input) => !input.isPrompt);
  if (inputs.map((r) => r.identity).toSet().length != inputs.length) {
    throw const AudioException('invalid_reference');
  }
  final references = <AudioReference>[];
  for (final input in mediaInputs) {
    if (!{'reference_audio', 'reference_image'}.contains(input.role.name)) {
      throw const AudioException('audio_reference_format');
    }
    final sourceAsset = await service.inputQueries.asset(
      input,
      canvasId: canvasId,
    );
    final asset = await service.requireFile(
      sourceAsset.path!,
      type: input.role.kind.name,
    );
    final file = File(service.library.resolvePath(asset.path));
    final size = await file.length();
    final info = await service.library.probePath(asset.path);
    if ((asset.type == 'audio' &&
            (!info.hasAudio ||
                info.hasVideo ||
                (asset.mimeType == 'audio/ogg' &&
                    info.audioCodec != 'opus'))) ||
        (asset.type == 'image' &&
            (!info.hasVideo ||
                !{'png', 'mjpeg', 'webp'}.contains(info.videoCodec)))) {
      throw const AudioException('audio_reference_format');
    }
    final reference = AudioReference(
      assetId: sourceAsset.id,
      kind: asset.type,
      mimeType: asset.mimeType,
      bytes: size,
      durationMs: asset.type == 'audio' ? info.duration.inMilliseconds : null,
      inputId: input.id,
    );
    references.add(reference);
  }
  return references;
}

String compileAudioPrompt(
  String source,
  List<AudioReference> references, {
  bool placeholders = true,
  Map<String, String> textInputs = const {},
}) => renderAudioPrompt(
  source,
  [for (final ref in references) (id: ref.inputId, kind: ref.kind)],
  placeholders: placeholders,
  textInputs: textInputs,
);

String renderAudioPrompt(
  String source,
  List<({String? id, String kind})> references, {
  required bool placeholders,
  required Map<String, String> textInputs,
}) {
  final parsed = StoryboardPrompt.parse(source);
  return parsed.render(
    textInputs: textInputs,
    reference: (part) {
      final index = references.indexWhere((r) => r.id == part.inputId);
      if (index < 0 || references[index].kind != 'audio') {
        throw const AudioException('invalid_reference');
      }
      return placeholders ? '@Audio${index + 1}' : '';
    },
  );
}
