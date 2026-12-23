// 职责: 按作品和地图版本提供底图、历史图片和制图所需的 AI 服务。
// 关联文件:
//   lib/shared/providers/maps_providers.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/providers/ai_providers.dart
//   lib/shared/services/ai/image.dart
//   lib/shared/services/map_place_name_reader.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
//   .agents/rules/ai-calling.md
//   .agents/rules/file-access.md
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart'
    show Provider, FutureProvider;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../database/app_database.dart' show AssetRow;
import '../models/ai_provider.dart';
import '../models/asset_purpose.dart';
import '../models/image/choices.dart';
import '../models/work_ref.dart';
import '../services/remote_access/work_images.dart';
import 'remote_access_providers.dart';
import '../services/ai/image.dart';
import '../services/ai/tools.dart'
    show AiImageGenerationCallback, AiMultiImageEditCallback;
import '../services/map_place_name_reader.dart' show MapPlaceNameReader;
import 'ai_providers.dart' show studioImageModelSelectionProvider;
import 'maps_providers.dart';
import 'novel_providers.dart';
import 'plugin_providers.dart';
import 'settings_providers.dart';
import 'video_tasks.dart';

export 'map_studio_controller.dart' show mapStudioControllerProvider;

part 'map_studio_providers.g.dart';

/// 当前地图版本切换后，旧的迟到结果只属于旧订阅。
final mapImageBytesProvider = FutureProvider.autoDispose
    .family<Uint8List?, ({MapRef target, int version})>((ref, key) async {
      final source = key.target.work.source;
      if (source != localSource) {
        return readRemoteMap(
          ref.watch(remoteClientProvider(source)),
          key.target,
          key.version,
        );
      }
      final queries = await ref.watch(
        mapQueriesProvider(key.target.work).future,
      );
      return queries.getMapImage(key.target, version: key.version);
    });

final mapHistoryProvider = Provider.autoDispose
    .family<AsyncValue<List<AssetRow>>, WorkRef>((ref, work) {
      if (work.source != localSource) {
        return AsyncError(
          StateError('workspace.source_unavailable'),
          StackTrace.current,
        );
      }
      return ref.watch(
        imageAssetsProvider(work.workId, purpose: AssetPurpose.map.value),
      );
    });

/// 列表缩略图与预览使用同一套作品归属校验。
final mapHistoryImageProvider = FutureProvider.autoDispose
    .family<Uint8List, ({WorkRef work, String assetId})>((ref, key) async {
      final queries = await ref.watch(mapQueriesProvider(key.work).future);
      final image = await queries.getHistoryImage(
        key.work,
        assetId: key.assetId,
      );
      return image.bytes;
    });

final mapDraftImageModelSelectionProvider = Provider.autoDispose
    .family<MapStudioImageModelSelection?, String?>((ref, modelId) {
      if (modelId == null) {
        return ref.watch(mapStudioImageModelSelectionProvider);
      }
      final selection = ref.watch(studioImageModelSelectionProvider(modelId));
      return selection == null
          ? null
          : MapStudioImageModelSelection(
              config: selection.config,
              model: selection.model,
            );
    });

final mapImageChoicesProvider = Provider.autoDispose
    .family<ImageModelChoices?, String?>((ref, modelId) {
      final selection = ref.watch(mapDraftImageModelSelectionProvider(modelId));
      return selection == null
          ? null
          : ImageModelChoices(selection.config, selection.model);
    });

class MapStudioImageModelSelection {
  const MapStudioImageModelSelection({
    required this.config,
    required this.model,
  });

  final AiProvider config;
  final String model;
}

@riverpod
MapStudioImageModelSelection? mapStudioImageModelSelection(Ref ref) {
  final option = ref.watch(
    resolvedAiModelOptionForKindProvider(kind: AiModelKind.image),
  );
  if (option == null) {
    return null;
  }
  final config = ref
      .watch(aiSettingsProvider)
      .findConfigById(option.providerId);
  if (config == null) {
    return null;
  }
  return MapStudioImageModelSelection(config: config, model: option.model);
}

/// 地图出图 / 改图绑定当前草稿选定的供应商和图片模型。
@riverpod
AiMultiImageEditCallback? mapImageEditCallback(Ref ref, {String? modelId}) {
  final selection = ref.watch(mapDraftImageModelSelectionProvider(modelId));
  if (selection == null) return null;
  final host = ref.watch(pluginHostServiceProvider);
  final references = ref.watch(referenceStorageServiceProvider);
  return (
    String prompt, {
    required List<String> imageData,
    String? model,
    ImageInvocationOptions? options,
    String? size,
    String? quality,
    String? complexity,
  }) async {
    final service = await resolveDirectImageService(
      selection.config,
      model ?? selection.model,
      host: host,
      references: references,
    );
    return service.editImages(
      prompt,
      imageData: imageData,
      model: model ?? selection.model,
      options: options,
      size: size,
      quality: quality,
      complexity: complexity,
    );
  };
}

/// 文生图 callback：地图首次生成（无参考图）时使用。
@riverpod
AiImageGenerationCallback? mapImageGenerateCallback(
  Ref ref, {
  String? modelId,
}) {
  final selection = ref.watch(mapDraftImageModelSelectionProvider(modelId));
  if (selection == null) return null;
  final host = ref.watch(pluginHostServiceProvider);
  final references = ref.watch(referenceStorageServiceProvider);
  return (
    String prompt, {
    String? model,
    ImageInvocationOptions? options,
    String? size,
    String? quality,
    String? complexity,
  }) async {
    final service = await resolveDirectImageService(
      selection.config,
      model ?? selection.model,
      host: host,
      references: references,
    );
    return service.generateImage(
      prompt,
      model: model ?? selection.model,
      options: options,
      size: size,
      quality: quality,
      complexity: complexity,
    );
  };
}

@riverpod
MapPlaceNameReader? mapPlaceNameReader(Ref ref) {
  final option = ref.watch(
    resolvedAiModelOptionForKindProvider(kind: AiModelKind.chat),
  );
  if (option == null) {
    return null;
  }
  final config = ref
      .watch(aiSettingsProvider)
      .findConfigById(option.providerId);
  if (config == null) {
    return null;
  }
  return MapPlaceNameReader(config: config, model: option.model);
}
