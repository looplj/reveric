// 职责: 按作品和素材版本探测、处理视频，把派生节点挂回发起画布。
// 关联文件:
//   lib/shared/services/production/media_service.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/production/asset_resources.dart
//   lib/shared/widgets/production/node_bar.dart
//   lib/shared/services/ai/media/nodes.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/file-access.md

import 'package:path/path.dart' as p;

import '../../database/app_database.dart' show AssetRow;
import '../../database/novel_content_database.dart';
import '../../logger/app_logger.dart';
import '../../models/asset_purpose.dart';
import '../../models/production/media.dart';
import '../../models/work_ref.dart';
import '../storyboard/service.dart';
import 'asset_queries.dart';
import 'asset_resources.dart';
import 'canvas_service.dart';
import 'ffmpeg_runner.dart';
import '../tracking/effect.dart';
import '../tracking/orchestrator.dart';

final _log = AppLogger.forModule('VideoTool');

typedef VideoToolSource = ({
  CanvasRef canvas,
  String nodeId,
  String? clipId,
  AssetResourceRef resource,
});

sealed class VideoOperation {
  const VideoOperation();
}

final class SubjectVideo extends VideoOperation {
  const SubjectVideo({required this.keys, required this.effect, this.progress})
    : trackId = null;
  const SubjectVideo.fromTrack({required String id, required this.effect})
    : trackId = id,
      keys = const [],
      progress = null;
  final String? trackId;
  final List<Map<String, dynamic>> keys;
  final String effect;
  final void Function(double)? progress;
}

final class CaptureVideoFrame extends VideoOperation {
  const CaptureVideoFrame({this.at, this.last = false});
  final Duration? at;
  final bool last;
}

final class TrimVideo extends VideoOperation {
  const TrimVideo(this.start, this.end);
  final Duration start, end;
}

final class MuteVideo extends VideoOperation {
  const MuteVideo();
}

final class SeparateVideoAudio extends VideoOperation {
  const SeparateVideoAudio();
}

abstract interface class VideoToolQueries {
  Future<({CanvasNode node, String episodeId})> node(String id);
  Future<VideoToolSource> source(CanvasRef target, String nodeId);
  Future<AssetResourceRef> video(String assetId);
  Future<MediaInfo> probe(
    VideoToolSource source, {
    MediaCancellation? cancellation,
  });
}

abstract interface class VideoToolCommands {
  Future<CanvasNode> process(
    VideoToolSource source,
    VideoOperation operation, {
    ProductionNodePlacement? Function()? place,
    void Function(AssetRow)? onImported,
    MediaCancellation? cancellation,
  });

  Future<AssetRow> separateAudioAsset(
    AssetResourceRef resource, {
    required MediaCancellation cancellation,
  });
}

final class LocalVideoTools implements VideoToolQueries, VideoToolCommands {
  LocalVideoTools(this._canvas, this._work) {
    if (_work != localWorkRef(_canvas.novelId)) {
      throw StateError('production_canvas.work_mismatch');
    }
  }
  final ProductionCanvasService _canvas;
  final WorkRef _work;

  @override
  Future<({CanvasNode node, String episodeId})> node(String id) async {
    final (:node, :episodeId, clip: _) = await _canvas.requireNodeScope(id);
    return (node: node, episodeId: episodeId);
  }

  @override
  Future<AssetResourceRef> video(String assetId) async => libraryAssetFromRow(
    await _canvas.requireAsset(assetId, type: 'video', checkFile: false),
    _work.source,
  ).resource;

  @override
  Future<VideoToolSource> source(CanvasRef target, String nodeId) async {
    if (target.work != _work) {
      throw StateError('production_canvas.work_mismatch');
    }
    final (:node, :episodeId, :clip) = await _canvas.requireNodeScope(nodeId);
    if (node.canvasId != target.canvasId) {
      throw const StoryboardException('source_missing');
    }
    if (node.clipId != null && (clip == null || clip.episodeId != episodeId)) {
      throw const StoryboardException('invalid_reference');
    }
    final id = node.mediaAssetId ?? clip?.adoptedAssetId;
    if (id == null) {
      throw const StoryboardException('invalid_reference');
    }
    return (
      canvas: target,
      nodeId: nodeId,
      clipId: node.clipId,
      resource: await video(id),
    );
  }

  Future<void> _check(VideoToolSource expected) async {
    if (await source(expected.canvas, expected.nodeId) != expected) {
      throw const StoryboardException('request_conflict');
    }
  }

