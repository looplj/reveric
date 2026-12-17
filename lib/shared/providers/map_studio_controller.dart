// 职责: 地图工作台状态控制 — 生成状态机、采用/重画与地点位置回写
// 关联文件:
//   lib/shared/services/generate_map_orchestrator.dart
//   lib/shared/providers/map_studio_providers.dart
//   lib/shared/providers/maps_providers.dart
//   lib/shared/models/map_agent.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/map_editor.json
//   assets/translations/zh-CN/map_editor.json
// 遵循的 Rules:
//   .agents/rules/state-management.md
//   .agents/rules/error-handling.md

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Provider;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../database/app_database.dart' show AssetMediaSummary;
import '../database/novel_content_database.dart';
import '../localization/locale_keys.dart';
import '../logger/app_logger.dart';
import '../models/map_agent.dart' show mapCustomStyleId;
import '../models/map_asset_metadata.dart';
import '../models/map_studio_models.dart';
import '../models/map_studio_nav.dart' show mapLocationAncestors;
import '../models/work_ref.dart';
import '../services/generate_map_orchestrator.dart';
import '../services/map_prompt_builder.dart';
import '../services/map_queries.dart';
import 'map_studio_providers.dart';
import 'maps_providers.dart';
import 'novel_providers.dart';

part 'map_studio_controller.g.dart';

final _log = AppLogger.forModule('MapStudio');

/// 同一作品内所有地图共用生成计数，最后一个工作台与生成任务离开后释放。
final mapGenerationActivityProvider = Provider.autoDispose
    .family<ValueNotifier<int>, WorkRef>((ref, work) {
      final count = ValueNotifier<int>(0);
      ref.onDispose(count.dispose);
      return count;
    });

enum MapStudioPhase {
  /// 正常浏览（含「这张地图还没画」的空态，由 settings 推导）。
  viewing,

  generating,

  /// 出图并完成地点识别，等待采用或重画。
  review,
}

class MapStudioState {
  const MapStudioState({
    this.phase = MapStudioPhase.viewing,
    this.stageIndex = 0,
    this.stageNote = '',
    this.imageCallsSpent = 0,
    this.totalImageCalls = 0,
    this.draft,
    this.errorMessage,
    this.requiresPlaceRecognition = false,
  });

  final MapStudioPhase phase;
  final int stageIndex;
  final String stageNote;
  final int imageCallsSpent;

  /// 本次生成计划发出的图片调用总数（固定一张地图）。
  final int totalImageCalls;

  final MapGenerationDraft? draft;
  final String? errorMessage;
  final bool requiresPlaceRecognition;

  bool get isBusy => phase == MapStudioPhase.generating;

  MapStudioState copyWith({
    MapStudioPhase? phase,
    int? stageIndex,
    String? stageNote,
    int? imageCallsSpent,
    int? totalImageCalls,
    MapGenerationDraft? draft,
    bool clearDraft = false,
    String? errorMessage,
    bool clearError = false,
    bool? requiresPlaceRecognition,
  }) {
    return MapStudioState(
      phase: phase ?? this.phase,
      stageIndex: stageIndex ?? this.stageIndex,
      stageNote: stageNote ?? this.stageNote,
      imageCallsSpent: imageCallsSpent ?? this.imageCallsSpent,
      totalImageCalls: totalImageCalls ?? this.totalImageCalls,
      draft: clearDraft ? null : (draft ?? this.draft),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      requiresPlaceRecognition:
          requiresPlaceRecognition ?? this.requiresPlaceRecognition,
    );
  }
}

@riverpod
class MapStudioController extends _$MapStudioController {
  bool _cancelled = false;

  /// 本实例是否已计入 [mapGenerationActivityProvider]；保证增减各至多一次。
  bool _generationCounted = false;

  /// 生成期间持有作品级活动计数。
  void _holdGenerationActivity() {
    if (_generationCounted) {
      return;
    }
    _generationCounted = true;
    _activity.value++;
  }

  void _releaseGenerationActivity() {
    if (!_generationCounted) {
      return;
    }
    _generationCounted = false;
    _activity.value--;
  }

  late ValueNotifier<int> _activity;
  int _previewRevision = 0;

  @override
  MapStudioState build(MapRef target) {
    _activity = ref.watch(mapGenerationActivityProvider(target.work));
    ref.onDispose(() {
      _cancelled = true;
      _releaseGenerationActivity();
    });
    return const MapStudioState();
  }

