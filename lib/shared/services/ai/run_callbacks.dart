// 职责: 为聊天和本地 MCP 的 Run 命令按需组装制片服务，并在执行生图和地图操作期间持有依赖。
// 关联文件:
//   lib/shared/services/ai/chat_turn_runner.dart
//   lib/shared/services/mcp_server/run_bindings.dart
//   lib/shared/providers/ai_providers.dart
//   lib/shared/providers/map_agent_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
// 遵循的 Rules:
//   .agents/rules/state-management.md
import 'package:reveric/shared/models/work_ref.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../localization/locale_keys.dart';
import '../../models/map_agent.dart';
import '../../models/map_studio_nav.dart' show mapTopLevelWorldOf;
import '../../providers/ai_providers.dart';
import '../../providers/async_read.dart';
import '../../providers/editing.dart';
import '../../providers/map_agent_providers.dart';
import '../../providers/maps_providers.dart';
import '../../providers/production_audio.dart';
import '../../providers/production_images.dart';
import '../../providers/transcription.dart';
import '../../providers/video_tasks.dart';
import '../map_queries.dart';
import '../production/canvas_service.dart';
import 'image.dart';
import 'media/production.dart';
import 'tool_error_normalize.dart';
import 'tools.dart';

extension RunCallbacks on ProviderContainer {
  ProductionToolHost productionToolHost(ProductionCanvasService canvas) =>
      ProductionToolHost(
        canvas: canvas,
        images: read(imageTaskServiceProvider),
        audio: read(audioTaskServiceProvider),
        transcription: read(transcriptionServiceProvider),
        video: () => read(videoTaskServiceProvider.future),
        results: read(productionResultServiceProvider),
        editingSessions: read(editingSessionsProvider),
        assets: read(providerAssetServiceProvider),
      );

  AiImageGenerationCallback runImageGeneration(String workId) =>
      (
        String prompt, {
        String? model,
        ImageInvocationOptions? options,
        String? size,
        String? quality,
        String? complexity,
      }) => withProvider(imageGenerationCallbackProvider(workId), (
        callback,
      ) async {
        if (callback == null) {
          throw AiImageGenerationException(
            tr(LocaleKeys.aiNoImageModelConfigured),
          );
        }
        return callback(
          prompt,
          model: model,
          options: options,
          size: size,
          quality: quality,
          complexity: complexity,
        );
      });

  AiImageEditCallback runImageEdit(String workId) =>
      (
        String prompt, {
        required String imageData,
        String? model,
        ImageInvocationOptions? options,
      }) => withProvider(imageEditCallbackProvider(workId), (callback) async {
        if (callback == null) {
          throw AiImageGenerationException(
            tr(LocaleKeys.aiNoImageModelConfigured),
          );
        }
        return callback(
          prompt,
          imageData: imageData,
          model: model,
          options: options,
        );
      });

  Future<Map<String, dynamic>> submitRunMapDraft(
    WorkRef? work,
    MapDesignDraft draft, {
    MapQueries? queries,
    bool navigate = true,
  }) async {
    if (work == null || work.workId.trim().isEmpty) {
      return <String, dynamic>{
        'ok': false,
        'content': '[error] Map cartographer is unavailable in this session.',
        'error': 'map cartographer unavailable',
        'error_code': ToolErrorCode.unavailable.name,
      };
    }
    // 目标可以是顶层 world，也可以是它的子地点（子地图）；草案按目标地点 id 投递，
    // 两端制图师都按当前地图的所属地点取草案。
    final locations = queries != null
        ? await queries.getLocations(work)
        : await withProvider(
            mapQueriesProvider(work).future,
            (source) async => (await source).getLocations(work),
          );
    final locationById = {
      for (final location in locations) location.id: location,
    };
    final target = locationById[draft.worldId];
    if (target == null) {
      return <String, dynamic>{
        'ok': false,
        'content': '[error] Location not found: ${draft.worldId}',
        'error': 'location not found',
        'error_code': ToolErrorCode.invalid_argument.name,
      };
    }
    final root = mapTopLevelWorldOf(target.id, locationById);
    if (root == null) {
      return <String, dynamic>{
        'ok': false,
        'content':
            '[error] Map drafts require a top-level world or one of its '
            'descendant locations.',
        'error': 'invalid map target',
        'error_code': ToolErrorCode.invalid_argument.name,
      };
    }
    read(
      mapDesignDraftsProvider.notifier,
    ).submit(work: work, draft: draft, navigate: navigate);
    return <String, dynamic>{
      'ok': true,
      'content': 'Map design draft is ready for review in Cartographer.',
      'location_id': target.id,
      'location_name': target.name,
      'world_id': root.id,
      'world_name': root.name,
    };
  }
}
