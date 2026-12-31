// 职责: 通过作品受控素材启动可取消的主体追踪，按源帧区间查询和纠正结果。
// 关联文件:
//   lib/shared/services/ai/tools_media.dart
//   lib/shared/services/tracking/orchestrator.dart
//   lib/shared/services/ai/tool_operations.dart
import 'dart:async';
import 'dart:io';
import '../../../models/tool_permission.dart';
import '../../production/ffmpeg_runner.dart';
import '../../tracking/orchestrator.dart';
import '../../tracking/selection.dart';
import '../../depth/model.dart';
import '../tool_operations.dart';

Future<Map<String, dynamic>> runTrackingAction(
  String action,
  Map<String, dynamic> options,
  File input,
  ToolOperationContext operation, {
  TrackingPages? pages,
}) async {
  final token = MediaCancellation();
  final unlink = operation.cancellation.onCancel(
    () => unawaited(token.cancel()),
  );
  final tracker = TrackingOrchestrator();
  try {
    operation.checkCancelled();
    final offset = options['offset'] as int? ?? 0;
    final limit = options['limit'] as int? ?? 16;
    final TrackingResult result;
    if (action == 'inspect_track') {
      final id = options['track_id'] as String;
      result = pages == null
          ? await tracker.inspect(input: input.path, id: id, token: token)
          : await pages.read(
              tracker,
              input: input.path,
              id: id,
              offset: offset,
              limit: limit,
              token: token,
            );
    } else {
      final previous = action == 'track'
          ? null
          : await tracker.inspect(
              input: input.path,
              id: options['track_id'] as String,
              token: token,
            );
      final raw = options['keys'] as List;
      final updates = trackingKeys(
        raw.cast<Map<String, dynamic>>(),
        previous?.timestampsUs.length ?? 0x7fffffff,
      );
      final points = {
        for (final key in [...?previous?.keys, ...updates]) key['frame']: key,
      };
      result = await tracker.run(
        input: input.path,
        ffmpeg: FfmpegRunner(),
        token: token,
        keys: points.values.toList(),
        progress: (v) =>
            operation.report(progress: {'stage': 'tracking', 'progress': v}),
      );
    }
    final end = (offset + limit).clamp(0, result.boxes.length);
    return {
      'ok': true,
      'asset_id': options['asset_id'],
      'track_id': result.id,
      'cached': result.cached,
      'frame_count': result.boxes.length,
      'frames': [
        for (var i = offset; i < end; i++)
          {
            'frame': i,
            'time_us': result.timestampsUs[i],
            'box': result.boxes[i],
          },
      ],
      if (end < result.boxes.length) 'next_offset': end,
    };
  } on DepthException catch (e) {
    throw ToolOperationException(
      'failed_precondition',
      'Tracking failed: ${e.reason.name}',
    );
  } on FormatException catch (e) {
    throw ToolOperationException('invalid_argument', e.message);
  } on FileSystemException {
    throw const ToolOperationException(
      'file_unavailable',
      'Source or cached subject track unavailable.',
    );
  } finally {
    unlink();
  }
}
