// 职责: 在一次抽帧、试听或成片任务内共享素材、脚本、解码会话和绘制缓存。
// 关联文件:
//   lib/shared/services/editing/render_service.dart
//   lib/shared/services/editing/timeline_evaluator.dart
//   lib/shared/services/editing/compose_bridge.dart
//   lib/shared/services/compose/frame_decoder.dart
//   lib/shared/services/compose/video_encoder.dart
part of 'render_service.dart';

class _RenderTask {
  _RenderTask(
    this.document,
    this.projects,
    this.runner,
    this.directory,
    this.token,
  );

  final EditingDocument document;
  final EditingService projects;
  final FfmpegRunner runner;
  final Directory directory;
  final MediaCancellation token;
  final _sources = <String, File>{};
  late final _decoder = ComposeFrameDecoder(
    runner: runner,
    sources: _sources,
    tempDir: directory,
    enableIntraProxy: true,
  );
  final _canvas = ComposeCanvasRenderer();
  late final _audioWindows = [
    for (final clip in document.clips)
      if (EditingRenderService._hasAudio(
        document.track(clip.trackId),
        clip.content,
      ))
        EditingAudioWindow(document, clip),
  ];
  late final EditingComposeBridge _bridge;
  late final _timeline = EditingTimelineEvaluator(
    document,
    _bridge,
    _sourceSize,
  );

  Future<void> open({EditingScripts? scripts}) async {
    _bridge = await EditingComposeBridge.open(
      document,
      projects,
      runner,
      directory,
      token,
      _sources,
      scripts: scripts,
    );
  }

  Future<File> _source(String id) async => _sources[id] ??= File(
    projects.library.resolvePath(await projects.sourcePath(id)),
  );

  Future<(int, int)> _sourceSize(String id) async {
    await _source(id);
    final meta = await _decoder.sourceMetadata(id, token);
    return (meta['width'] as int, meta['height'] as int);
  }

