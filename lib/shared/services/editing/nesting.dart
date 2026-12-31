// 职责: 按作品解析子时间线依赖，冻结可独立播放的音画快照并保留父片段剪口。
// 关联文件:
//   lib/shared/services/editing/service.dart
//   lib/shared/services/editing/render_service.dart
//   lib/shared/models/editing/document.dart
import 'dart:convert';
import '../../models/asset_purpose.dart';
import 'package:crypto/crypto.dart';
import '../../models/editing/document.dart';
import '../../models/production/media.dart';
import '../production/ffmpeg_runner.dart';
import 'commands.dart';
import 'compose_sources.dart';
import 'render_service.dart';
import 'service.dart';

/// 仅跟随引用必须解析到现有工程。固定快照允许源工程已移除。
Future<void> checkTimelineLinks(
  String root,
  EditingDocument document,
  Future<EditingDocument?> Function(String id) read,
) async {
  final active = <String>{}, checked = <String>{};
  Future<void> walk(String id, EditingDocument doc) async {
    if (!active.add(id) || active.length > 32) {
      throw const FormatException(
        'Cyclic or excessively deep timeline reference.',
      );
    }
    for (final clip in doc.clips) {
      final link = clip.origin;
      if (link == null ||
          link.type != 'timeline' ||
          checked.contains(link.id)) {
        continue;
      }
      if (active.contains(link.id)) {
        throw const FormatException('Cyclic timeline reference.');
      }
      if (!link.follow) {
        continue;
      }
      final child = await read(link.id);
      if (child == null) {
        throw EditingSourceProblem([clip.id]);
      }
      await walk(link.id, child);
    }
    active.remove(id);
    checked.add(id);
  }

  await walk(root, document);
}

typedef _Snapshot = ({
  EditingOrigin origin,
  EditingSource source,
  String title,
});

class NestedTimelineOrchestrator {
  NestedTimelineOrchestrator(
    this.projects,
    this.token, {
    this.progress,
    this.resolution = '1080p',
  });
  final String resolution;
  final EditingService projects;
  final MediaCancellation token;
  final EditingProgress? progress;
  final _path = <String>{};
  final _resolved = <String, _Snapshot>{};

  void _check() {
    if (token.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
  }

  Future<EditingDocument> insert(
    EditingDocument parent, {
    required String parentId,
    required String childId,
    required bool follow,
    int? index,
  }) async {
    if (parent.mainTrack.locked ||
        index != null && (index < 0 || index > parent.mainClips.length)) {
      throw const FormatException('Invalid or locked main track.');
    }
    _path.add(parentId);
    if (childId == parentId) {
      throw const FormatException('Cannot insert this timeline into itself.');
    }
    final shot = await _snapshot(childId, follow);
    final clip = EditingCommands.clipFor(
      shot.source,
      parent.mainTrack,
      fps: parent.fps,
      origin: shot.origin,
      name: shot.title,
    );
    return EditingCommands.insertMain(
      parent,
      clip.copyWith(
        durationFrames: clip.media!.framesToSourceEndAt(parent.fps),
      ),
      index ?? parent.mainClips.length,
    );
  }

  /// 仅供一次播放或导出使用；解析过的片段不再访问子工程。
  Future<EditingDocument> freeze(EditingDocument doc) async {
    if (!doc.clips.any((c) => c.origin?.follow == true)) {
      return doc;
    }
    final clips = <EditingClip>[];
    for (final clip in doc.clips) {
      final origin = clip.origin;
      if (origin == null || origin.type != 'timeline' || !origin.follow) {
        clips.add(clip);
        continue;
      }
      final shot = await _snapshot(origin.id, false, previous: clip);
      final content = clip.media!.copyWith(source: shot.source);
      if (content.sourceUsAt(clip.durationFrames, doc.fps) >
          shot.source.durationUs + 1) {
        throw EditingSourceProblem([clip.id]);
      }
      clips.add(clip.copyWith(content: content, origin: shot.origin));
    }
    return doc.copyWith(clips: clips)..validate();
  }

  Future<_Snapshot> _snapshot(
    String id,
    bool follow, {
    EditingClip? previous,
  }) async {
    _check();
    if (!_path.add(id) || _path.length > 32) {
      throw const FormatException(
        'Cyclic or excessively deep timeline reference.',
      );
    }
    try {
      if (_resolved[id] case final cached?) {
        return cached;
      }
      final row = await projects.read(id);
      if (row.document.totalFrames == 0) {
        throw const FormatException('Child timeline is empty.');
      }
      final doc = await freeze(
        await row.document.pinned(() => projects.composeLibrary),
      );
      // 只保留影响渲染的状态。下级快照已解析为素材，来源版本只用于追溯。
      final content = doc.toJson()..remove('markers');
      for (final track in content['tracks'] as List) {
        track.remove('name');
        track.remove('locked');
      }
      for (final clip in content['clips'] as List) {
        clip.remove('name');
        clip.remove('origin');
      }
      final digest = sha256
          .convert(utf8.encode(jsonEncode([resolution, content])))
          .toString();
      final origin = EditingOrigin(
        type: 'timeline',
        id: id,
        revision: row.revision,
        follow: follow,
        digest: digest,
      );
      final source = previous != null && previous.origin!.digest == digest
          ? previous.media!.source
          : await _render(doc, digest);
      return _resolved[id] = (source: source, origin: origin, title: row.title);
    } finally {
      _path.remove(id);
    }
  }

  Future<EditingSource> _render(EditingDocument doc, String digest) async {
    final cached = projects.timelineSnapshots[digest];
    if (cached != null) {
      return cached;
    }
    final renderer = EditingRenderService(projects, FfmpegRunner());
    try {
      final result = await renderer.render(
        doc,
        cancellation: token,
        resolution: resolution,
        progress: progress ?? (_, _) {},
      );
      try {
        _check();
        final asset = await projects.library.importFile(
          result.file,
          name: 'timeline-$digest.mp4',
          novelId: projects.work.workId,
          purpose: AssetPurpose.editing_upload,
          cancellation: token,
        );
        final source = await projects.source(asset.id);
        if (projects.timelineSnapshots.length >= 32) {
          projects.timelineSnapshots.remove(
            projects.timelineSnapshots.keys.first,
          );
        }
        projects.timelineSnapshots[digest] = source;
        return source;
      } finally {
        await result.dispose();
      }
    } finally {
      await renderer.dispose();
    }
  }
}
