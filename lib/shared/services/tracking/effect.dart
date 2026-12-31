// 职责: 把追踪蒙版应用到画布派生视频或时间线片段，保留原始素材和音轨。
// 关联文件:
//   lib/shared/services/tracking/orchestrator.dart
//   lib/shared/services/production/video_tool_orchestrator.dart
//   lib/shared/services/editing/timeline_evaluator.dart
//   lib/shared/models/editing/subject.dart
import 'dart:io';
import 'dart:convert';
import 'package:path/path.dart' as p;
import '../../database/app_database.dart' show AssetRow;
import '../../models/editing/document.dart';
import '../../models/asset_purpose.dart';
import '../../models/production/media.dart';
import '../editing/commands.dart';
import '../editing/service.dart';
import '../production/ffmpeg_runner.dart';
import '../production/media_service.dart';
import 'orchestrator.dart';

Future<EditingDocument> applySubjectEffect(
  EditingService projects,
  EditingDocument document,
  String clipId,
  String effect,
  MediaCancellation token, {
  String? trackId,
  List<Map<String, dynamic>>? keys,
  void Function(double)? progress,
}) async {
  final clip = document.clips.where((c) => c.id == clipId).firstOrNull;
  if (clip == null ||
      clip.content is! EditingVideoContent ||
      clip.media!.source.mediaType != 'video' ||
      clip.origin?.type == 'timeline' ||
      document.track(clip.trackId).locked) {
    throw const FormatException('Select an unlocked source video clip.');
  }
  final video = clip.content as EditingVideoContent;
  if (effect == 'clear') {
    return EditingCommands.update(
      document,
      clip.copyWith(content: video.copyWith(subject: null)),
    );
  }
  if (!EditingSubject.effects.contains(effect)) {
    throw const FormatException('Unknown subject effect.');
  }
  final input = projects.library.resolvePath(
    await projects.sourcePath(video.source.assetId),
  );
  final ffmpeg = FfmpegRunner();
  final tracker = TrackingOrchestrator();
  final track = trackId == null
      ? await tracker.run(
          input: input,
          ffmpeg: ffmpeg,
          token: token,
          keys: keys!,
          progress: progress,
        )
      : await tracker.inspect(input: input, id: trackId, token: token);
  Future<AssetRow> register(File file, String kind) =>
      projects.library.importFile(
        file,
        name: '$kind-${track.id}.mp4',
        novelId: projects.work.workId,
        purpose: AssetPurpose.production_video_tool,
        cancellation: token,
      );
  final mask = video.subject?.trackId == track.id
      ? video.subject!.maskId
      : (await register(track.mask, 'mask')).id;
  String? visual;
  if (effect != 'mask' && effect != 'cutout') {
    visual = await projects.subjectVisual(
      trackId: track.id,
      maskId: mask,
      effect: effect,
      token: token,
      render: () async {
        final encoded = await renderSubject(
          input,
          track,
          effect,
          token,
          ffmpeg,
        );
        try {
          return await register(encoded.file, effect);
        } finally {
          await encoded.dispose();
        }
      },
    );
  }
  final subject = EditingSubject(track.id, effect, mask, visual);
  return EditingCommands.update(
    document,
    clip.copyWith(content: video.copyWith(subject: subject)),
  );
}

/// 避免把很长的跟随轨迹拼进命令行。指令只包含时间和数字，写入独占任务目录。
String followCommands(TrackingResult track, int w, int h) {
  final commands = StringBuffer();
  double? x, y;
  for (final (i, box) in track.boxes.indexed) {
    if (box == null) {
      continue;
    }
    final cx = (box[0] + box[2]) / 2, cy = (box[1] + box[3]) / 2;
    x = x == null ? cx : .8 * x + .2 * cx;
    y = y == null ? cy : .8 * y + .2 * cy;
    final dx = ((x - .375).clamp(0, .25) * w).floor();
    final dy = ((y - .375).clamp(0, .25) * h).floor();
    commands.writeln(
      '${(track.timestampsUs[i] / 1000000).toStringAsFixed(6)} crop x $dx, crop y $dy;',
    );
  }
  if (commands.isEmpty) {
    throw const FormatException('Subject was not detected.');
  }
  return commands.toString();
}

