// 职责: 将素材和画布转录命令接入会话审批、后台执行与结果跟踪。
// 关联文件:
//   lib/shared/services/ai/media/production.dart
//   lib/shared/services/production/transcription_service.dart
//   lib/shared/services/ai/tool_operations.dart

import 'dart:async';

import '../../../agent/agent_tool_dispatcher.dart';
import '../../../models/production/media.dart';
import '../../../models/tool_permission.dart';
import '../../../models/transcription/result.dart';
import '../../production/canvas_service.dart';
import '../../production/ffmpeg_runner.dart';
import '../../production/transcription_service.dart';
import '../../production/video_tool_orchestrator.dart';
import '../../storyboard/service.dart';
import '../tool_operations.dart';
import 'nodes.dart';

Future<Map<String, dynamic>> runTranscriptionCommand({
  required TranscriptionAccess access,
  required ToolExecutionContext context,
  required ToolOperationManager operations,
  required String callId,
  required String id,
  required bool nodeScope,
  required String providerId,
  required String modelId,
}) async {
  try {
    final preview = await access.queries.preview(
      id,
      nodeScope: nodeScope,
      providerId: providerId,
      modelId: modelId,
    );
    final source = preview.source;
    final episodeId = source.episodeId;
    final path = nodeScope ? productionNodePath(episodeId, id) : '/assets/$id';
    return await operations.start(
      context: context,
      callId: callId,
      workId: source.work.workId,
      kind: nodeScope ? 'production.transcribe' : 'assets.transcribe',
      targetPath: path,
      toolName: 'Run',
      background: true,
      input: {
        nodeScope ? 'node_id' : 'id': id,
        'provider_id': providerId,
        'model_id': modelId,
      },
      permission: ToolActionRequest(
        action: 'media.transcribe',
        context: ToolPermissionContext(
          workId: source.work.workId,
          sessionId: context.sourceSessionId ?? context.sessionId,
          episodeId: episodeId,
        ),
        targetPath: path,
        targetLabel: source.name,
        summary: {
          'asset_id': source.resource.asset.assetId,
          'provider': preview.providerName,
          'model': preview.modelId,
        },
      ),
      verifyTarget: () async {
        try {
          await access.queries.verify(preview);
        } on TranscriptionException catch (error) {
          throw ToolOperationException(error.code, error.detail ?? error.code);
        } on StoryboardException catch (error) {
          throw ToolOperationException('failed_precondition', error.reason);
        }
      },
      execute: (operation) async {
        try {
          final result = await access.commands.submit(
            preview,
            cancellation: operation.cancellation,
            onTask: (id) => operation.report(taskId: id),
          );
          final nodeId = result.nodeId;
          return {
            'ok': true,
            'source_asset_id': source.resource.asset.assetId,
            'task_id': result.taskId,
            'segment_count': result.segmentCount,
            'transcript_path': result.path,
            if (nodeId != null) ...{
              'node_id': nodeId,
              'node_path': productionNodePath(episodeId, nodeId),
            },
          };
        } on TranscriptionException catch (error) {
          return {
            'ok': false,
            'error_code': error.code,
            'error': error.detail ?? error.code,
            if (error.code == 'cancelled') 'cancelled': true,
          };
        }
      },
    );
  } on TranscriptionException catch (error) {
    throw ToolOperationException(error.code, error.detail ?? error.code);
  } on StoryboardException catch (error) {
    throw ToolOperationException('failed_precondition', error.reason);
  }
}

Future<Map<String, dynamic>> runSeparateAudioAssetCommand({
  required ProductionCanvasService canvas,
  required ToolExecutionContext context,
  required ToolOperationManager operations,
  required String callId,
  required String id,
}) async {
  final source = await canvas.videoToolQueries.video(id);
  return operations.start(
    context: context,
    callId: callId,
    workId: canvas.novelId,
    kind: 'assets.separate-audio',
    targetPath: '/assets/$id',
    toolName: 'Run',
    background: true,
    input: {'id': id},
    verifyTarget: () async {
      if (await canvas.videoToolQueries.video(id) != source) {
        throw const ToolOperationException(
          'conflict',
          'The source video changed.',
        );
      }
    },
    execute: (operation) async {
      final token = MediaCancellation();
      final unlink = operation.cancellation.onCancel(
        () => unawaited(token.cancel()),
      );
      try {
        final asset = await canvas.videoToolCommands.separateAudioAsset(
          source,
          cancellation: token,
        );
        return {'ok': true, 'source_asset_id': id, ...assetSummary(asset)};
      } on MediaException catch (error) {
        return {
          'ok': false,
          'error_code': error.reason.name,
          'error': error.message ?? error.reason.name,
          if (error.reason == MediaFailure.cancelled) 'cancelled': true,
        };
      } finally {
        unlink();
      }
    },
  );
}