  void _check() {
    if (token.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
  }

  Future<void> dispose() async {
    _canvas.releaseTextures();
    await Future.wait([_decoder.dispose(), _bridge.dispose()]);
  }

  Future<ComposeFramePlan> _plan(int frame, String subtitles) {
    _check();
    return _timeline.evaluate(
      frame,
      (track, clip) => EditingRenderService.burns(track, clip, subtitles),
    );
  }

  Future<Uint8List> _draw(
    ComposeFramePlan plan,
    (int, int) size, {
    bool png = false,
  }) {
    _check();
    return _canvas.renderFrame(
      plan,
      width: _timeline.size.$1,
      height: _timeline.size.$2,
      decoder: _decoder,
      scale: math.min(size.$1, size.$2) / 1080,
      asPng: png,
    );
  }

  Future<Uint8List> still(int frame, (int, int) size) async {
    final plan = await _plan(frame, EditingSubtitles.burn);
    await _decoder.preparedBatches([plan], token).drain<void>();
    final bytes = await _draw(plan, size, png: true);
    _check();
    return bytes;
  }

  Future<void> encode(
    _OpenEncoder open,
    _BlockRange range,
    File output,
    bool preview,
    void Function(double) progress,
  ) async {
    final (:size, :start, :count, :subtitles) = range;
    final encoder = await open(
      output,
      size,
      document.fps,
      preview ? 23 : 18,
      token,
    );
    try {
      final limit = Platform.isAndroid || Platform.isIOS ? 12 : 24;
      for (var base = start; base < start + count; base += limit) {
        final end = math.min(base + limit, start + count);
        final plans = <ComposeFramePlan>[];
        for (var frame = base; frame < end; frame++) {
          final plan = await _plan(frame, subtitles);
          if (plans.isEmpty || !plans.last.hasSameDrawingAs(plan)) {
            plans.add(plan);
          }
        }
        var i = 0;
        await for (final group in _decoder.preparedBatches(plans, token)) {
          for (final plan in group) {
            i++;
            final next = i == plans.length ? end : plans[i].frame;
            await encoder.addFrame(await _draw(plan, size), next - plan.frame);
            progress((next - start) / count);
          }
        }
        await Future<void>.delayed(Duration.zero);
      }
      await encoder.finish();
    } finally {
      await encoder.dispose();
    }
  }

  /// FFmpeg 负责重采样、保持音调的变速以及总线限幅。分块内以工程采样点
  /// 应用增益与交叉淡化，试听和分轨电平检查复用相同的浮点信号。
  Future<void> mix(
    _BlockRange range,
    Directory dir,
    void Function(double) progress, {
    String? soloClipId,
    void Function(EditingClip clip, int first, Uint8List pcm)? inspectClip,
  }) async {
    final fps = document.fps;
    final samples = editingSampleRate ~/ fps;
    final mix = Float32List(range.count * samples * 2);
    final active = _audioWindows
        .where(
          (window) =>
              (soloClipId == null || window.clip.id == soloClipId) &&
              window.first < range.start + range.count &&
              window.end > range.start,
        )
        .toList();
    final stem = File('${dir.path}/stem.f32');
    for (final (i, window) in active.indexed) {
      _check();
      final clip = window.clip;
      final media = clip.media!;
      final first = math.max(window.first, range.start);
      final end = math.min(window.end, range.start + range.count);
      final compose = media.source.mediaType == 'compose';
      final file = compose
          ? await _bridge.audio(clip)
          : await _source(media.source.assetId);
      if (file == null) {
        continue;
      }
      final inputStart =
          media.sourceUsAt(first - clip.startFrame, fps) / 1000000;
      final length = (end - first) * samples;
      await runner.execute(
        [
          '-y',
          if (compose) ...[
            '-f',
            'f32le',
            '-ar',
            '$editingSampleRate',
            '-ac',
            '2',
          ],
          '-ss',
          '$inputStart',
          '-i',
          file.path,
          '-map',
          '0:a:0',
          '-af',
          'asetpts=PTS-STARTPTS,aresample=$editingSampleRate,aformat=sample_fmts=flt:channel_layouts=stereo,'
              '${EditingRenderService._tempo(media.speed)}apad,atrim=end_sample=$length',
          '-f',
          'f32le',
          stem.path,
        ],
        probe: false,
        cancellation: token,
      );
      _check();
      final bytes = await stem.readAsBytes();
      if (bytes.length != length * 8) {
        throw const MediaException(MediaFailure.encoding_failed);
      }
      final values = Float32List.sublistView(bytes);
      final mixOffset = (first - range.start) * samples * 2;
      var previous = window.gainAt(first);
      for (var frame = first; frame < end; frame++) {
        final next = window.gainAt(frame + 1);
        final base = (frame - first) * samples;
        for (var j = 0; j < samples; j++) {
          final gain = previous + (next - previous) * j / samples;
          final index = (base + j) * 2;
          values[index] *= gain;
          values[index + 1] *= gain;
          mix[mixOffset + index] += values[index];
          mix[mixOffset + index + 1] += values[index + 1];
        }
        previous = next;
      }
      inspectClip?.call(clip, first, bytes);
      progress((i + 1) / active.length);
    }
    if (await stem.exists()) {
      await stem.delete();
    }
    await File(
      '${dir.path}/audio.f32',
    ).writeAsBytes(Uint8List.sublistView(mix));
  }
}

/// 不足的音频余量保持静音，不重复边界音频。关闭交叉淡化时重叠区
/// 在中点硬切，以免两个片段的原声同时以满音量叠加。
class EditingAudioWindow {
  EditingAudioWindow(EditingDocument doc, this.clip)
    : first = clip.startFrame,
      end = clip.endFrame {
    for (final transition in doc.transitions) {
      final incoming = transition.toClipId == clip.id;
      if (!incoming && transition.fromClipId != clip.id) {
        continue;
      }
      final start = transition.startAt(
        doc.clips.firstWhere((c) => c.id == transition.toClipId),
      );
      final length = transition.durationFrames;
      if (transition.audioCrossfade) {
        if (incoming) {
          first = math.max(
            start,
            clip.startFrame - clip.media!.framesFromSourceStartAt(doc.fps),
          );
          _in = (first, start + length - first);
        } else {
          end = math.min(
            start + length,
            clip.startFrame + clip.media!.framesToSourceEndAt(doc.fps),
          );
          _out = (start, end - start);
        }
      } else if (transition.timeMode == 'overlap') {
        if (incoming) {
          first = start + length ~/ 2;
        } else {
          end = start + length ~/ 2;
        }
      }
    }
  }
  final EditingClip clip;
  int first, end;
  (int, int)? _in, _out;

  double gainAt(int frame) {
    final m = clip.media!;
    final offset = frame - clip.startFrame;
    final db = clip.valueAt('gain_db', offset, m.gainDb);
    var gain = math.pow(10, db / 20).toDouble();
    if (m.fadeInFrames > 0) {
      gain *= (offset / m.fadeInFrames).clamp(0.0, 1.0);
    }
    if (m.fadeOutFrames > 0) {
      gain *= ((clip.durationFrames - offset) / m.fadeOutFrames).clamp(
        0.0,
        1.0,
      );
    }
    if (_in case (final start, final length)) {
      gain *= math.sin(
        ((frame - start) / length).clamp(0.0, 1.0) * math.pi / 2,
      );
    }
    if (_out case (final start, final length)) {
      gain *= math.cos(
        ((frame - start) / length).clamp(0.0, 1.0) * math.pi / 2,
      );
    }
    return gain;
  }
}