Future<EncodedMedia> renderSubject(
  String input,
  TrackingResult track,
  String effect,
  MediaCancellation token,
  FfmpegRunner ffmpeg,
) async {
  if (!EditingSubject.effects.contains(effect)) {
    throw const FormatException('Unknown subject effect.');
  }
  final temp = await Directory.systemTemp.createTemp('reveric_subject_');
  try {
    final meta = await ffmpeg.execute(
      [
        '-v',
        'error',
        '-select_streams',
        'v:0',
        '-show_entries',
        'stream=width,height,duration:stream_side_data=rotation:stream_tags=rotate',
        '-of',
        'json',
        input,
      ],
      probe: true,
      cancellation: token,
    );
    final stream = (jsonDecode(meta)['streams'] as List).first as Map;
    final angle =
        (stream['side_data_list'] as List?)
                ?.cast<Map>()
                .where((m) => m.containsKey('rotation'))
                .firstOrNull?['rotation']
            as num? ??
        int.tryParse('${stream['tags']?['rotate']}') ??
        0;
    if (track.timestampsUs.isEmpty) {
      throw const FormatException('Subject track has no frames.');
    }
    // 默认编码时基会把可变帧率素材量化到估计帧率。与跟踪蒙版共用微秒时基，并保留末帧时长。
    final seconds = double.tryParse('${stream['duration']}');
    final tailUs = seconds == null
        ? null
        : (seconds * 1000000).round() - track.timestampsUs.last;
    final rotated = angle.abs() % 180 == 90;
    final w = (stream[rotated ? 'height' : 'width'] as int) ~/ 2 * 2;
    final h = (stream[rotated ? 'width' : 'height'] as int) ~/ 2 * 2;
    if (w < 4 || h < 4) {
      throw const MediaException(MediaFailure.invalid_media);
    }
    final file = File(p.join(temp.path, 'subject.mp4'));
    final source =
        '[0:v:0]setpts=PTS-STARTPTS,settb=1/1000000,scale=$w:$h,setsar=1,format=yuv444p';
    // 同一单通道蒙版施加到所有 YUV 分量，避免边缘色偏。
    final mask =
        '[1:v:0]setpts=PTS-STARTPTS,settb=1/1000000,scale=$w:$h,format=gray,split=3[a][b][c];[a][b][c]mergeplanes=format=yuv444p:map0s=0:map1s=1:map2s=2[m]';
    String filter;
    if (effect == 'follow') {
      final path = p.join(temp.path, 'follow.txt');
      await File(path).writeAsString(followCommands(track, w, h));
      final escaped = path
          .replaceAll('\\', '/')
          .replaceAll(':', r'\:')
          .replaceAll("'", r"'\''");
      filter =
          "$source,sendcmd=f='$escaped',crop=trunc(iw*0.375)*2:trunc(ih*0.375)*2,scale=$w:$h[out]";
    } else if (effect == 'mask') {
      filter =
          '[1:v:0]setpts=PTS-STARTPTS,settb=1/1000000,scale=$w:$h,setsar=1[out]';
    } else {
      final pixelW = (w ~/ 40).clamp(1, w), pixelH = (h ~/ 40).clamp(1, h);
      final branches = switch (effect) {
        'cutout' => '[b0]drawbox=color=white:t=fill[bg];[a0]null[fg]',
        'blur' => '[b0]gblur=sigma=16[bg];[a0]null[fg]',
        'mosaic' =>
          '[b0]null[bg];[a0]scale=$pixelW:$pixelH:flags=neighbor,scale=$w:$h:flags=neighbor[fg]',
        'outline' => '[b0]null[bg];[a0]drawbox=color=white:t=fill[fg]',
        _ => throw const FormatException('Unknown subject effect.'),
      };
      final border = effect == 'outline'
          ? '[m]split[m1][m2];[m1]dilation,dilation,dilation[d];[d][m2]blend=all_mode=difference[edge];'
          : '';
      final alpha = effect == 'outline' ? 'edge' : 'm';
      filter =
          '$source,split[a0][b0];$branches;$mask;$border[bg][fg][$alpha]maskedmerge[out]';
    }
    await ffmpeg.execute(
      [
        '-v',
        'error',
        '-y',
        '-i',
        input,
        if (effect != 'follow') ...['-i', track.mask.path],
        '-filter_complex',
        filter,
        '-map',
        '[out]',
        '-map',
        '0:a:0?',
        '-c:a',
        'aac',
        '-c:v',
        'libx264',
        '-crf',
        '18',
        '-pix_fmt',
        'yuv420p',
        '-vsync',
        '0',
        '-enc_time_base:v',
        '1:1000000',
        '-bf',
        '0',
        '-video_track_timescale',
        '1000000',
        if (tailUs != null && tailUs > 0) ...[
          '-bsf:v',
          "setts=duration='if(eq(N,${track.timestampsUs.length - 1}),$tailUs,DURATION)'",
        ],
        '-movflags',
        '+faststart',
        file.path,
      ],
      probe: false,
      cancellation: token,
    );
    final info = await MediaService(
      ffmpeg,
    ).probe(file.path, cancellation: token);
    if (!info.hasVideo ||
        (info.frameCount != null &&
            info.frameCount != track.timestampsUs.length)) {
      throw const MediaException(MediaFailure.encoding_failed);
    }
    return EncodedMedia(file, info, temp);
  } catch (_) {
    await temp.delete(recursive: true);
    rethrow;
  }
}