  Future<MapQueries> _localQueries() {
    if (target.work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    return ref.read(mapQueriesProvider(target.work).future);
  }

  GenerateMapOrchestrator _orchestrator({
    required ({NovelMap map, List<Location> locations}) input,
    MapGenerationImageReady? onImageReady,
  }) {
    final generate = ref.read(
      mapImageGenerateCallbackProvider(modelId: _generationOptionId),
    );
    final edit = ref.read(
      mapImageEditCallbackProvider(modelId: _generationOptionId),
    );
    final selectedModel = _generationModelId;
    return GenerateMapOrchestrator(
      input: input,
      imageChoices: ref.read(mapImageChoicesProvider(_generationOptionId)),
      imageGenerateCallback: generate == null
          ? null
          : (prompt, {model, size, quality, complexity, options}) => generate(
              prompt,
              model: model ?? selectedModel,
              size: size,
              quality: quality,
              complexity: complexity,
              options: options,
            ),
      imageEditCallback: edit == null
          ? null
          : (
              prompt, {
              required imageData,
              model,
              size,
              quality,
              complexity,
              options,
            }) => edit(
              prompt,
              imageData: imageData,
              model: model ?? selectedModel,
              size: size,
              quality: quality,
              complexity: complexity,
              options: options,
            ),
      placeNameReader: ref.read(mapPlaceNameReaderProvider),
      onProgress: (stage, note) {
        state = state.copyWith(stageIndex: stage.index, stageNote: note);
      },
      isCancelled: () => _cancelled,
      onImageReady: onImageReady,
    );
  }

  /// 生成一张地图并自动采用；历史图片仍可预览后恢复。
  Future<void> generate(
    MapGenerationRequest request, {
    required String sourceMapName,
  }) async {
    if (state.isBusy) {
      return;
    }
    if (target.work.source != localSource) {
      state = state.copyWith(errorMessage: tr(LocaleKeys.commonReadOnly));
      return;
    }
    final selection = ref.read(
      mapDraftImageModelSelectionProvider(request.modelId),
    );
    if (selection == null) {
      state = state.copyWith(
        errorMessage: tr(LocaleKeys.aiModelUnavailableReselect),
      );
      return;
    }
    _generationOptionId =
        request.modelId ?? '${selection.config.id}::${selection.model}';
    _generationModelId = selection.model;
    final keepAlive = ref.keepAlive();
    _previewRevision++;
    _lastRequest = request;
    _lastSourceMapName = sourceMapName;
    _cancelled = false;
    _holdGenerationActivity();
    state = state.copyWith(
      phase: MapStudioPhase.generating,
      stageIndex: 0,
      stageNote: '',
      imageCallsSpent: 0,
      totalImageCalls: 1,
      clearDraft: true,
      clearError: true,
      requiresPlaceRecognition: false,
    );
    try {
      final queries = await _localQueries();
      final input = await queries.getGenerationInput(target);
      final (:map, :locations) = input;
      if (map.locationId == null ||
          !locations.any((location) => location.parentId == map.locationId)) {
        throw MapGenerationException(
          tr(LocaleKeys.mapEditorStudioNeedsLocations),
        );
      }
      final referenceBytes = request.referenceCurrentImage
          ? await _imageBytes(queries, map)
          : null;
      final parentReference = await _parentReference(
        queries,
        request.parentReferenceMapId,
        map.locationId!,
        locations,
      );
      String? persistenceError;
      final draft =
          await _orchestrator(
            input: input,
            onImageReady: (draft) async {
              try {
                return await _persistDraftAsset(
                  draft: draft,
                  request: request,
                  sourceMapName: sourceMapName,
                );
              } catch (error, stackTrace) {
                _log.error(
                  '[DB] map asset persistence failed: '
                  'table=Assets mapId=${target.mapId}',
                  error: error,
                  stackTrace: stackTrace,
                );
                persistenceError = tr(
                  LocaleKeys.mapEditorStudioAssetSaveFailed,
                );
                return draft;
              }
            },
          ).generate(
            request: request,
            referenceImageBytes: referenceBytes,
            parentReferenceBytes: parentReference?.bytes,
            parentReferenceName: parentReference?.name,
          );
      state = state.copyWith(
        phase: MapStudioPhase.review,
        draft: draft,
        imageCallsSpent: draft.imageCallsSpent,
        errorMessage: persistenceError,
        clearError: persistenceError == null,
      );
      await adopt();
    } on MapGenerationCancelledException {
      state = const MapStudioState(
        phase: MapStudioPhase.viewing,
        errorMessage: '已停止。已经画出来的那张仍会计费',
      );
    } on MapGenerationException catch (error) {
      state = state.copyWith(
        phase: MapStudioPhase.viewing,
        errorMessage: error.message,
      );
    } catch (error, stackTrace) {
      _log.error('map generation failed', error: error, stackTrace: stackTrace);
      state = state.copyWith(
        phase: MapStudioPhase.viewing,
        errorMessage: tr(LocaleKeys.aiImageGenerationFailed),
      );
    } finally {
      _releaseGenerationActivity();
      keepAlive.close();
    }
  }

  /// 采用当前草稿：落盘图像、更新 settings、回写地点位置。位置只增改，不删。
  Future<void> adopt() async {
    var draft = state.draft;
    if (draft == null || state.isBusy) {
      return;
    }
    final keepAlive = ref.keepAlive();
    _previewRevision++;
    _cancelled = false;
    _holdGenerationActivity();
    state = state.copyWith(phase: MapStudioPhase.generating, clearError: true);
    try {
      final queries = await _localQueries();
      if (draft.imageCallsSpent == 0) {
        final saved = await ref
            .read(imageLibraryServiceProvider)
            .mapRecognition(draft.assetId!);
        draft = draft.copyWith(recognition: draft.recognition ?? saved);
        draft = await _orchestrator(
          input: await queries.getGenerationInput(target),
        ).locateExisting(draft: draft, includeLocations: true);
      }
      if (draft.assetId == null) {
        final request = _lastRequest;
        final sourceMapName = _lastSourceMapName;
        if (request == null || sourceMapName == null) {
          throw StateError('Map asset context is unavailable');
        }
        draft = await _persistDraftAsset(
          draft: draft,
          request: request,
          sourceMapName: sourceMapName,
        );
      }
      final recognition = draft.recognition;
      if (recognition != null) {
        await ref
            .read(imageLibraryServiceProvider)
            .saveMapRecognition(draft.assetId!, recognition);
      }
      final commands = await ref.read(mapCommandsProvider(target.work).future);
      await commands.adoptMap(target, draft: draft, model: _generationModelId);
      state = const MapStudioState(phase: MapStudioPhase.viewing);
    } catch (error, stackTrace) {
      _log.error(
        '[DB] map adopt failed: table=NovelMaps/MapLocations mapId=${target.mapId}',
        error: error,
        stackTrace: stackTrace,
      );
      state = state.copyWith(
        phase: MapStudioPhase.review,
        draft: draft,
        errorMessage: tr(LocaleKeys.commonSaveFailed),
      );
    } finally {
      _releaseGenerationActivity();
      keepAlive.close();
    }
  }

  Future<MapGenerationDraft> _persistDraftAsset({
    required MapGenerationDraft draft,
    required MapGenerationRequest request,
    required String sourceMapName,
  }) async {
    final model = _generationModelId;
    final customParameters = request.customImageParameters;
    final asset = await ref
        .read(imageLibraryServiceProvider)
        .importMapImage(
          draft.imageBytes,
          novelId: target.work.workId,
          prompt: draft.prompt,
          model: model,
          mimeSubtype: draft.imageMimeSubtype,
          metadata: MapAssetMetadata(
            sourceMapName: sourceMapName,
            styleId: request.styleId,
            styleWord: draft.styleWord,
            resolutionId: customParameters == null
                ? request.resolutionId
                : null,
            qualityId: customParameters == null ? request.quality : null,
            customQuality: customParameters?.quality,
            customSize: customParameters?.size,
            includeLocations: request.includeLocations,
            referenceCurrentImage: request.referenceCurrentImage,
          ).toJson(),
        );
    return draft.copyWith(assetId: asset.id);
  }

  /// 预览历史地图并核对已保存的识别结果；需要重新识别时留到采用执行。
  Future<void> previewAsset(
    String assetId, {
    required String sourceMapName,
  }) async {
    if (state.isBusy) {
      return;
    }
    final keepAlive = ref.keepAlive();
    final revision = ++_previewRevision;
    try {
      final queries = await _localQueries();
      // 列表中的缩略图可能已过期，点击预览后重新确认资源归属和内容。
      final (:asset, :bytes) = await queries.getHistoryImage(
        target.work,
        assetId: assetId,
      );
      if (!ref.mounted || revision != _previewRevision) {
        return;
      }
      final metadata = MapAssetMetadata.fromJson(asset.metadataJson);
      final request = MapGenerationRequest(
        styleId: metadata.styleId,
        customStyleWord: metadata.styleId == mapCustomStyleId
            ? metadata.styleWord
            : null,
        resolutionId: mapDefaultResolutionId,
        customPrompt: asset.prompt,
        includeLocations: true,
      );
      var draft = MapGenerationDraft(
        recognition: await ref
            .read(imageLibraryServiceProvider)
            .mapRecognition(asset.id),
        places: const [],
        prompt: asset.prompt ?? '',
        styleWord: metadata.styleWord,
        imageBytes: bytes,
        imageMimeSubtype: asset.mimeType!.replaceFirst('image/', ''),
        imageWidth: asset.width ?? 3072,
        imageHeight: asset.height ?? 1728,
        readResult: const MapPlaceReadResult(matches: [], unresolved: []),
        imageCallsSpent: 0,
        assetId: asset.id,
      );
      draft = await _orchestrator(
        input: await queries.getGenerationInput(target),
      ).prepareExisting(draft: draft, includeLocations: true);
      if (!ref.mounted || revision != _previewRevision) {
        return;
      }
      _generationModelId = asset.model;
      _lastSourceMapName = sourceMapName;
      _lastRequest = request;
      state = state.copyWith(
        phase: MapStudioPhase.review,
        draft: draft,
        imageCallsSpent: 0,
        totalImageCalls: 0,
        requiresPlaceRecognition: draft.recognition == null,
        clearError: true,
      );
    } catch (error, stackTrace) {
      _log.error(
        'map asset preview failed: assetId=$assetId',
        error: error,
        stackTrace: stackTrace,
      );
      if (ref.mounted && revision == _previewRevision) {
        state = state.copyWith(
          errorMessage: tr(LocaleKeys.mapEditorStudioHistoryReadFailed),
        );
      }
    } finally {
      keepAlive.close();
    }
  }

  Future<Uint8List?> _imageBytes(MapQueries queries, NovelMap map) async {
    final settings = MapStudioSettings.fromMap(map.settings);
    if (!settings.hasImage) {
      return null;
    }
    final bytes = await queries.getMapImage((
      work: target.work,
      mapId: map.id,
    ), version: settings.version);
    if (bytes == null) {
      throw MapGenerationException(
        tr(LocaleKeys.mapEditorStudioHistoryReadFailed),
      );
    }
    return bytes;
  }

  /// 生成前重新核对父链，避免地点移动后沿用另一棵树上的底图。
  Future<({Uint8List bytes, String name})?> _parentReference(
    MapQueries queries,
    String? parentMapId,
    String ownerId,
    List<Location> locations,
  ) async {
    if (parentMapId == null) {
      return null;
    }
    final parent = await queries.getMapById((
      work: target.work,
      mapId: parentMapId,
    ));
    final ancestors = mapLocationAncestors(ownerId, {
      for (final location in locations) location.id: location,
    });
    final owner = ancestors
        .where((location) => location.id == parent?.locationId)
        .firstOrNull;
    if (parent == null || owner == null) {
      throw MapGenerationException(
        tr(LocaleKeys.mapEditorStudioHistoryReadFailed),
      );
    }
    final bytes = await _imageBytes(queries, parent);
    if (bytes == null) {
      throw MapGenerationException(
        tr(LocaleKeys.mapEditorStudioHistoryReadFailed),
      );
    }
    return (bytes: bytes, name: owner.name);
  }

  /// 清除一次性错误提示。
  void clearError() {
    state = state.copyWith(clearError: true);
  }

  String? _generationOptionId;
  String? _generationModelId;
  MapGenerationRequest? _lastRequest;
  String? _lastSourceMapName;

  /// 用上一次的参数重画一张。
  Future<void> regenerate() async {
    final request = _lastRequest;
    final sourceMapName = _lastSourceMapName;
    if (request == null || sourceMapName == null) {
      return;
    }
    await generate(request, sourceMapName: sourceMapName);
  }
}