  @override
  Future<MediaInfo> probe(
    VideoToolSource source, {
    MediaCancellation? cancellation,
  }) async {
    if (source.canvas.work != _work) {
      throw StateError('production_canvas.work_mismatch');
    }
    final library = _canvas.library;
    final handle = LocalAssetResources(
      library,
    ).open(source.resource, work: _work);
    try {
      final file = await handle.file;
      return await (cancellation == null
          ? library.probePath(file.path)
          : library.media.probe(file.path, cancellation: cancellation));
    } finally {
      await handle.release();
    }
  }

  @override
  Future<CanvasNode> process(
    VideoToolSource source,
    VideoOperation operation, {
    ProductionNodePlacement? Function()? place,
    void Function(AssetRow)? onImported,
    MediaCancellation? cancellation,
  }) async {
    await _check(source);
    final asset = await VideoToolOrchestrator()._run(
      _canvas,
      source.resource,
      operation,
      cancellation ?? MediaCancellation(),
    );
    onImported?.call(asset);
    // 入库后即使迟到取消也完成挂接。处理中允许换素材，不能改挂到另一张画布。
    return _canvas.addDerivedOutput(
      source.nodeId,
      asset.id,
      expectedCanvasId: source.canvas.canvasId,
      placement: place?.call(),
    );
  }

  @override
  Future<AssetRow> separateAudioAsset(
    AssetResourceRef resource, {
    required MediaCancellation cancellation,
  }) async {
    if (resource.asset.source != _work.source ||
        await video(resource.asset.assetId) != resource) {
      throw const StoryboardException('invalid_asset');
    }
    return VideoToolOrchestrator()._run(
      _canvas,
      resource,
      const SeparateVideoAudio(),
      cancellation,
    );
  }
}

extension VideoToolAccess on ProductionCanvasService {
  VideoToolQueries get videoToolQueries =>
      LocalVideoTools(this, localWorkRef(novelId));
  VideoToolCommands get videoToolCommands =>
      LocalVideoTools(this, localWorkRef(novelId));
}

class VideoToolOrchestrator {
  Future<AssetRow> _run(
    ProductionCanvasService canvas,
    AssetResourceRef resource,
    VideoOperation operation,
    MediaCancellation token,
  ) async {
    final library = canvas.library;
    final work = localWorkRef(canvas.novelId);
    if (token.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    final handle = LocalAssetResources(library).open(resource, work: work);
    try {
      final path = (await handle.file).path;
      final media = library.media;
      _log.info(
        'started operation=${operation.runtimeType} asset=${resource.asset.assetId}',
      );
      final (result, suffix) = switch (operation) {
        CaptureVideoFrame(:final at, :final last) => (
          await media.extractFrame(
            path,
            at: at ?? Duration.zero,
            last: at == null && last,
            cancellation: token,
          ),
          at != null
              ? '${at.inMilliseconds}ms.png'
              : '${last ? 'last' : 'first'}.png',
        ),
        SubjectVideo(
          :final keys,
          :final effect,
          :final progress,
          :final trackId,
        ) =>
          (
            await renderSubject(
              path,
              trackId != null
                  ? await TrackingOrchestrator().inspect(
                      input: path,
                      id: trackId,
                      token: token,
                    )
                  : await TrackingOrchestrator().run(
                      input: path,
                      ffmpeg: FfmpegRunner(),
                      token: token,
                      keys: keys,
                      progress: progress,
                    ),
              effect,
              token,
              FfmpegRunner(),
            ),
            'subject_$effect.mp4',
          ),
        SeparateVideoAudio() => (
          await media.extractAudio(path, cancellation: token),
          'audio.m4a',
        ),
        MuteVideo() => (
          await media.mute(path, cancellation: token),
          'muted.mp4',
        ),
        TrimVideo(:final start, :final end) => (
          await media.trim(path, start, end, cancellation: token),
          '${start.inMilliseconds}-${end.inMilliseconds}ms.mp4',
        ),
      };
      try {
        final row = await canvas.requireAsset(
          resource.asset.assetId,
          type: 'video',
          checkFile: false,
        );
        if (libraryAssetFromRow(row, work.source).resource != resource) {
          throw const StoryboardException('request_conflict');
        }
        final asset = await library.importFile(
          result.file,
          name: '${p.basenameWithoutExtension(row.name)}_$suffix',
          novelId: work.workId,
          purpose: AssetPurpose.production_video_tool,
          cancellation: token,
        );
        _log.info(
          'completed operation=${operation.runtimeType} output=${asset.id}',
        );
        return asset;
      } finally {
        await result.dispose();
      }
    } finally {
      await handle.release();
    }
  }
}
